import Foundation
import SwiftData

private struct FailedCheck: Error, CustomStringConvertible {
    let description: String
}

private func check(_ condition: Bool, _ message: String) throws {
    if !condition { throw FailedCheck(description: message) }
}

/// Only authentication and destination selection are substituted. The real client
/// still plans the Sheets writes, serializes requests, and parses the workbook.
private final class FixtureProvider: SyncProvider {
    let client: GoogleSheetsClient
    let workbook: SheetsFixture
    let token: String
    var beforePush: (() async throws -> Void)?

    var isConnected: Bool { true }
    var isConfigured: Bool { true }

    init(workbook: SheetsFixture, token: String) {
        self.workbook = workbook
        self.token = token
        client = GoogleSheetsClient(session: SheetsURLProtocol.session(for: workbook))
    }

    func pull() async throws -> RemoteSyncSnapshot {
        try await client.readSnapshot(accessToken: token, spreadsheetId: workbook.id)
    }

    func push(_ request: SyncPushRequest) async throws -> SyncPushResult {
        let hook = beforePush
        beforePush = nil
        try await hook?()
        do {
            return try await client.push(request, accessToken: token, spreadsheetId: workbook.id)
        } catch GoogleSheetsClientError.writeConflict {
            throw SyncProviderError.remoteChanged
        } catch GoogleSheetsClientError.workbookChanged {
            throw SyncProviderError.remoteChanged
        }
    }

    func replaceRemote(with snapshot: RemoteSyncSnapshot) async throws {
        try await client.replaceRemote(snapshot, accessToken: token, spreadsheetId: workbook.id)
    }
}

private final class Device {
    let container: ModelContainer
    let provider: FixtureProvider
    let store: LocalSyncStore
    let engine: SyncEngine
    let transactions: TransactionService
    let conflicts: ConflictResolutionService
    let categories: CategoryService

    var context: ModelContext { container.mainContext }

    init(_ workbook: SheetsFixture, token: String = "A", database: URL? = nil) throws {
        let schema = Schema([Transaction.self, Category.self, Subcategory.self,
                             Tag.self, Mutation.self, EntitySyncState.self])
        let configuration = database.map { ModelConfiguration(url: $0, cloudKitDatabase: .none) }
            ?? ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        container = try ModelContainer(for: schema, configurations: configuration)
        let context = container.mainContext
        context.autosaveEnabled = false
        let tags = TagService(modelContext: context)
        let mutations = MutationService(modelContext: context)
        let subcategories = SubcategoryService(modelContext: context, mutationService: mutations)
        provider = FixtureProvider(workbook: workbook, token: token)
        store = LocalSyncStore(modelContext: context, tagService: tags)
        engine = SyncEngine(localStore: store, provider: provider)
        transactions = TransactionService(modelContext: context, mutationService: mutations, tagService: tags)
        conflicts = ConflictResolutionService(modelContext: context, mutationService: mutations, tagService: tags)
        categories = CategoryService(modelContext: context, mutationService: mutations, subcategoryService: subcategories)
    }

    func create(_ note: String, amount: Int = 1_234, currency: Currency = .euro) throws -> Transaction {
        try transactions.create(type: .expense, amount: amount, currency: currency,
                                note: note, occurredOn: TransactionDate.today(),
                                categoryId: nil, subcategoryId: nil, tags: ["travel"])
    }

    func edit(_ transaction: Transaction, _ note: String) throws {
        try transactions.update(transaction, type: transaction.type, amount: transaction.amount,
                                currency: Currency(code: transaction.currencyCode)!, note: note,
                                occurredOn: transaction.occurredOn, categoryId: transaction.categoryId,
                                subcategoryId: transaction.subcategoryId, tags: transaction.tags)
    }

