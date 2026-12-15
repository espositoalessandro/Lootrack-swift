import Foundation

@MainActor
final class GoogleSheetsClient {
    private static let baseURL =
        "https://sheets.googleapis.com/v4/spreadsheets"

    private static let legacyTransactionHeaders = ["id",
                                                   "type",
                                                   "amountInCents",
                                                   "description",
                                                   "occurredOn",
                                                   "categoryId",
                                                   "subcategoryId",
                                                   "tags",
                                                   "createdAt",
                                                   "updatedAt",
                                                   "deletedAt",
                                                   "revision",
                                                   "lastMutationId"]

    private static let maxNumericAmount = 999_999_999_999_999
    private static let writeGuardTitle = "_LootrackWriteGuard"
    private static let writeGuardKey = "writeGuardSheetId"

    private enum SheetSchema: String {
        case legacy = "4"
        case multiCurrency = "5"
        case current = "6"

        var transactionHeaders: [String] {
            var headers = GoogleSheetsClient.legacyTransactionHeaders
            if self != .legacy {
                headers[2] = "amount"
                headers.append("currencyCode")
            }
            return headers
        }
    }

    private struct WorkbookVersion {
        let schema: SheetSchema?
        let schemaRow: Int
        let guardSheetId: Int?
        let guardRow: Int
    }

    private static let categoryHeaders = ["id",
                                          "type",
                                          "name",
                                          "note",
                                          "createdAt",
                                          "updatedAt",
                                          "deletedAt",
                                          "revision",
                                          "lastMutationId"]

    private static let subcategoryHeaders = ["id",
                                             "categoryId",
                                             "name",
                                             "createdAt",
                                             "updatedAt",
                                             "deletedAt",
                                             "revision",
                                             "lastMutationId"]

    private let session: URLSession

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Pull

    func readSnapshot(accessToken: String,
                      spreadsheetId: String) async throws -> RemoteSyncSnapshot
    {
        let (snapshot, _) = try await readSheet(accessToken: accessToken, spreadsheetId: spreadsheetId)
        return snapshot
    }

    private func readSheet(accessToken: String,
                           spreadsheetId: String) async throws -> (RemoteSyncSnapshot, WorkbookVersion)
    {
        // A legacy Transactions tab can end at column M. Read the tab and trim to its schema's columns.
        let values = try await readValues(ranges: ["'Transactions'", "Categories!A1:I", "Subcategories!A1:H", "_Meta!A1:B"],
                                          accessToken: accessToken,
                                          spreadsheetId: spreadsheetId)
        let version = try readWorkbookVersion(values[3])
        guard let schema = version.schema else {
            throw GoogleSheetsClientError.invalidData("Unsupported Lootrack spreadsheet schema")
        }

        let transactionHeaders = schema.transactionHeaders
        let transactionValues = values[0].map { Array($0.prefix(transactionHeaders.count)) }
        let categoryValues = values[1]
        let subcategoryValues = values[2]

        try validateHeaders(actual:
            transactionValues
                .first,
            expected:
            transactionHeaders,
            sheetName:
            "Transactions")

        try validateHeaders(actual:
            categoryValues
                .first,
            expected:
            Self.categoryHeaders,
            sheetName:
            "Categories")

        try validateHeaders(actual:
            subcategoryValues
                .first,
            expected:
            Self.subcategoryHeaders,
            sheetName:
            "Subcategories")

        let transactionRecords =
            try parseTransactions(Array(transactionValues.dropFirst()), schema: schema)

        let categoryRecords =
            try parseCategories(Array(categoryValues
                    .dropFirst()))

        let subcategoryRecords =
            try parseSubcategories(Array(subcategoryValues
                    .dropFirst()))

        let records =
            transactionRecords
                + categoryRecords
                + subcategoryRecords

        try validateUniqueRecords(records)

        return (RemoteSyncSnapshot(records: records), version)
    }

    // MARK: - Push

    func push(_ request: SyncPushRequest, accessToken: String, spreadsheetId: String) async throws -> SyncPushResult {
        guard !request.mutations.isEmpty else {
            return SyncPushResult(records: [])
        }

        // Retry only when Sheets rejected the whole batch. A lost response leaves
        // the queue intact so the next pull can recognize a committed mutation.
        var retries = 2
        while true {
            try Task.checkCancellation()
            do {
                return try await pushOnce(request, accessToken: accessToken, spreadsheetId: spreadsheetId)
            } catch GoogleSheetsClientError.workbookChanged where retries > 0 {
                retries -= 1
            }
        }
    }

