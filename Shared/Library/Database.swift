import Foundation
import SQLite3

/// A small SQLite file: just enough to run a statement and read its rows.
final class Database {
    enum Value {
        case text(String), int(Int64), real(Double), null
    }

    struct Row {
        fileprivate let statement: OpaquePointer
        func text(_ column: Int32) -> String { sqlite3_column_text(statement, column).map { String(cString: $0) } ?? "" }
        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }
        func date(_ column: Int32) -> Date { Date(timeIntervalSince1970: sqlite3_column_double(statement, column)) }
    }

    private nonisolated(unsafe) var handle: OpaquePointer?

    /// Opens the file, or a database in memory when `file` is nil. If the file can't be read
    /// it is put aside and a new one started: losing history beats not opening at all.
    init(file: URL?) {
        if let file {
            let files = FileManager.default
            try? files.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !open(file.path(percentEncoded: false)) {
                try? files.moveItem(at: file, to: file.deletingPathExtension().appendingPathExtension("broken-\(Int(Date.now.timeIntervalSince1970))"))
                _ = open(file.path(percentEncoded: false))
            }
        } else {
            _ = open(":memory:")
        }
    }

    deinit { sqlite3_close(handle) }

    private func open(_ path: String) -> Bool {
        guard sqlite3_open(path, &handle) == SQLITE_OK,
              sqlite3_exec(handle, "PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON; SELECT count(*) FROM sqlite_master;", nil, nil, nil) == SQLITE_OK
        else {
            sqlite3_close(handle)
            handle = nil
            return false
        }
        return true
    }

    @discardableResult
    func run(_ sql: String, _ values: [Value] = []) -> Bool {
        var done = false
        step(sql, values) { _ in } finished: { done = $0 }
        return done
    }

    func rows<Result>(_ sql: String, _ values: [Value] = [], _ read: (Row) -> Result) -> [Result] {
        var results: [Result] = []
        step(sql, values) { results.append(read($0)) } finished: { _ in }
        return results
    }

    /// All of it or none of it, and much faster than one at a time.
    func together(_ work: () -> Void) {
        run("BEGIN")
        work()
        run("COMMIT")
    }

    private func step(_ sql: String, _ values: [Value], row: (Row) -> Void, finished: (Bool) -> Void) {
        var statement: OpaquePointer?
        guard let handle, sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return finished(false) }
        defer { sqlite3_finalize(statement) }
        let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let place = Int32(index + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, place, text, -1, copy)
            case .int(let int): sqlite3_bind_int64(statement, place, int)
            case .real(let real): sqlite3_bind_double(statement, place, real)
            case .null: sqlite3_bind_null(statement, place)
            }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(Row(statement: statement))
            case SQLITE_DONE: return finished(true)
            default: return finished(false)
            }
        }
    }
}

extension URL {
    /// Where Brauser keeps what it remembers.
    static let brauserSupport = URL.applicationSupportDirectory.appending(path: "Brauser", directoryHint: .isDirectory)
}
