import Foundation
import SQLite3

/// SQLite on the phone: the sidebar and recently opened chats as they last looked, so the app
/// draws them at launch instead of waiting for the Mac. The Mac stays the source of truth; every
/// live snapshot replaces what's cached here.
public actor LocalStore {
  public static let shared = LocalStore(url: LocalStore.defaultURL)

  /// Chats kept on disk; older ones are dropped as new ones are saved.
  static let maxThreads = 40

  private let url: URL
  private var db: OpaquePointer?

  public init(url: URL) {
    self.url = url
  }

  static var defaultURL: URL {
    let folder = URL.applicationSupportDirectory
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder.appending(path: "synara-cache.sqlite")
  }

  // MARK: Shell

  public func shell() -> ShellState.Cache? {
    read("SELECT json FROM shell WHERE id = 1", bind: { _ in })
  }

  public func saveShell(_ cache: ShellState.Cache) {
    write("INSERT OR REPLACE INTO shell (id, json) VALUES (1, ?)", value: cache) { _ in }
  }

  // MARK: Threads

  public func thread(_ id: String) -> ThreadState.Cache? {
    read("SELECT json FROM threads WHERE id = ?") { statement in bindText(statement, 1, id) }
  }

  public func saveThread(_ id: String, _ cache: ThreadState.Cache) {
    write("INSERT OR REPLACE INTO threads (id, json, saved_at) VALUES (?, ?, ?)", value: cache, valueIndex: 2) {
      statement in
      bindText(statement, 1, id)
      sqlite3_bind_double(statement, 3, Date.now.timeIntervalSince1970)
    }
    exec(
      """
      DELETE FROM threads WHERE id NOT IN (
        SELECT id FROM threads ORDER BY saved_at DESC LIMIT \(Self.maxThreads))
      """)
  }

  /// Unpairing or pairing another Mac: nothing from the old one should show.
  public func clear() {
    exec("DELETE FROM shell; DELETE FROM threads;")
  }

  // MARK: SQLite

  private func open() -> OpaquePointer? {
    if let db { return db }
    var handle: OpaquePointer?
    let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
    guard sqlite3_open_v2(url.path, &handle, flags, nil) == SQLITE_OK else {
      sqlite3_close(handle)
      return nil
    }
    db = handle
    exec(
      """
      PRAGMA journal_mode = WAL;
      CREATE TABLE IF NOT EXISTS shell (id INTEGER PRIMARY KEY CHECK (id = 1), json BLOB NOT NULL);
      CREATE TABLE IF NOT EXISTS threads (id TEXT PRIMARY KEY, json BLOB NOT NULL, saved_at REAL NOT NULL);
      CREATE INDEX IF NOT EXISTS threads_saved_at ON threads (saved_at);
      """)
    return handle
  }

  private func exec(_ sql: String) {
    guard let db = open() else { return }
    sqlite3_exec(db, sql, nil, nil, nil)
  }

  private func read<T: Decodable>(_ sql: String, bind: (OpaquePointer) -> Void) -> T? {
    guard let db = open() else { return nil }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return nil }
    defer { sqlite3_finalize(statement) }
    bind(statement)
    guard sqlite3_step(statement) == SQLITE_ROW, let bytes = sqlite3_column_blob(statement, 0) else { return nil }
    let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, 0)))
    // A cache written by an older build that no longer decodes is simply ignored.
    return try? JSONDecoder().decode(T.self, from: data)
  }

  private func write<T: Encodable>(
    _ sql: String, value: T, valueIndex: Int32 = 1, bind: (OpaquePointer) -> Void
  ) {
    guard let db = open(), let data = try? JSONEncoder().encode(value) else { return }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
    defer { sqlite3_finalize(statement) }
    bind(statement)
    data.withUnsafeBytes { buffer in
      _ = sqlite3_bind_blob(statement, valueIndex, buffer.baseAddress, Int32(buffer.count), SQLITE_TRANSIENT)
    }
    sqlite3_step(statement)
  }
}

/// SQLite copies the bytes before the call returns.
private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private func bindText(_ statement: OpaquePointer, _ index: Int32, _ text: String) {
  sqlite3_bind_text(statement, index, text, -1, SQLITE_TRANSIENT)
}