    private func pushOnce(_ request: SyncPushRequest, accessToken: String, spreadsheetId: String) async throws -> SyncPushResult {
        let (snapshot, version) = try await readSheet(accessToken: accessToken, spreadsheetId: spreadsheetId)
        var records = Dictionary(uniqueKeysWithValues: snapshot.records.map { ($0.id, $0) })
        var affectedRecords: [SyncEntityKey: RemoteSyncRecord] = [:]
        var changedTypes: Set<SyncEntityType> = []

        // If another run already committed the end of a chain, skip the entire
        // acknowledged prefix and apply only the remaining operations.
        var lastAppliedIndex: [SyncEntityKey: Int] = [:]
        for (index, mutation) in request.mutations.enumerated()
            where records[mutation.payload.key]?.mutationId == mutation.id
        {
            lastAppliedIndex[mutation.payload.key] = index
        }

        for (index, mutation) in request.mutations.enumerated() {
            let key = mutation.payload.key
            let current = records[key]
            if index <= lastAppliedIndex[key, default: -1] {
                affectedRecords[key] = current
                continue
            }
            guard matchesExpectedRemote(current, mutation: mutation) else {
                throw GoogleSheetsClientError.writeConflict(key)
            }

            let next = try recordFromMutation(mutation)
            records[key] = next
            affectedRecords[key] = next
            changedTypes.insert(next.entityType)
        }

        if !changedTypes.isEmpty {
            // The column layout of v4 needs upgrading even if this push only changed a category.
            if version.schema == .legacy {
                changedTypes.insert(.transaction)
            }
            try await writeWorkbook(records: Array(records.values), types: changedTypes,
                                    replacing: false, version: version,
                                    accessToken: accessToken, spreadsheetId: spreadsheetId)
        }
        return SyncPushResult(records: Array(affectedRecords.values))
    }

    // MARK: - Remote replacement

    func replaceRemote(_ snapshot: RemoteSyncSnapshot,
                       accessToken: String,
                       spreadsheetId: String) async throws
    {
        let metadataRows = try await readValues(ranges: ["_Meta!A1:B"], accessToken: accessToken, spreadsheetId: spreadsheetId)[0]
        let version = try readWorkbookVersion(metadataRows)
        try await writeWorkbook(records: snapshot.records, types: [.transaction, .category, .subcategory],
                                replacing: true, version: version,
                                accessToken: accessToken, spreadsheetId: spreadsheetId)
    }

    private func writeWorkbook(records: [RemoteSyncRecord], types: Set<SyncEntityType>, replacing: Bool,
                               version: WorkbookVersion, accessToken: String, spreadsheetId: String) async throws
    {
        let sheets = try await readSheetProperties(accessToken: accessToken, spreadsheetId: spreadsheetId)
        let sheetsByTitle = Dictionary(uniqueKeysWithValues: sheets.map { ($0.title, $0) })
        let guardSheet = sheetsByTitle[Self.writeGuardTitle]
        guard guardSheet?.sheetId == version.guardSheetId else {
            throw GoogleSheetsClientError.workbookChanged
        }
        if let guardSheet {
            guard guardSheet.hidden == true,
                  guardSheet.gridProperties?.rowCount == 1,
                  guardSheet.gridProperties?.columnCount == 1
            else {
                throw GoogleSheetsClientError.invalidData("Invalid Lootrack write guard")
            }
        }

        var sheetIds = Set(sheets.map(\.sheetId))
        // Advance the ID on each commit so a request holding an old ID can never
        // delete a later guard. Competing writers choose the same successor.
        let nextGuardStart = (version.guardSheetId ?? -1) + 1
        guard nextGuardStart <= Int(Int32.max),
              let nextGuardId = (nextGuardStart ... Int(Int32.max)).first(where: { !sheetIds.contains($0) })
        else {
            throw GoogleSheetsClientError.invalidData("No available Lootrack write guard ID")
        }
        sheetIds.insert(nextGuardId)

        // Sheets applies these requests and the data writes atomically. The old
        // guard must exist and the new guard ID and title must be available.
        var requests: [LayoutRequest] = []
        if let guardSheet {
            requests.append(LayoutRequest(deleteSheet: DeleteSheet(sheetId: guardSheet.sheetId)))
        }
        let nextGuard = SheetProperties(sheetId: nextGuardId, title: Self.writeGuardTitle,
                                        gridProperties: GridProperties(rowCount: 1, columnCount: 1), hidden: true)
        requests.append(LayoutRequest(addSheet: AddSheet(properties: nextGuard)))

        let records = Dictionary(grouping: records.sorted { $0.entityId.uuidString < $1.entityId.uuidString },
                                 by: \.entityType)
        var tables: [(title: String, rows: [[Cell]])] = []
        if types.contains(.transaction) {
            tables.append(("Transactions", try buildTransactionSheetValues(records[.transaction] ?? [])))
        }
        if types.contains(.category) {
            tables.append(("Categories", try buildCategorySheetValues(records[.category] ?? [])))
        }
        if types.contains(.subcategory) {
            tables.append(("Subcategories", try buildSubcategorySheetValues(records[.subcategory] ?? [])))
        }

        for table in tables {
            let columnCount = table.rows[0].count
            let sheet: SheetProperties
            if let existing = sheetsByTitle[table.title] {
                sheet = existing
            } else if replacing {
                guard nextGuardId < Int(Int32.max),
                      let sheetId = ((nextGuardId + 1) ... Int(Int32.max)).first(where: { !sheetIds.contains($0) })
                else {
                    throw GoogleSheetsClientError.invalidData("No available sheet ID for \(table.title)")
                }
                sheetIds.insert(sheetId)
                sheet = SheetProperties(sheetId: sheetId, title: table.title,
                                        gridProperties: GridProperties(rowCount: max(table.rows.count, 1000),
                                                                       columnCount: columnCount))
                requests.append(LayoutRequest(addSheet: AddSheet(properties: sheet)))
            } else {
                throw GoogleSheetsClientError.invalidData("Missing \(table.title) sheet")
            }

            guard let grid = sheet.gridProperties else {
                throw GoogleSheetsClientError.invalidData("\(table.title) is not a grid sheet")
            }

            if table.rows.count > grid.rowCount {
                requests.append(LayoutRequest(appendDimension: AppendDimension(sheetId: sheet.sheetId,
                                                                                dimension: "ROWS",
                                                                                length: table.rows.count - grid.rowCount)))
            }
            if columnCount > grid.columnCount {
                requests.append(LayoutRequest(appendDimension: AppendDimension(sheetId: sheet.sheetId,
                                                                                dimension: "COLUMNS",
                                                                                length: columnCount - grid.columnCount)))
            }

            // Reset clears old rows. Normal pushes preserve cells outside the written ranges.
            let rowCount = replacing ? max(grid.rowCount, table.rows.count) : table.rows.count
            let range = GridRange(sheetId: sheet.sheetId, endRowIndex: rowCount, endColumnIndex: columnCount)
            requests.append(LayoutRequest(updateCells: UpdateCells(range: range, values: table.rows)))
        }

        guard let metadataSheet = sheetsByTitle["_Meta"], let grid = metadataSheet.gridProperties else {
            throw GoogleSheetsClientError.invalidData("Missing _Meta grid")
        }

        let metadataRowCount = max(version.schemaRow, version.guardRow) + 1
        if metadataRowCount > grid.rowCount {
            requests.append(LayoutRequest(appendDimension: AppendDimension(sheetId: metadataSheet.sheetId,
                                                                            dimension: "ROWS",
                                                                            length: metadataRowCount - grid.rowCount)))
        }
        if version.schema != .current {
            let range = GridRange(sheetId: metadataSheet.sheetId, startRowIndex: version.schemaRow,
                                  endRowIndex: version.schemaRow + 1, endColumnIndex: 2)
            requests.append(LayoutRequest(updateCells: UpdateCells(range: range, values: [
                [.string("schemaVersion"), .string(SheetSchema.current.rawValue)],
            ])))
        }
        let range = GridRange(sheetId: metadataSheet.sheetId, startRowIndex: version.guardRow,
                              endRowIndex: version.guardRow + 1, endColumnIndex: 2)
        requests.append(LayoutRequest(updateCells: UpdateCells(range: range, values: [
            [.string(Self.writeGuardKey), .string(String(nextGuardId))],
        ])))

        guard let url = URL(string: "\(Self.baseURL)/\(spreadsheetId):batchUpdate") else {
            throw GoogleSheetsClientError.invalidURL
        }

        let body = try JSONEncoder().encode(LayoutBatchUpdateRequest(requests: requests))
        do {
            try Task.checkCancellation()
            let _: BatchUpdateResponse = try await request(url: url, accessToken: accessToken, method: "POST", body: body)
        } catch let error as GoogleSheetsClientError {
            switch error {
            case .apiError(status: 400, message: _), .apiError(status: 409, message: _):
                // Only classify a validation failure as contention when the guard actually changed.
                let latest = try? await readSheetProperties(accessToken: accessToken, spreadsheetId: spreadsheetId)
                if let latest, latest.first(where: { $0.title == Self.writeGuardTitle })?.sheetId != version.guardSheetId {
                    throw GoogleSheetsClientError.workbookChanged
                }
                throw error
            default:
                throw error
            }
        }
    }

