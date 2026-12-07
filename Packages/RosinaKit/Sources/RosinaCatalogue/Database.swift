import Foundation
import CSQLite

/// An error reported by SQLite.
public struct DatabaseError: Error, CustomStringConvertible, Equatable {
    public let code: Int32
    public let message: String
    public var description: String { "SQLite error \(code): \(message)" }
}

/// A value that can be bound to, or read from, a SQLite statement.
public enum SQLValue: Equatable {
    case null
    case integer(Int64)
    case real(Double)
    case text(String)
    case blob(Data)

    public var int64: Int64? {
        switch self {
        case .integer(let v): return v
        case .real(let v): return Int64(v)
        default: return nil
        }
    }

    public var double: Double? {
        switch self {
        case .real(let v): return v
        case .integer(let v): return Double(v)
        default: return nil
        }
    }

    public var string: String? {
        if case .text(let v) = self { return v }
        return nil
    }
}

/// One result row, addressed by column name.
public struct Row {
    let values: [String: SQLValue]
    public subscript(_ column: String) -> SQLValue { values[column] ?? .null }
}

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// Minimal thread-safe wrapper around one SQLite connection.
final class Database {
    private var handle: OpaquePointer?
    private let lock = NSRecursiveLock()

    init(path: String) throws {
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        let result = sqlite3_open_v2(path, &handle, flags, nil)
        guard result == SQLITE_OK else {
            let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "cannot open database"
            sqlite3_close(handle)
            handle = nil
            throw DatabaseError(code: result, message: message)
        }
        sqlite3_busy_timeout(handle, 5000)
    }

    deinit { sqlite3_close(handle) }

    private func error(_ code: Int32) -> DatabaseError {
        DatabaseError(code: code, message: String(cString: sqlite3_errmsg(handle)))
    }

    private func prepare(_ sql: String, _ parameters: [SQLValue]) throws -> OpaquePointer {
        var statement: OpaquePointer?
        let result = sqlite3_prepare_v2(handle, sql, -1, &statement, nil)
        guard result == SQLITE_OK, let statement else { throw error(result) }
        for (offset, value) in parameters.enumerated() {
            let index = Int32(offset + 1)
            let bindResult: Int32
            switch value {
            case .null: bindResult = sqlite3_bind_null(statement, index)
            case .integer(let v): bindResult = sqlite3_bind_int64(statement, index, v)
            case .real(let v): bindResult = sqlite3_bind_double(statement, index, v)
            case .text(let v): bindResult = sqlite3_bind_text(statement, index, v, -1, SQLITE_TRANSIENT_DESTRUCTOR)
            case .blob(let v):
                bindResult = v.withUnsafeBytes {
                    sqlite3_bind_blob(statement, index, $0.baseAddress, Int32(v.count), SQLITE_TRANSIENT_DESTRUCTOR)
                }
            }
            guard bindResult == SQLITE_OK else {
                sqlite3_finalize(statement)
                throw error(bindResult)
            }
        }
        return statement
    }

    /// Runs a statement that returns no rows. Returns the number of changed rows.
    @discardableResult
    func execute(_ sql: String, _ parameters: [SQLValue] = []) throws -> Int {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW { result = sqlite3_step(statement) }
        guard result == SQLITE_DONE else { throw error(result) }
        return Int(sqlite3_changes(handle))
    }

    /// Runs several semicolon-separated statements with no parameters.
    func executeScript(_ sql: String) throws {
        lock.lock(); defer { lock.unlock() }
        let result = sqlite3_exec(handle, sql, nil, nil, nil)
        guard result == SQLITE_OK else { throw error(result) }
    }

    func query(_ sql: String, _ parameters: [SQLValue] = []) throws -> [Row] {
        lock.lock(); defer { lock.unlock() }
        let statement = try prepare(sql, parameters)
        defer { sqlite3_finalize(statement) }
        var rows: [Row] = []
        let columnCount = sqlite3_column_count(statement)
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            var values: [String: SQLValue] = [:]
            for column in 0..<columnCount {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: values[name] = .integer(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: values[name] = .real(sqlite3_column_double(statement, column))
                case SQLITE_TEXT: values[name] = .text(String(cString: sqlite3_column_text(statement, column)))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    if let bytes = sqlite3_column_blob(statement, column), count > 0 {
                        values[name] = .blob(Data(bytes: bytes, count: count))
                    } else {
                        values[name] = .blob(Data())
                    }
                default: values[name] = .null
                }
            }
            rows.append(Row(values: values))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw error(result) }
        return rows
    }

    var lastInsertRowID: Int64 {
        lock.lock(); defer { lock.unlock() }
        return sqlite3_last_insert_rowid(handle)
    }

    /// Runs `body` inside a transaction, rolling back if it throws.
    func transaction<T>(_ body: () throws -> T) throws -> T {
        lock.lock(); defer { lock.unlock() }
        try executeScript("BEGIN IMMEDIATE")
        do {
            let value = try body()
            try executeScript("COMMIT")
            return value
        } catch {
            try? executeScript("ROLLBACK")
            throw error
        }
    }
}
