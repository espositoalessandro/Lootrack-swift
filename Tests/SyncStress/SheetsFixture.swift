import Foundation
import Synchronization

/// Evaluates the Sheets requests in arrival order. Validate each layout request
/// against a private copy and commit it only when every operation succeeds.
nonisolated final class SheetsFixture: Sendable {
    enum Failure {
        case beforeWrite
        case afterWrite
    }

    private struct Tab {
        let id: Int
        let title: String
        var rows: [[Any]] = []
        var rowCount = 1000
        var columnCount = 26
        var hidden = false

        var properties: [String: Any] {
            ["sheetId": id, "title": title, "hidden": hidden,
             "gridProperties": ["rowCount": rowCount, "columnCount": columnCount]]
        }
    }

    private struct Workbook {
        var tabs = [
            Tab(id: 0, title: "Transactions", rows: [
                ["id", "type", "amount", "description", "occurredOn", "categoryId",
                 "subcategoryId", "tags", "createdAt", "updatedAt", "deletedAt",
                 "revision", "lastMutationId", "currencyCode"],
            ]),
            Tab(id: 1, title: "Categories", rows: [
                ["id", "type", "name", "note", "createdAt", "updatedAt", "deletedAt",
                 "revision", "lastMutationId"],
            ]),
            Tab(id: 2, title: "Subcategories", rows: [
                ["id", "categoryId", "name", "createdAt", "updatedAt", "deletedAt",
                 "revision", "lastMutationId"],
            ]),
            Tab(id: 3, title: "_Meta", rows: [
                ["key", "value"], ["appId", "lootrack"], ["schemaVersion", "5"],
            ]),
        ]

        var writes = 0
        var rejectedBatches = 0
        var largestWrite = 0
        var nextFailure: Failure?
        var pauseAfterCommit: (@Sendable () -> Void)?
        var overlapNextWrites = false
        var waitingWrite: SheetsURLProtocol?
    }

    fileprivate struct Response {
        var status = 200
        let data: Data
    }

    private struct RejectedBatch: Error {
        let message: String
    }

    private let workbook = Mutex(Workbook())
    let id = UUID().uuidString

    var writes: Int { workbook.withLock { $0.writes } }
    var rejectedBatches: Int { workbook.withLock { $0.rejectedBatches } }
    var largestWrite: Int { workbook.withLock { $0.largestWrite } }
    var schema: String? { workbook.withLock { $0.tabs.first { $0.title == "_Meta" }?.rows[2][1] as? String } }

    func failNextWrite(_ failure: Failure) {
        workbook.withLock { $0.nextFailure = failure }
    }

    func pauseResponseAfterNextWrite(_ onCommit: @escaping @Sendable () -> Void) {
        workbook.withLock { $0.pauseAfterCommit = onCommit }
    }

    func overlapNextTwoWrites() {
        workbook.withLock { $0.overlapNextWrites = true }
    }

    func duplicateFirstTransaction() {
        workbook.withLock { state in
            let row = state.tabs[0].rows[1]
            state.tabs[0].rows.append(row)
        }
    }

    func useLegacyTransactionTab() -> UUID {
        let id = UUID()
        workbook.withLock { state in
            state.tabs[0].rows[0][2] = "amountInCents"
            state.tabs[0].rows[0].removeLast()
            state.tabs[0].rows.append([id.uuidString, "expense", 12_345, "Legacy rail ticket", "2026-01-04",
                                       "", "", "Rail", "2026-01-04T10:00:00.000Z",
                                       "2026-01-04T10:00:00.000Z", "", 1, UUID().uuidString])
            state.tabs[0].columnCount = 13
            state.tabs[3].rows[2][1] = "4"
        }
        return id
    }

    fileprivate func respond(to connection: SheetsURLProtocol) {
        let responses = workbook.withLock { state -> [(SheetsURLProtocol, Result<Response, Error>)] in
            let request = connection.request
            let route = request.url?.lastPathComponent
            switch (request.httpMethod, route) {
            case ("GET", "values:batchGet"):
                return [(connection, Result { try readValues(request, from: state.tabs) })]

            case ("GET", id):
                return [(connection, Result {
                    try json(["sheets": state.tabs.map { ["properties": $0.properties] }])
                })]

            case ("POST", "\(id):batchUpdate"), ("POST", "values:batchUpdate"):
                if state.overlapNextWrites {
                    guard let waiting = state.waitingWrite else {
                        state.waitingWrite = connection
                        return []
                    }

                    state.waitingWrite = nil
                    state.overlapNextWrites = false
                    // Both writers have prepared a batch. Process device A first.
                    let ordered = [waiting, connection].sorted {
                        ($0.request.value(forHTTPHeaderField: "Authorization") ?? "")
                            < ($1.request.value(forHTTPHeaderField: "Authorization") ?? "")
                    }
                    return ordered.map { ($0, write($0.request, to: &state)) }
                }

                let result = write(request, to: &state)
                if let onCommit = state.pauseAfterCommit, case let .success(response) = result, response.status == 200 {
                    state.pauseAfterCommit = nil
                    onCommit()
                    return []
                }
                return [(connection, result)]

            default:
                return [(connection, .failure(URLError(.unsupportedURL)))]
            }
        }

        for (request, response) in responses {
            request.deliver(response)
        }
    }

    private func json(_ value: [String: Any], status: Int = 200) throws -> Response {
        Response(status: status, data: try JSONSerialization.data(withJSONObject: value))
    }

    private func readValues(_ request: URLRequest, from tabs: [Tab]) throws -> Response {
        guard let url = request.url, let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
            throw URLError(.badURL)
        }
        let ranges = query.filter { $0.name == "ranges" }.compactMap(\.value)
        let values = try ranges.map { range in
            let title = range.components(separatedBy: "!")[0].trimmingCharacters(in: CharacterSet(charactersIn: "'"))
            guard let tab = tabs.first(where: { $0.title == title }) else {
                throw RejectedBatch(message: "Unknown tab \(title)")
            }
            return ["values": tab.rows]
        }
        return try json(["valueRanges": values])
    }

    private func write(_ request: URLRequest, to state: inout Workbook) -> Result<Response, Error> {
        Result {
            let failure = state.nextFailure
            state.nextFailure = nil
            if failure == .beforeWrite {
                throw URLError(.networkConnectionLost)
            }

            let body = try requestBody(request)
            guard let batch = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
                throw URLError(.badServerResponse)
            }

            var tabs = state.tabs
            do {
                if let requests = batch["requests"] as? [[String: Any]] {
                    for operation in requests {
                        try apply(operation, to: &tabs)
                    }
                } else if let ranges = batch["data"] as? [[String: Any]] {
                    // Model the older unconditional endpoint as well so the race
                    // tests still detect a return to fixed-range overwrites.
                    for entry in ranges {
                        guard let range = entry["range"] as? String,
                              let index = tabs.firstIndex(where: { range.hasPrefix("\($0.title)!A1:") }),
                              let rows = entry["values"] as? [[Any]]
                        else {
                            throw RejectedBatch(message: "Invalid values range")
                        }
                        tabs[index].rows.replaceSubrange(0 ..< min(tabs[index].rows.count, rows.count), with: rows)
                    }
                } else {
                    throw RejectedBatch(message: "Missing write operations")
                }
            } catch let error as RejectedBatch {
                state.rejectedBatches += 1
                return try json(["error": ["message": error.message]], status: 400)
            }

            state.tabs = tabs
            state.writes += 1
            state.largestWrite = max(state.largestWrite, body.count)

            if failure == .afterWrite {
                throw URLError(.networkConnectionLost)
            }
            return try json([:])
        }
    }

    private func apply(_ operation: [String: Any], to tabs: inout [Tab]) throws {
        if let delete = operation["deleteSheet"] as? [String: Any], let id = delete["sheetId"] as? Int {
            guard let index = tabs.firstIndex(where: { $0.id == id }) else {
                throw RejectedBatch(message: "No sheet with ID \(id)")
            }
            tabs.remove(at: index)
        } else if let add = operation["addSheet"] as? [String: Any],
                  let properties = add["properties"] as? [String: Any],
                  let id = properties["sheetId"] as? Int, let title = properties["title"] as? String,
                  let grid = properties["gridProperties"] as? [String: Int],
                  let rowCount = grid["rowCount"], let columnCount = grid["columnCount"]
        {
            guard !tabs.contains(where: { $0.id == id || $0.title == title }) else {
                throw RejectedBatch(message: "Sheet ID or title already exists")
            }
            tabs.append(Tab(id: id, title: title, rowCount: rowCount, columnCount: columnCount,
                            hidden: properties["hidden"] as? Bool ?? false))
        } else if let append = operation["appendDimension"] as? [String: Any],
                  let id = append["sheetId"] as? Int, let length = append["length"] as? Int,
                  let index = tabs.firstIndex(where: { $0.id == id })
        {
            switch append["dimension"] as? String {
            case "ROWS": tabs[index].rowCount += length
            case "COLUMNS": tabs[index].columnCount += length
            default: throw RejectedBatch(message: "Invalid dimension")
            }
        } else if let update = operation["updateCells"] as? [String: Any],
                  let range = update["range"] as? [String: Int],
                  let id = range["sheetId"], let index = tabs.firstIndex(where: { $0.id == id }),
                  let data = update["rows"] as? [[String: Any]], update["fields"] as? String == "userEnteredValue"
        {
            try updateCells(range: range, data: data, tab: &tabs[index])
        } else {
            throw RejectedBatch(message: "Invalid layout request")
        }
    }

    private func updateCells(range: [String: Int], data: [[String: Any]], tab: inout Tab) throws {
        guard let endRow = range["endRowIndex"], let endColumn = range["endColumnIndex"],
              endRow <= tab.rowCount, endColumn <= tab.columnCount,
              let startRow = range["startRowIndex"], let startColumn = range["startColumnIndex"],
              startRow <= endRow, startColumn <= endColumn, data.count <= endRow - startRow
        else {
            throw RejectedBatch(message: "Update falls outside the grid")
        }

        let writtenEnd = startRow + data.count
        while tab.rows.count < writtenEnd { tab.rows.append([]) }
        let affectedEnd = min(endRow, tab.rows.count)
        guard startRow < affectedEnd else { return }
        for row in startRow ..< affectedEnd {
            let cells = row < writtenEnd ? data[row - startRow]["values"] as? [[String: Any]] ?? [] : []
            var values = tab.rows[row]
            while values.count < endColumn { values.append("") }
            for column in startColumn ..< endColumn {
                let offset = column - startColumn
                let value = offset < cells.count ? cells[offset]["userEnteredValue"] as? [String: Any] : nil
                values[column] = value?["stringValue"] ?? value?["numberValue"] ?? value?["boolValue"] ?? ""
            }
            while values.last as? String == "" { values.removeLast() }
            tab.rows[row] = values
        }
        while tab.rows.last?.isEmpty == true { tab.rows.removeLast() }
    }

    private func requestBody(_ request: URLRequest) throws -> Data {
        if let body = request.httpBody {
            return body
        }

        guard let stream = request.httpBodyStream else {
            throw URLError(.badServerResponse)
        }
        stream.open()
        defer { stream.close() }

        var buffer = [UInt8](repeating: 0, count: 16_384)
        var body = Data()
        while true {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count == 0 { return body }
            guard count > 0 else {
                throw stream.streamError ?? URLError(.badServerResponse)
            }
            body.append(contentsOf: buffer.prefix(count))
        }
    }
}

nonisolated final class SheetsURLProtocol: URLProtocol, @unchecked Sendable {
    private static let fixtures = Mutex<[String: SheetsFixture]>([:])

    static func session(for fixture: SheetsFixture) -> URLSession {
        fixtures.withLock { $0[fixture.id] = fixture }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [Self.self]
        configuration.timeoutIntervalForRequest = 15
        return URLSession(configuration: configuration)
    }

    static func remove(_ fixture: SheetsFixture) {
        fixtures.withLock { $0[fixture.id] = nil }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "sheets.googleapis.com",
              url.pathComponents.count >= 4,
              let id = url.pathComponents[3].components(separatedBy: ":").first,
              let fixture = Self.fixtures.withLock({ $0[id] })
        else {
            deliver(.failure(URLError(.unsupportedURL)))
            return
        }

        fixture.respond(to: self)
    }

    override func stopLoading() {}

    fileprivate func deliver(_ result: Result<SheetsFixture.Response, Error>) {
        switch result {
        case let .success(reply):
            let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil,
                                           headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: reply.data)
            client?.urlProtocolDidFinishLoading(self)
        case let .failure(error):
            client?.urlProtocol(self, didFailWithError: error)
        }
    }
}