    private func readSheetProperties(accessToken: String, spreadsheetId: String) async throws -> [SheetProperties] {
        guard var components = URLComponents(string: "\(Self.baseURL)/\(spreadsheetId)") else {
            throw GoogleSheetsClientError.invalidURL
        }
        components.queryItems = [URLQueryItem(name: "fields", value: "sheets(properties(sheetId,title,hidden,gridProperties(rowCount,columnCount)))")]

        guard let url = components.url else {
            throw GoogleSheetsClientError.invalidURL
        }

        let response: SheetPropertiesResponse = try await request(url: url, accessToken: accessToken)
        return response.sheets.map(\.properties)
    }

    // MARK: - Mutation handling

    private func matchesExpectedRemote(_ current:
        RemoteSyncRecord?,
        mutation: MutationDTO) -> Bool
    {
        guard let current else {
            return mutation
                .expectedRevision
                == nil
                && mutation
                .expectedMutationId
                == nil
        }

        return current.revision
            == mutation
            .expectedRevision
            && current.mutationId
            == mutation
            .expectedMutationId
    }

    private func recordFromMutation(_ mutation: MutationDTO) throws -> RemoteSyncRecord {
        let deletedAt: Date? =
            switch mutation.payload {
            case let .transaction(transaction):
                transaction.deletedAt

            case let .category(category):
                category.deletedAt

            case let .subcategory(subcategory):
                subcategory.deletedAt
            }

        switch mutation.operation {
        case .upsert:
            guard deletedAt == nil
            else {
                throw
                    GoogleSheetsClientError
                    .invalidData("""
                    \(mutation.entityType) mutation \(mutation.id): \
                    upsert payload is deleted
                    """)
            }

        case .delete:
            guard deletedAt != nil
            else {
                throw
                    GoogleSheetsClientError
                    .invalidData("""
                    \(mutation.entityType) mutation \(mutation.id): \
                    delete payload is not deleted
                    """)
            }
        }

        return RemoteSyncRecord(operation:
            mutation.operation,
            revision: (mutation
                .expectedRevision
                ?? 0) + 1,
            mutationId:
            mutation.id,
            payload:
            mutation.payload)
    }

    // MARK: - Sheet building