    func transaction(_ id: UUID) throws -> Transaction {
        let request = FetchDescriptor<Transaction>(predicate: #Predicate { $0.id == id })
        guard let transaction = try context.fetch(request).first else {
            throw FailedCheck(description: "Transaction \(id) is missing")
        }
        return transaction
    }
}

@main
private enum SyncStress {
    static func main() async {
        let scenarios: [(String, (SheetsFixture) async throws -> Void)] = [
            ("5,000 transactions and 15,000 offline mutations", backlog),
            ("Disconnect before and after a write, then reopen the database", retryAfterDisconnect),
            ("Cancel a sync after the remote commit", cancelAfterCommit),
            ("Local edit while a push is in flight", localEditDuringSync),
            ("Remote edits before the push re-read and both conflict resolutions", remoteEditsBeforeWrite),
            ("Malformed workbook leaves the local queue intact", duplicateRemoteRow),
            ("Device clock moves backwards during offline editing", clockMovesBackwards),
            ("Overlapping writes to different new records", overlappingCreates),
            ("Overlapping writes to the same record", overlappingEdits),
            ("Upgrade a populated v4 workbook on its first protected write", upgradeLegacyWorkbook),
            ("Remote reset cannot overwrite a concurrent push", overlappingReset),
        ]

        var failures = 0
        for (name, scenario) in scenarios {
            let workbook = SheetsFixture()
            let start = ContinuousClock.now
            do {
                try await scenario(workbook)
                print("PASS \(name) (\(elapsed(start.duration(to: .now))))")
            } catch {
                failures += 1
                print("FAIL \(name) — \(error)")
            }
            SheetsURLProtocol.remove(workbook)
        }

        print("\(scenarios.count - failures)/\(scenarios.count) scenarios passed")
        exit(failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE)
    }

    private static func backlog(_ workbook: SheetsFixture) async throws {
        let sender = try Device(workbook)
        let receiver = try Device(workbook, token: "B")
        let category = try sender.categories.create(name: "Travel", type: .expense, note: "")
        let subcategoryId = UUID()
        try sender.categories.update(category, name: "Travel", type: .expense, note: "",
                                     subcategories: [(subcategoryId, "Rail")])

        let count = 5_000
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let currencies = ["EUR", "USD", "JPY", "KWD"]
        var expected: [UUID: TransactionDTO] = [:]
        var expectedMetadata: [SyncEntityKey: SyncMetadata] = [:]

        // Seed the durable queue in one transaction so the workload measures sync.
        try sender.context.transaction {
            for index in 0 ..< count {
                let id = UUID()
                let currency = currencies[index % currencies.count]
                let deleted = index.isMultiple(of: 7)
                let amount = index.isMultiple(of: 11) ? Int.max - index - 3 : 12_345 + index
                var previous: TransactionDTO?
                var previousId: UUID?

                for revision in 1 ... 3 {
                    let updated = date.addingTimeInterval(Double(revision))
                    let deletedAt = revision == 3 && deleted ? updated : nil
                    let payload = TransactionDTO(id: id, createdAt: date, updatedAt: updated,
                                                 deletedAt: deletedAt, type: .expense, amount: amount + revision - 1,
                                                 currencyCode: currency, note: "Record \(index) revision \(revision)",
                                                 occurredOn: TransactionDate.today(now: date), categoryId: category.id,
                                                 subcategoryId: subcategoryId, tags: ["Travel", "Rail"])
                    let mutation = Mutation(from: previous.map(EntitySnapshot.transaction),
                                            to: .transaction(payload), operation: deletedAt == nil ? .upsert : .delete,
                                            expectedRevision: previousId == nil ? nil : revision - 1,
                                            expectedMutationId: previousId, createdAt: updated)
                    sender.context.insert(mutation)
                    previous = payload
                    previousId = mutation.id
                }

                let payload = previous!
                let key = EntitySnapshot.transaction(payload).key
                sender.context.insert(Transaction(payload))
                sender.context.insert(EntitySyncState(key: key, lastMutationId: previousId, revision: 3))
                expected[id] = payload
                expectedMetadata[key] = SyncMetadata(revision: 3, lastMutationId: previousId)
            }
        }

        let start = ContinuousClock.now
        try await sender.engine.synchronize()
        let upload = start.duration(to: .now)
        let pullStart = ContinuousClock.now
        try await receiver.engine.synchronize()
        let download = pullStart.duration(to: .now)
        let sent = try sender.store.getSnapshot()
        let received = try receiver.store.getSnapshot()
        try check(sent.mutations.isEmpty && received.mutations.isEmpty, "A successful sync left pending mutations")
        try check(received.transactions.count == count, "Remote round trip lost or duplicated transactions")
        for payload in received.transactions {
            try check(payload == expected[payload.id], "Record \(payload.id) changed on the round trip")
            let key = EntitySnapshot.transaction(payload).key
            try check(received.metadata[key] == expectedMetadata[key], "Record \(payload.id) changed revision or mutation ID")
        }
        try check(received.categories.count == 1 && received.categories.first?.id == category.id
                  && received.categories.first?.name == "Travel", "The category changed on the round trip")
        try check(received.subcategories.count == 1 && received.subcategories.first?.id == subcategoryId
                  && received.subcategories.first?.name == "Rail"
                  && received.subcategories.first?.categoryId == category.id,
                  "The subcategory or its parent relationship changed on the round trip")
        try check(received.metadata == sent.metadata, "The devices disagree on synchronized revisions")
        try await sender.engine.synchronize()
        try await receiver.engine.synchronize()
        try check(workbook.writes == 1, "A retry rewrote an already synchronized workbook")
        print("  Upload \(elapsed(upload)), fresh download \(elapsed(download)), batch \(workbook.largestWrite) bytes")
    }

