import Foundation

nonisolated struct SyncRunConflictError: Error {
    let conflicts: [SyncConflictCandidate]

    init(_ conflicts: [SyncConflictCandidate]) {
        self.conflicts = conflicts
    }
}

@MainActor
final class SyncEngine {
    private let localStore: LocalSyncStore
    private let provider: any SyncProvider
    private let reconciler: SyncReconciler

    var isProviderReady: Bool {
        provider.isReady
    }

    init(localStore: LocalSyncStore,
         provider: any SyncProvider,
         reconciler: SyncReconciler = SyncReconciler())
    {
        self.localStore = localStore
        self.provider = provider
        self.reconciler = reconciler
    }

    func resetRemoteFromLocal() async throws {
        try requireReadyProvider()

        let snapshot =
            try localStore
                .remoteSnapshotForReset()

        try await provider
            .replaceRemote(with: snapshot)
    }

    func synchronize() async throws {
        try requireReadyProvider()

        let localSnapshot = try localStore.getSnapshot()

        let remoteSnapshot = try await provider.pull()
        try requireReadyProvider()

        let plan = reconciler.reconcile(local: localSnapshot,
                                        remote: remoteSnapshot)

        guard plan.conflicts.isEmpty else {
            throw SyncRunConflictError(plan.conflicts)
        }

        let pushResult: SyncPushResult
        do {
            pushResult = try await provider.push(SyncPushRequest(mutations: plan.mutationsToPush))
        } catch SyncProviderError.remoteChanged {
            let latestRemote = try await provider.pull()
            let latestLocal = try localStore.getSnapshot()
            let conflicts = reconciler.reconcile(local: latestLocal, remote: latestRemote).conflicts
            if !conflicts.isEmpty {
                throw SyncRunConflictError(conflicts)
            }
            throw SyncProviderError.remoteChanged
        }

        let pushedMutationIds = plan.mutationsToPush.map(\.id)

        /*
         * This is the only local write performed by a
         * successful synchronization run.
         *
         * LocalSyncStore also protects entities that received
         * newer mutations while the network operations were
         * running.
         */
        try localStore.applyChanges(LocalSyncChanges(remoteRecords:
            plan.remoteRecordsToApply
                + pushResult.records,

            mutationIdsToAcknowledge:
            plan.mutationIdsToAcknowledge
                + pushedMutationIds))
    }

    private func requireReadyProvider() throws {
        guard isProviderReady else {
            throw provider.isConnected
                ? SyncProviderError.configurationRequired
                : SyncProviderError.authenticationRequired
        }
    }
}