    private func buildTransactionSheetValues(_ records: [RemoteSyncRecord]) throws -> [[Cell]]
    {
        var values = [SheetSchema.current.transactionHeaders.map(Cell.string)]

        for record in records {
            guard case let .transaction(transaction) = record.payload
            else {
                throw
                    GoogleSheetsClientError
                    .invalidData("Expected transaction payload")
            }

            guard let currency = Currency(code: transaction.currencyCode) else {
                throw GoogleSheetsClientError.invalidData("Unsupported transaction currency \(transaction.currencyCode)")
            }

            // Keep normal amounts numeric for Sheets formulas and store larger integers exactly as text.
            let amount: Cell = !(-Self.maxNumericAmount ... Self.maxNumericAmount).contains(transaction.amount)
                ? .string(String(transaction.amount))
                : .number(Double(transaction.amount))
            let row: [Cell] = [.string(transaction.id.uuidString.lowercased()),
                               .string(transaction.type.rawValue),
                               amount,
                               .string(transaction.note),
                               .string(formatDateOnly(transaction.occurredOn)),
                               .string(transaction.categoryId?.uuidString.lowercased() ?? ""),
                               .string(transaction.subcategoryId?.uuidString.lowercased() ?? ""),
                               .string(transaction.tags.joined(separator: " ")),
                               .string(Self.iso8601Fractional.string(from: transaction.createdAt)),
                               .string(Self.iso8601Fractional.string(from: transaction.updatedAt)),
                               .string(transaction.deletedAt.map { Self.iso8601Fractional.string(from: $0) } ?? ""),
                               .number(Double(record.revision)),
                               .string(record.mutationId.uuidString.lowercased()),
                               .string(currency.code)]
            values.append(row)
        }

        return values
    }

    private func buildCategorySheetValues(_ records:
        [RemoteSyncRecord]) throws -> [[Cell]]
    {
        var values: [[Cell]] = [Self
            .categoryHeaders
            .map {
                .string($0)
            }]

        for record in records {
            guard case let .category(category) = record.payload
            else {
                throw
                    GoogleSheetsClientError
                    .invalidData("Expected category payload")
            }

            values.append([.string(category.id
                               .uuidString
                               .lowercased()),
                .string(category.type
                    .rawValue),
                .string(category.name),
                .string(category.note),
                .string(Self
                    .iso8601Fractional
                    .string(from:
                        category
                            .createdAt)),
                .string(Self
                    .iso8601Fractional
                    .string(from:
                        category
                            .updatedAt)),
                .string(category
                    .deletedAt
                    .map {
                        Self
                            .iso8601Fractional
                            .string(from: $0)
                    }
                    ?? ""),
                .number(Double(record.revision)),
                .string(record
                    .mutationId
                    .uuidString
                    .lowercased())])
        }

        return values
    }

    private func buildSubcategorySheetValues(_ records:
        [RemoteSyncRecord]) throws -> [[Cell]]
    {
        var values: [[Cell]] = [Self
            .subcategoryHeaders
            .map {
                .string($0)
            }]

        for record in records {
            guard case let .subcategory(subcategory) = record.payload
            else {
                throw
                    GoogleSheetsClientError
                    .invalidData("Expected subcategory payload")
            }

            values.append([.string(subcategory.id
                               .uuidString
                               .lowercased()),
                .string(subcategory
                    .categoryId
                    .uuidString
                    .lowercased()),
                .string(subcategory.name),
                .string(Self
                    .iso8601Fractional
                    .string(from:
                        subcategory
                            .createdAt)),
                .string(Self
                    .iso8601Fractional
                    .string(from:
                        subcategory
                            .updatedAt)),
                .string(subcategory
                    .deletedAt
                    .map {
                        Self
                            .iso8601Fractional
                            .string(from: $0)
                    }
                    ?? ""),
                .number(Double(record.revision)),
                .string(record
                    .mutationId
                    .uuidString
                    .lowercased())])
        }

        return values
    }

    // MARK: - Parsing