    private static func retryAfterDisconnect(_ workbook: SheetsFixture) async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = directory.appending(path: "retry.store")
        let id: UUID
        let queuedIds: [UUID]
        do {
            let sender = try Device(workbook, database: database)
            let transaction = try sender.create("Offline", amount: 98_765, currency: Currency(code: "KWD")!)
            id = transaction.id
            try sender.edit(transaction, "Edited offline")
            try sender.transactions.delete(transaction)
            try sender.transactions.restore(transaction)
            queuedIds = try sender.store.getSnapshot().mutations.map(\.id)
            try check(queuedIds.count == 4, "Expected create, edit, delete, and restore mutations")

            for (failure, writes) in [(SheetsFixture.Failure.beforeWrite, 0), (.afterWrite, 1)] {
                workbook.failNextWrite(failure)
                do {
                    try await sender.engine.synchronize()
                    throw FailedCheck(description: "Expected the transport to disconnect")
                } catch let error as URLError where error.code == .networkConnectionLost {}
                try check(workbook.writes == writes, "The failure occurred on the wrong side of the remote write")
                try check(try sender.store.getSnapshot().mutations.map(\.id) == queuedIds,
                          "A failed sync acknowledged mutations")
            }
        }

        let reopened = try Device(workbook, database: database)
        try check(try reopened.store.getSnapshot().mutations.map(\.id) == queuedIds,
                  "Pending mutations did not survive reopening the database")
        try await reopened.engine.synchronize()
        try check(try reopened.store.getSnapshot().mutations.isEmpty, "Retry did not acknowledge the committed chain")
        try check(workbook.writes == 1, "Retry duplicated the committed write")

        let receiver = try Device(workbook, token: "B")
        try await receiver.engine.synchronize()
        let result = try receiver.transaction(id)
        try check(result.note == "Edited offline" && result.amount == 98_765 && result.currencyCode == "KWD"
                  && result.deletedAt == nil, "The recovered transaction lost the offline edit or restore")
    }

    private static func localEditDuringSync(_ workbook: SheetsFixture) async throws {
        let sender = try Device(workbook)
        let transaction = try sender.create("First")
        sender.provider.beforePush = { try sender.edit(transaction, "Newer local edit") }
        try await sender.engine.synchronize()

        let state = try sender.store.getSnapshot()
        try check(state.mutations.count == 1 && state.transactions.first?.note == "Newer local edit",
                  "The sync acknowledged or overwrote an edit made after its snapshot")
        try await sender.engine.synchronize()

        let receiver = try Device(workbook, token: "B")
        try await receiver.engine.synchronize()
        try check(try receiver.transaction(transaction.id).note == "Newer local edit",
                  "The next sync failed to deliver the newer edit")
        try check(try sender.store.getSnapshot().mutations.isEmpty, "The next sync left mutations queued")
    }

    private static func cancelAfterCommit(_ workbook: SheetsFixture) async throws {
        let sender = try Device(workbook)
        let transaction = try sender.create("In-flight transaction")
        let (commits, continuation) = AsyncStream<Void>.makeStream()
        workbook.pauseResponseAfterNextWrite {
            continuation.yield(())
            continuation.finish()
        }

        let sync = Task {
            defer { continuation.finish() }
            try await sender.engine.synchronize()
        }
        var notifications = commits.makeAsyncIterator()
        let committed = await notifications.next() != nil
        sync.cancel()
        do {
            try await sync.value
            throw FailedCheck(description: "The canceled sync returned success")
        } catch let error as URLError where error.code == .cancelled {}

        try check(committed && workbook.writes == 1, "The task was canceled before the write committed")
        try check(try sender.store.getSnapshot().mutations.count == 1, "Cancellation removed the pending mutation")
        try await sender.engine.synchronize()
        try check(try sender.store.getSnapshot().mutations.isEmpty, "Retry did not acknowledge the committed mutation")
        try check(workbook.writes == 1, "Retry duplicated the committed write after cancellation")
        let records = try await sender.provider.pull().records
        try check(records.map(\.entityId) == [transaction.id], "Cancellation lost or duplicated the transaction")
    }

