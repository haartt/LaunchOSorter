// Minimal SQLite wrapper over the system libsqlite3.

import Foundation
import SQLite3

struct AppError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class DB {
    private var handle: OpaquePointer?

    init(path: String, readOnly: Bool = false) throws {
        let flags = readOnly ? SQLITE_OPEN_READONLY : SQLITE_OPEN_READWRITE
        guard sqlite3_open_v2(path, &handle, flags, nil) == SQLITE_OK else {
            sqlite3_close(handle)
            handle = nil
            throw AppError("Cannot open database at \(path)")
        }
        sqlite3_busy_timeout(handle, 3000)
    }

    deinit { close() }

    func close() {
        sqlite3_close(handle)
        handle = nil
    }

    private var message: String { String(cString: sqlite3_errmsg(handle)) }

    func exec(_ sql: String) throws {
        guard sqlite3_exec(handle, sql, nil, nil, nil) == SQLITE_OK else { throw AppError("SQLite: \(message)") }
    }

    func rows(_ sql: String) throws -> [[String?]] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw AppError("SQLite: \(message)") }
        defer { sqlite3_finalize(stmt) }
        var out: [[String?]] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append((0..<sqlite3_column_count(stmt)).map { i in
                sqlite3_column_text(stmt, i).map { String(cString: $0) }
            })
        }
        return out
    }

    /// Runs one statement. Arguments may be Int, String or nil (bound as NULL).
    func run(_ sql: String, _ args: [Any?] = []) throws {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw AppError("SQLite: \(message)") }
        defer { sqlite3_finalize(stmt) }
        for (i, value) in args.enumerated() {
            let index = Int32(i + 1)
            switch value {
            case let int as Int: sqlite3_bind_int64(stmt, index, Int64(int))
            case let text as String: sqlite3_bind_text(stmt, index, text, -1, transient)
            default: sqlite3_bind_null(stmt, index)
            }
        }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw AppError("SQLite: \(message)") }
    }

    /// Writes a consistent single-file copy of the database (WAL included). Fails if `url` exists.
    func copy(to url: URL) throws {
        try exec("VACUUM INTO '\(url.path.replacingOccurrences(of: "'", with: "''"))'")
    }
}