    private func parseTransactions(_ rows: [[Cell]], schema: SheetSchema) throws -> [RemoteSyncRecord] {
        try rows
            .enumerated()
            .compactMap {
                index,
                row in
                if isBlank(row) {
                    return nil
                }

                let context =
                    "Transactions row \(index + 2)"

                let id =
                    try readUUID(row,
                                 index: 0,
                                 context:
                                 context,
                                 field: "id")

                let typeString =
                    try readRequiredString(row,
                                           index: 1,
                                           context:
                                           context,
                                           field: "type")

                guard let type =
                    TransactionType(rawValue:
                        typeString)
                else {
                    throw
                        GoogleSheetsClientError
                        .invalidData("\(context): invalid transaction type")
                }

                let amount: Int
                let currencyCode: String
                switch schema {
                case .legacy:
                    amount = try readInteger(row, index: 2, context: context, field: "amountInCents", minimum: 0)
                    currencyCode = Currency.euro.code
                case .multiCurrency, .current:
                    amount = try readMinorUnits(row, context: context)
                    let code = try readRequiredString(row, index: 13, context: context, field: "currencyCode")
                    guard let currency = Currency(code: code) else {
                        throw GoogleSheetsClientError.invalidData("\(context): unsupported currency \(code)")
                    }
                    currencyCode = currency.code
                }

                let note =
                    try readStringOrEmpty(row,
                                          index: 3,
                                          context:
                                          context,
                                          field:
                                          "description")

                let occurredOn =
                    try readDateOnly(row,
                                     index: 4,
                                     context:
                                     context,
                                     field:
                                     "occurredOn")

                let categoryId =
                    try readOptionalUUID(row,
                                         index: 5,
                                         context:
                                         context,
                                         field:
                                         "categoryId")

                let subcategoryId = try readOptionalUUID(row,
                                                         index: 6,
                                                         context:
                                                         context,
                                                         field:
                                                         "subcategoryId")

                let tags = try Tag.normalizedTokens(from:
                    readStringOrEmpty(row,
                                      index: 7,
                                      context:
                                      context,
                                      field: "tags"))

                let createdAt =
                    try readDate(row,
                                 index: 8,
                                 context:
                                 context,
                                 field:
                                 "createdAt")

                let updatedAt =
                    try readDate(row,
                                 index: 9,
                                 context:
                                 context,
                                 field:
                                 "updatedAt")

                let deletedAt =
                    try readOptionalDate(row,
                                         index: 10,
                                         context:
                                         context,
                                         field:
                                         "deletedAt")

                let revision =
                    try readInteger(row,
                                    index: 11,
                                    context:
                                    context,
                                    field:
                                    "revision",
                                    minimum: 1)

                let mutationId =
                    try readUUID(row,
                                 index: 12,
                                 context:
                                 context,
                                 field:
                                 "lastMutationId")

                let snapshot =
                    TransactionDTO(id: id,
                                   createdAt:
                                   createdAt,
                                   updatedAt:
                                   updatedAt,
                                   deletedAt:
                                   deletedAt,
                                   type: type,
                                   amount: amount,
                                   currencyCode: currencyCode,
                                   note: note,
                                   occurredOn:
                                   occurredOn,
                                   categoryId:
                                   categoryId,
                                   subcategoryId:
                                   subcategoryId,
                                   tags: tags)

                return RemoteSyncRecord(operation:
                    deletedAt == nil
                        ? .upsert
                        : .delete,
                    revision:
                    revision,
                    mutationId:
                    mutationId,
                    payload:
                    .transaction(snapshot))
            }
    }

    private func parseCategories(_ rows: [[Cell]]) throws -> [RemoteSyncRecord] {
        try rows
            .enumerated()
            .compactMap {
                index,
                row in
                if isBlank(row) {
                    return nil
                }

                let context =
                    "Categories row \(index + 2)"

                let id =
                    try readUUID(row,
                                 index: 0,
                                 context:
                                 context,
                                 field: "id")

                let typeString =
                    try readRequiredString(row,
                                           index: 1,
                                           context:
                                           context,
                                           field: "type")

                guard let type =
                    TransactionType(rawValue:
                        typeString)
                else {
                    throw
                        GoogleSheetsClientError
                        .invalidData("\(context): invalid category type")
                }

                let name =
                    try readRequiredString(row,
                                           index: 2,
                                           context:
                                           context,
                                           field: "name")

                let note =
                    try readStringOrEmpty(row,
                                          index: 3,
                                          context:
                                          context,
                                          field: "note")

                let createdAt =
                    try readDate(row,
                                 index: 4,
                                 context:
                                 context,
                                 field:
                                 "createdAt")

                let updatedAt =
                    try readDate(row,
                                 index: 5,
                                 context:
                                 context,
                                 field:
                                 "updatedAt")

                let deletedAt =
                    try readOptionalDate(row,
                                         index: 6,
                                         context:
                                         context,
                                         field:
                                         "deletedAt")

                let revision =
                    try readInteger(row,
                                    index: 7,
                                    context:
                                    context,
                                    field:
                                    "revision",
                                    minimum: 1)

                let mutationId =
                    try readUUID(row,
                                 index: 8,
                                 context:
                                 context,
                                 field:
                                 "lastMutationId")

                let snapshot =
                    CategoryDTO(id: id,
                                createdAt:
                                createdAt,
                                updatedAt:
                                updatedAt,
                                deletedAt:
                                deletedAt,
                                type: type,
                                name: name,
                                note: note)

                return RemoteSyncRecord(operation:
                    deletedAt == nil
                        ? .upsert
                        : .delete,
                    revision:
                    revision,
                    mutationId:
                    mutationId,
                    payload:
                    .category(snapshot))
            }
    }

    private func parseSubcategories(_ rows: [[Cell]]) throws -> [RemoteSyncRecord] {
        try rows
            .enumerated()
            .compactMap {
                index,
                row in
                if isBlank(row) {
                    return nil
                }

                let context =
                    "Subcategories row \(index + 2)"

                let id =
                    try readUUID(row,
                                 index: 0,
                                 context:
                                 context,
                                 field: "id")

                let categoryId =
                    try readUUID(row,
                                 index: 1,
                                 context:
                                 context,
                                 field:
                                 "categoryId")

                let name =
                    try readRequiredString(row,
                                           index: 2,
                                           context:
                                           context,
                                           field: "name")

                let createdAt =
                    try readDate(row,
                                 index: 3,
                                 context:
                                 context,
                                 field:
                                 "createdAt")

                let updatedAt =
                    try readDate(row,
                                 index: 4,
                                 context:
                                 context,
                                 field:
                                 "updatedAt")

                let deletedAt =
                    try readOptionalDate(row,
                                         index: 5,
                                         context:
                                         context,
                                         field:
                                         "deletedAt")

                let revision =
                    try readInteger(row,
                                    index: 6,
                                    context:
                                    context,
                                    field:
                                    "revision",
                                    minimum: 1)

                let mutationId =
                    try readUUID(row,
                                 index: 7,
                                 context:
                                 context,
                                 field:
                                 "lastMutationId")

                let snapshot =
                    SubcategoryDTO(id: id,
                                   createdAt:
                                   createdAt,
                                   updatedAt:
                                   updatedAt,
                                   deletedAt:
                                   deletedAt,
                                   categoryId:
                                   categoryId,
                                   name: name)

                return RemoteSyncRecord(operation:
                    deletedAt == nil
                        ? .upsert
                        : .delete,
                    revision:
                    revision,
                    mutationId:
                    mutationId,
                    payload:
                    .subcategory(snapshot))
            }
    }