    private static func remoteEditsBeforeWrite(_ workbook: SheetsFixture) async throws {
        let a = try Device(workbook)
        let b = try Device(workbook, token: "B")
        let keepLocal = try a.create("Original one")
        let keepRemote = try a.create("Original two")
        try await a.engine.synchronize()
        try await b.engine.synchronize()
        for transaction in [keepLocal, keepRemote] {
            try a.edit(transaction, "Edit from A")
            try b.edit(b.transaction(transaction.id), "Edit from B")
        }
        a.provider.beforePush = { try await b.engine.synchronize() }

        do {
            try await a.engine.synchronize()
            throw FailedCheck(description: "Expected conflicts from the stale push")
        } catch let error as SyncRunConflictError {
            try check(error.conflicts.count == 2 && error.conflicts.allSatisfy { $0.reason == .diverged },
                      "The stale push failed to identify both diverged records")
            try check(try a.store.getSnapshot().mutations.count == 2, "The stale push acknowledged local changes")
            for conflict in error.conflicts {
                let resolution: ConflictResolution = conflict.key.id == keepLocal.id ? .keepLocal : .keepRemote
                try a.conflicts.resolve(conflict, using: resolution)
            }
        }
        try check(workbook.writes == 2, "The stale write reached the workbook")

        try await a.engine.synchronize()
        try await b.engine.synchronize()
        try check(try b.transaction(keepLocal.id).note == "Edit from A", "Keep Local lost the local edit")
        try check(try a.transaction(keepRemote.id).note == "Edit from B", "Keep Remote lost the remote edit")
    }

    private static func duplicateRemoteRow(_ workbook: SheetsFixture) async throws {
        let sender = try Device(workbook)
        let transaction = try sender.create("Original")
        try await sender.engine.synchronize()
        try sender.edit(transaction, "Pending edit")
        workbook.duplicateFirstTransaction()

        do {
            try await sender.engine.synchronize()
            throw FailedCheck(description: "Expected duplicate rows to be rejected")
        } catch GoogleSheetsClientError.invalidData {}
        let state = try sender.store.getSnapshot()
        try check(state.mutations.count == 1 && state.transactions.first?.note == "Pending edit",
                  "Malformed remote data changed local state")
        try check(workbook.writes == 1, "Malformed remote data reached the write phase")
    }

    private static func clockMovesBackwards(_ workbook: SheetsFixture) async throws {
        let sender = try Device(workbook)
        let transaction = try sender.create("Before clock adjustment")
        try sender.edit(transaction, "After clock adjustment")
        let queued = try sender.context.fetch(MutationQueries.pendingByOldest)
        guard let update = queued.first(where: { $0.expectedRevision == 1 }),
              let oldest = queued.map(\.createdAt).min()
        else {
            throw FailedCheck(description: "Missing the queued edit")
        }
        // Recreate what an earlier wall clock writes to the later mutation.
        update.createdAt = oldest.addingTimeInterval(-3_600)
        try sender.context.save()

        do {
            try await sender.engine.synchronize()
        } catch let error as SyncRunConflictError {
            let reason = error.conflicts.first?.reason.rawValue ?? "unknown"
            throw FailedCheck(description: "An offline edit produced a false \(reason) conflict against an empty workbook")
        }
        let records = try await sender.provider.pull().records
        try check(records.count == 1 && records.first?.revision == 2, "The remote did not receive both mutations")
        let receiver = try Device(workbook, token: "B")
        try await receiver.engine.synchronize()
        try check(try receiver.transaction(transaction.id).note == "After clock adjustment",
                  "The last edit was not preserved after the clock adjustment")
        try check(try sender.store.getSnapshot().mutations.isEmpty, "The reordered chain remained queued")
    }

    private static func overlappingCreates(_ workbook: SheetsFixture) async throws {
        let a = try Device(workbook)
        let b = try Device(workbook, token: "B")
        let ids = Set([try a.create("Created on A").id, try b.create("Created on B").id])
        workbook.overlapNextTwoWrites()
        async let first: Void = a.engine.synchronize()
        async let second: Void = b.engine.synchronize()
        _ = try await (first, second)

        let records = try await a.provider.pull().records
        let pending = try a.store.getSnapshot().mutations.count + b.store.getSnapshot().mutations.count
        try check(pending == 0, "Both syncs returned success with \(pending) creates still pending")
        try check(Set(records.map(\.entityId)) == ids,
                  "Both clients acknowledged their creates, but only \(records.count)/2 records reached the workbook")
        try check(workbook.writes == 2 && workbook.rejectedBatches == 1,
                  "Expected one stale batch to be rejected and retried")
        try check(workbook.schema == "6", "The v5 workbook was not upgraded")
    }

    private static func overlappingEdits(_ workbook: SheetsFixture) async throws {
        let a = try Device(workbook)
        let b = try Device(workbook, token: "B")
        let transaction = try a.create("Original")
        try await a.engine.synchronize()
        try await b.engine.synchronize()
        try a.edit(transaction, "Edit from A")
        try b.edit(b.transaction(transaction.id), "Edit from B")
        workbook.overlapNextTwoWrites()
        async let first: Void = a.engine.synchronize()
        async let second: Void = b.engine.synchronize()
        try await first
        do {
            try await second
            throw FailedCheck(description: "The stale writer acknowledged an edit to the same record")
        } catch let error as SyncRunConflictError {
            try check(error.conflicts.count == 1 && error.conflicts.first?.key.id == transaction.id
                      && error.conflicts.first?.reason == .diverged,
                      "The stale writer did not surface the competing edit as a conflict")
        }

        let pendingA = try a.store.getSnapshot().mutations
        let pendingB = try b.store.getSnapshot().mutations
        try check(pendingA.isEmpty && pendingB.count == 1, "The stale writer lost its pending edit")
        try check(try b.transaction(transaction.id).note == "Edit from B", "The stale writer lost its local edit")
        try check(workbook.writes == 2 && workbook.rejectedBatches == 1, "A stale batch modified the workbook")
        try await a.engine.synchronize()
        try check(transaction.note == "Edit from A",
                  "The stale edit overwrote the first committed edit")
    }

    private static func upgradeLegacyWorkbook(_ workbook: SheetsFixture) async throws {
        let id = workbook.useLegacyTransactionTab()
        let a = try Device(workbook)
        try await a.engine.synchronize()
        let legacy = try a.transaction(id)
        try check(legacy.currencyCode == "EUR" && legacy.amount == 12_345, "The v4 transaction was not imported")
        try a.categories.create(name: "Travel", type: .expense, note: "")
        try await a.engine.synchronize()
        try check(workbook.schema == "6", "The v4 workbook was not upgraded")
        let b = try Device(workbook, token: "B")
        try await b.engine.synchronize()
        let imported = try b.transaction(id)
        try check(imported.currencyCode == "EUR" && imported.amount == 12_345,
                  "The migration changed the existing transaction")
        try check(try b.store.getSnapshot().categories.first?.name == "Travel", "Migration lost the category write")
    }

    private static func overlappingReset(_ workbook: SheetsFixture) async throws {
        let a = try Device(workbook)
        let b = try Device(workbook, token: "B")
        let originalId = try a.create("Original").id
        try await a.engine.synchronize()
        try await b.engine.synchronize()
        let addedId = try a.create("Concurrent create").id

        workbook.overlapNextTwoWrites()
        async let push: Void = a.engine.synchronize()
        async let reset: Void = b.engine.resetRemoteFromLocal()
        try await push
        do {
            try await reset
            throw FailedCheck(description: "The stale reset reported success")
        } catch GoogleSheetsClientError.workbookChanged {}

        let records = try await a.provider.pull().records
        try check(Set(records.map(\.entityId)) == [originalId, addedId], "The stale reset erased a committed transaction")
        try check(workbook.rejectedBatches == 1, "The stale reset did not encounter the write guard")
    }

    private static func elapsed(_ duration: Duration) -> String {
        let components = duration.components
        let seconds = Double(components.seconds) + Double(components.attoseconds) / 1e18
        return String(format: "%.3f s", seconds)
    }
}