    // MARK: - Spreadsheet validation

    private func readWorkbookVersion(_ rows: [[Cell]]) throws -> WorkbookVersion {
        let metadata = try readOwnedMetadata(rows)
        let schema = metadata["schemaVersion"].flatMap(SheetSchema.init(rawValue:))
        let schemaRow = rows.lastIndex { $0.first == .string("schemaVersion") } ?? rows.count
        let guardRow = rows.lastIndex { $0.first == .string(Self.writeGuardKey) }
        let guardSheetId = metadata[Self.writeGuardKey].flatMap(Int.init)

        if schema == .current {
            guard let guardSheetId, (0 ... Int(Int32.max)).contains(guardSheetId) else {
                throw GoogleSheetsClientError.invalidData("Missing or invalid Lootrack write guard ID")
            }
        } else if guardRow != nil {
            throw GoogleSheetsClientError.invalidData("Unexpected Lootrack write guard metadata")
        }

        return WorkbookVersion(schema: schema, schemaRow: schemaRow, guardSheetId: guardSheetId,
                               guardRow: guardRow ?? max(rows.count, schemaRow + 1))
    }

    private func readOwnedMetadata(_ rows: [[Cell]]) throws -> [String: String] {
        try validateHeaders(actual:
            rows.first,
            expected: ["key",
                       "value"],
            sheetName:
            "_Meta")

        var metadata: [String: String] = [:]

        for row
            in rows.dropFirst()
        {
            guard row.count >= 2
            else {
                continue
            }

            guard case let .string(key) = row[0],
                  case let .string(value) = row[1]
            else {
                continue
            }

            metadata[key] = value
        }

        guard metadata["appId"]
            == "lootrack"
        else {
            throw
                GoogleSheetsClientError
                .invalidData("Spreadsheet does not belong to Lootrack")
        }

        return metadata
    }

    private func validateHeaders(actual: [Cell]?,
                                 expected: [String],
                                 sheetName: String) throws
    {
        guard let actual else {
            throw
                GoogleSheetsClientError
                .invalidData("\(sheetName) has no header")
        }

        let actualHeaders =
            try actual.map {
                cell in
                guard case let .string(value) = cell
                else {
                    throw
                        GoogleSheetsClientError
                        .invalidData("\(sheetName) has an invalid header")
                }

                return value
            }

        guard actualHeaders == expected
        else {
            throw
                GoogleSheetsClientError
                .invalidData("\(sheetName) has an invalid or unsupported header")
        }
    }

    private func validateUniqueRecords(_ records:
        [RemoteSyncRecord]) throws
    {
        var keys =
            Set<SyncEntityKey>()

        for record in records {
            guard keys.insert(record.id).inserted
            else {
                throw
                    GoogleSheetsClientError
                    .invalidData("Duplicate remote entity: \(record.id)")
            }
        }
    }

    // MARK: - Cell readers

    private func readMinorUnits(_ row: [Cell], context: String) throws -> Int {
        if row.indices.contains(2) {
            switch row[2] {
            case let .number(value):
                if let amount = Int(exactly: value), (-Self.maxNumericAmount ... Self.maxNumericAmount).contains(amount) {
                    return amount
                }
            case let .string(value):
                if let amount = Int(value) {
                    return amount
                }
            case .bool:
                break
            }
        }
        throw GoogleSheetsClientError.invalidData("\(context): amount must be an exact integer")
    }

    private func readRequiredString(_ row: [Cell],
                                    index: Int,
                                    context: String,
                                    field: String) throws -> String
    {
        guard index < row.count else {
            throw
                GoogleSheetsClientError
                .invalidData("\(context): missing \(field)")
        }

        guard case let .string(value) = row[index],
              !value
              .trimmingCharacters(in:
                  .whitespacesAndNewlines)
              .isEmpty
        else {
            throw
                GoogleSheetsClientError
                .invalidData("\(context): \(field) must be a non-empty string")
        }

        return value
    }

    private func readStringOrEmpty(_ row: [Cell],
                                   index: Int,
                                   context: String,
                                   field: String) throws -> String
    {
        guard index < row.count else {
            return ""
        }

        switch row[index] {
        case let .string(value):
            return value

        default:
            throw
                GoogleSheetsClientError
                .invalidData("\(context): \(field) must be a string")
        }
    }

    private func readOptionalString(_ row: [Cell],
                                    index: Int,
                                    context: String,
                                    field: String) throws -> String?
    {
        guard index < row.count else {
            return nil
        }

        switch row[index] {
        case let .string(value):
            return value.isEmpty
                ? nil
                : value

        default:
            throw
                GoogleSheetsClientError
                .invalidData("\(context): \(field) must be a string or empty")
        }
    }

    private func readInteger(_ row: [Cell],
                             index: Int,
                             context: String,
                             field: String,
                             minimum: Int) throws -> Int
    {
        guard index < row.count,
              case let .number(value) = row[index],
              let integer =
              Int(exactly: value),
              integer >= minimum
        else {
            throw
                GoogleSheetsClientError
                .invalidData("\(context): \(field) must be an integer >= \(minimum)")
        }

        return integer
    }

    private func readUUID(_ row: [Cell],
                          index: Int,
                          context: String,
                          field: String) throws -> UUID
    {
        let value =
            try readRequiredString(row,
                                   index: index,
                                   context: context,
                                   field: field)

        guard let uuid =
            UUID(uuidString: value)
        else {
            throw
                GoogleSheetsClientError
                .invalidData("\(context): \(field) is not a valid UUID")
        }

        return uuid
    }

    private func readOptionalUUID(_ row: [Cell],
                                  index: Int,
                                  context: String,
                                  field: String) throws -> UUID?
    {
        guard let value =
            try readOptionalString(row,
                                   index: index,
                                   context: context,
                                   field: field)
        else {
            return nil
        }

        guard let uuid =
            UUID(uuidString: value)
        else {
            throw
                GoogleSheetsClientError
                .invalidData("\(context): \(field) is not a valid UUID")
        }

        return uuid
    }

    private func readDate(_ row: [Cell],
                          index: Int,
                          context: String,
                          field: String) throws -> Date
    {
        let value =
            try readRequiredString(row,
                                   index: index,
                                   context: context,
                                   field: field)

        return try parseDate(value,
                             context: context,
                             field: field)
    }

    private func readDateOnly(_ row: [Cell],
                              index: Int,
                              context: String,
                              field: String) throws -> Date
    {
        let value =
            try readRequiredString(row,
                                   index: index,
                                   context: context,
                                   field: field)

        guard let date =
            TransactionDate.date(from: value)
        else {
            throw
                GoogleSheetsClientError
                .invalidData("\(context): \(field) is not a valid date")
        }

        return date
    }

    private func readOptionalDate(_ row: [Cell],
                                  index: Int,
                                  context: String,
                                  field: String) throws -> Date?
    {
        guard let value =
            try readOptionalString(row,
                                   index: index,
                                   context: context,
                                   field: field)
        else {
            return nil
        }

        return try parseDate(value,
                             context: context,
                             field: field)
    }

    private func parseDate(_ value: String,
                           context: String,
                           field: String) throws -> Date
    {
        if let date =
            Self
                .iso8601Fractional
                .date(from: value)
        {
            return date
        }

        if let date =
            Self
                .iso8601
                .date(from: value)
        {
            return date
        }

        if let date =
            Self
                .dateOnly
                .date(from: value)
        {
            return date
        }

        throw
            GoogleSheetsClientError
            .invalidData("\(context): \(field) is not a valid date")
    }

    private func isBlank(_ row: [Cell]) -> Bool {
        row.isEmpty
            || row.allSatisfy {
                cell in
                if case let .string(value) = cell {
                    return value.isEmpty
                }

                return false
            }
    }

    // MARK: - Date formatting

    private func formatDateOnly(_ date: Date) -> String {
        TransactionDate.string(from: date)
    }

    // MARK: - HTTP

    private func readValues(ranges: [String], accessToken: String, spreadsheetId: String) async throws -> [[[Cell]]] {
        guard var components = URLComponents(string: "\(Self.baseURL)/\(spreadsheetId)/values:batchGet") else {
            throw GoogleSheetsClientError.invalidURL
        }

        components.queryItems = ranges.map { URLQueryItem(name: "ranges", value: $0) } + [URLQueryItem(name: "majorDimension", value: "ROWS"),
                                                                                          URLQueryItem(name: "valueRenderOption", value: "UNFORMATTED_VALUE")]
        guard let url = components.url else {
            throw GoogleSheetsClientError.invalidURL
        }

        let response: BatchGetResponse = try await request(url: url, accessToken: accessToken)
        guard response.valueRanges.count == ranges.count else {
            throw GoogleSheetsClientError.invalidData("Google Sheets returned an unexpected number of ranges")
        }
        return response.valueRanges.map { $0.values ?? [] }
    }

    private func request<T: Decodable>(url: URL,
                                       accessToken: String,
                                       method: String = "GET",
                                       body: Data? = nil) async throws -> T
    {
        var request =
            URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)

        request.httpMethod =
            method

        request.httpBody =
            body

        request.setValue("Bearer \(accessToken)",
                         forHTTPHeaderField:
                         "Authorization")

        request.setValue("application/json",
                         forHTTPHeaderField:
                         "Accept")

        if body != nil {
            request.setValue("application/json",
                             forHTTPHeaderField:
                             "Content-Type")
        }

        let (data,
             response) =
            try await session.data(for: request)

        guard let response =
            response
                as? HTTPURLResponse
        else {
            throw
                GoogleSheetsClientError
                .invalidResponse
        }

        guard (200 ..< 300)
            .contains(response
                .statusCode)
        else {
            let errorResponse =
                try? JSONDecoder()
                    .decode(APIErrorResponse
                        .self,
                        from: data)

            throw
                GoogleSheetsClientError
                .apiError(status:
                    response
                        .statusCode,
                    message:
                    errorResponse?
                        .error?
                        .message)
        }

        return try JSONDecoder()
            .decode(T.self,
                    from: data)
    }

    // MARK: - API models

    private struct BatchGetResponse:
        Decodable
    {
        let valueRanges: [ValueRange]

        private enum CodingKeys:
            String,
            CodingKey
        {
            case valueRanges
        }

        init(from decoder:
            Decoder) throws
        {
            let container =
                try decoder
                    .container(keyedBy:
                        CodingKeys.self)

            valueRanges =
                try container
                    .decodeIfPresent([ValueRange].self,
                                     forKey:
                                     .valueRanges)
                    ?? []
        }
    }

    private struct ValueRange:
        Decodable
    {
        let values: [[Cell]]?
    }

    private struct BatchUpdateResponse:
        Decodable
    {
        let spreadsheetId: String?
        let totalUpdatedRows: Int?
    }

    private struct SheetPropertiesResponse: Decodable {
        let sheets: [Sheet]

        struct Sheet: Decodable {
            let properties: SheetProperties
        }
    }

    private struct SheetProperties: Codable {
        let sheetId: Int
        let title: String
        let gridProperties: GridProperties?
        var hidden: Bool? = nil
    }

    private struct GridProperties: Codable {
        let rowCount: Int
        let columnCount: Int
    }

    private struct LayoutBatchUpdateRequest: Encodable {
        let requests: [LayoutRequest]
    }

    private struct LayoutRequest: Encodable {
        var addSheet: AddSheet?
        var deleteSheet: DeleteSheet?
        var appendDimension: AppendDimension?
        var updateCells: UpdateCells?
    }

    private struct AddSheet: Encodable {
        let properties: SheetProperties
    }

    private struct DeleteSheet: Encodable {
        let sheetId: Int
    }

    private struct AppendDimension: Encodable {
        let sheetId: Int
        let dimension: String
        let length: Int
    }

    private struct UpdateCells: Encodable {
        let range: GridRange
        let rows: [RowData]
        let fields = "userEnteredValue"

        init(range: GridRange, values: [[Cell]]) {
            self.range = range
            rows = values.map { row in
                RowData(values: row.map { CellData(userEnteredValue: ExtendedValue($0)) })
            }
        }
    }

    private struct GridRange: Encodable {
        let sheetId: Int
        var startRowIndex = 0
        let startColumnIndex = 0
        let endRowIndex: Int
        let endColumnIndex: Int
    }

    private struct RowData: Encodable {
        let values: [CellData]
    }

    private struct CellData: Encodable {
        let userEnteredValue: ExtendedValue?
    }

    private struct ExtendedValue: Encodable {
        var stringValue: String?
        var numberValue: Double?
        var boolValue: Bool?

        init?(_ cell: Cell) {
            switch cell {
            case let .string(value):
                guard !value.isEmpty else { return nil }
                stringValue = value
            case let .number(value):
                numberValue = value
            case let .bool(value):
                boolValue = value
            }
        }
    }

    private struct APIErrorResponse:
        Decodable
    {
        let error: APIErrorBody?
    }

    private struct APIErrorBody:
        Decodable
    {
        let message: String?
    }

    private enum Cell:
        Codable,
        Equatable
    {
        case string(String)
        case number(Double)
        case bool(Bool)

        init(from decoder:
            Decoder) throws
        {
            let container =
                try decoder
                    .singleValueContainer()

            if let value =
                try? container
                    .decode(String.self)
            {
                self =
                    .string(value)
                return
            }

            if let value =
                try? container
                    .decode(Bool.self)
            {
                self =
                    .bool(value)
                return
            }

            if let value =
                try? container
                    .decode(Double.self)
            {
                self =
                    .number(value)
                return
            }

            throw
                DecodingError
                .typeMismatch(Cell.self,
                              DecodingError
                                  .Context(codingPath:
                                      decoder
                                          .codingPath,
                                      debugDescription:
                                      "Unsupported Google Sheets cell"))
        }

        func encode(to encoder: Encoder) throws {
            var container =
                encoder
                    .singleValueContainer()

            switch self {
            case let .string(value):
                try container
                    .encode(value)

            case let .number(value):
                try container
                    .encode(value)

            case let .bool(value):
                try container
                    .encode(value)
            }
        }
    }

    // MARK: - Date parsers

    private static let iso8601Fractional: ISO8601DateFormatter = {
        let formatter =
            ISO8601DateFormatter()

        formatter.formatOptions = [.withInternetDateTime,
                                   .withFractionalSeconds]

        return formatter
    }()

    private static let iso8601: ISO8601DateFormatter = {
        let formatter =
            ISO8601DateFormatter()

        formatter.formatOptions = [.withInternetDateTime]

        return formatter
    }()

    private static let dateOnly: DateFormatter = {
        let formatter =
            DateFormatter()

        formatter.locale =
            Locale(identifier:
                "en_US_POSIX")

        formatter.calendar =
            Calendar(identifier:
                .gregorian)

        formatter.timeZone =
            TransactionDate.timeZone

        formatter.dateFormat =
            "yyyy-MM-dd"

        return formatter
    }()
}

nonisolated enum GoogleSheetsClientError:
    Error
{
    case invalidURL
    case invalidResponse

    case apiError(status: Int,
                  message: String?)

    case invalidData(String)

    case workbookChanged
    case writeConflict(SyncEntityKey)
}
