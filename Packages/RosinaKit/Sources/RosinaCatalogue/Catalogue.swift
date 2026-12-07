import Foundation

/// The Rosina catalogue: a persistent SQLite database of photograph references,
/// metadata, ratings and colour labels.
///
/// The catalogue never opens original photographs for writing. Removing a
/// photograph from the catalogue removes only its catalogue row.
public final class Catalogue: @unchecked Sendable {
    public static let currentSchemaVersion = 7

    public let url: URL?
    private let database: Database

    /// Opens (creating if necessary) the catalogue stored at `url`.
    public init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        self.url = url
        self.database = try Database(path: url.path)
        try configureAndMigrate()
    }

    /// Opens a temporary in-memory catalogue (used by tests).
    public init() throws {
        self.url = nil
        self.database = try Database(path: ":memory:")
        try configureAndMigrate()
    }

    // MARK: Schema

    /// One step of the schema history. Steps run in order and each ends by
    /// setting `user_version`; a catalogue at version N runs steps N+1 onwards.
    struct Migration {
        let version: Int
        let sql: String
        /// Steps that rebuild a table referenced by other tables must run with
        /// foreign keys off, so dropping the old table does not cascade.
        var rebuildsTables = false
    }

    static let photoColumns = """
        id, original_path, file_name, folder_path, file_type, is_raw, file_size, file_modified_at,
        pixel_width, pixel_height, capture_date, camera_make, camera_model, lens_model, iso, aperture,
        shutter_speed, focal_length, rating, color_label, imported_at
        """

    static let migrations: [Migration] = [
        Migration(version: 1, sql: """
            CREATE TABLE photos (
                id               INTEGER PRIMARY KEY AUTOINCREMENT,
                original_path    TEXT NOT NULL UNIQUE,
                file_name        TEXT NOT NULL,
                folder_path      TEXT NOT NULL,
                file_type        TEXT NOT NULL,
                is_raw           INTEGER NOT NULL DEFAULT 0,
                file_size        INTEGER NOT NULL DEFAULT 0,
                file_modified_at REAL,
                pixel_width      INTEGER,
                pixel_height     INTEGER,
                capture_date     REAL,
                camera_make      TEXT,
                camera_model     TEXT,
                lens_model       TEXT,
                iso              INTEGER,
                aperture         REAL,
                shutter_speed    REAL,
                focal_length     REAL,
                rating           INTEGER NOT NULL DEFAULT 0 CHECK (rating BETWEEN 0 AND 5),
                color_label      INTEGER NOT NULL DEFAULT 0,
                imported_at      REAL NOT NULL
            );
            CREATE INDEX photos_folder ON photos(folder_path);
            CREATE INDEX photos_capture ON photos(capture_date);
            CREATE INDEX photos_rating ON photos(rating);
            CREATE INDEX photos_camera ON photos(camera_model);
            PRAGMA user_version = 1;
            """),
        // Non-destructive edits: settings and history are JSON documents owned by Develop.
        Migration(version: 2, sql: """
            CREATE TABLE edits (
                photo_id   INTEGER PRIMARY KEY REFERENCES photos(id) ON DELETE CASCADE,
                settings   BLOB NOT NULL,
                history    BLOB,
                updated_at REAL NOT NULL
            );
            PRAGMA user_version = 2;
            """),
        // Culling: the analysis (owned by Culling) and the photographer's own decision.
        Migration(version: 3, sql: """
            CREATE TABLE culling (
                photo_id      INTEGER PRIMARY KEY REFERENCES photos(id) ON DELETE CASCADE,
                analysis      BLOB,
                user_category TEXT,
                analysed_at   REAL
            );
            PRAGMA user_version = 3;
            """),
        // Actions an external Claude client asked for, waiting for approval in Rosina.
        Migration(version: 4, sql: """
            CREATE TABLE assistant_requests (
                id          INTEGER PRIMARY KEY AUTOINCREMENT,
                created_at  REAL NOT NULL,
                tool        TEXT NOT NULL,
                input       TEXT NOT NULL,
                description TEXT NOT NULL,
                status      TEXT NOT NULL DEFAULT 'pending',
                result      TEXT
            );
            PRAGMA user_version = 4;
            """),
        // Delivery services (Pixieset).
        Migration(version: 5, sql: """
            CREATE TABLE delivery_members (
                collection_id TEXT NOT NULL,
                photo_id      INTEGER NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                added_at      REAL NOT NULL,
                delivered_at  REAL,
                exported_path TEXT,
                PRIMARY KEY (collection_id, photo_id)
            );
            PRAGMA user_version = 5;
            """),
        // Organising: flags, titles, virtual copies (a second catalogue entry for
        // the same file, so the file path is unique only among masters),
        // keywords, collections and snapshots.
        Migration(version: 6, sql: """
            CREATE TABLE photos_v6 (
                id               INTEGER PRIMARY KEY AUTOINCREMENT,
                original_path    TEXT NOT NULL,
                file_name        TEXT NOT NULL,
                folder_path      TEXT NOT NULL,
                file_type        TEXT NOT NULL,
                is_raw           INTEGER NOT NULL DEFAULT 0,
                file_size        INTEGER NOT NULL DEFAULT 0,
                file_modified_at REAL,
                pixel_width      INTEGER,
                pixel_height     INTEGER,
                capture_date     REAL,
                camera_make      TEXT,
                camera_model     TEXT,
                lens_model       TEXT,
                iso              INTEGER,
                aperture         REAL,
                shutter_speed    REAL,
                focal_length     REAL,
                rating           INTEGER NOT NULL DEFAULT 0 CHECK (rating BETWEEN 0 AND 5),
                color_label      INTEGER NOT NULL DEFAULT 0,
                imported_at      REAL NOT NULL,
                flag             INTEGER NOT NULL DEFAULT 0 CHECK (flag BETWEEN -1 AND 1),
                title            TEXT,
                caption          TEXT,
                master_id        INTEGER REFERENCES photos(id) ON DELETE CASCADE,
                copy_name        TEXT,
                import_name      TEXT
            );
            INSERT INTO photos_v6 (\(photoColumns)) SELECT \(photoColumns) FROM photos;
            DROP TABLE photos;
            ALTER TABLE photos_v6 RENAME TO photos;
            CREATE UNIQUE INDEX photos_original ON photos(original_path) WHERE master_id IS NULL;
            CREATE INDEX photos_master ON photos(master_id);
            CREATE INDEX photos_folder ON photos(folder_path);
            CREATE INDEX photos_capture ON photos(capture_date);
            CREATE INDEX photos_rating ON photos(rating);
            CREATE INDEX photos_camera ON photos(camera_model);
            CREATE TABLE keywords (
                id   INTEGER PRIMARY KEY AUTOINCREMENT,
                name TEXT NOT NULL UNIQUE COLLATE NOCASE
            );
            CREATE TABLE photo_keywords (
                photo_id   INTEGER NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                keyword_id INTEGER NOT NULL REFERENCES keywords(id) ON DELETE CASCADE,
                PRIMARY KEY (photo_id, keyword_id)
            );
            CREATE TABLE collections (
                id          INTEGER PRIMARY KEY AUTOINCREMENT,
                name        TEXT NOT NULL,
                smart_rules BLOB,
                created_at  REAL NOT NULL
            );
            CREATE TABLE collection_photos (
                collection_id INTEGER NOT NULL REFERENCES collections(id) ON DELETE CASCADE,
                photo_id      INTEGER NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                added_at      REAL NOT NULL,
                PRIMARY KEY (collection_id, photo_id)
            );
            CREATE TABLE snapshots (
                id         INTEGER PRIMARY KEY AUTOINCREMENT,
                photo_id   INTEGER NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                name       TEXT NOT NULL,
                settings   BLOB NOT NULL,
                created_at REAL NOT NULL
            );
            PRAGMA user_version = 6;
            """, rebuildsTables: true),
        // Locations, for the map.
        Migration(version: 7, sql: """
            ALTER TABLE photos ADD COLUMN latitude REAL;
            ALTER TABLE photos ADD COLUMN longitude REAL;
            PRAGMA user_version = 7;
            """),
    ]

    private func configureAndMigrate() throws {
        try database.executeScript("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;")
        try Self.migrate(database)
    }

    /// Brings a database up to the current schema, one step at a time.
    static func migrate(_ database: Database, upTo target: Int = currentSchemaVersion) throws {
        let version = Int(try database.query("PRAGMA user_version").first?["user_version"].int64 ?? 0)
        for step in migrations where step.version > version && step.version <= target {
            if step.rebuildsTables { try database.executeScript("PRAGMA foreign_keys = OFF;") }
            do {
                try database.transaction { try database.executeScript(step.sql) }
            } catch {
                if step.rebuildsTables { try? database.executeScript("PRAGMA foreign_keys = ON;") }
                throw error
            }
            if step.rebuildsTables {
                try database.executeScript("PRAGMA foreign_keys = ON;")
                // Every reference must still point at an existing row.
                guard try database.query("PRAGMA foreign_key_check").isEmpty else {
                    throw DatabaseError(code: 19, message: "Catalogue upgrade to version \(step.version) left broken references")
                }
            }
        }
    }

    public func schemaVersion() throws -> Int {
        Int(try database.query("PRAGMA user_version").first?["user_version"].int64 ?? 0)
    }

    // MARK: Adding and removing

    /// Adds a photograph reference. Returns the new record, or `nil` when a
    /// photograph with the same original path is already in the catalogue.
    @discardableResult
    public func add(_ photo: NewPhoto, importedAt: Date = Date()) throws -> PhotoRecord? {
        let url = URL(fileURLWithPath: photo.originalPath)
        return try database.transaction {
            let changed = try database.execute("""
                INSERT OR IGNORE INTO photos
                (original_path, file_name, folder_path, file_type, is_raw, file_size, file_modified_at,
                 pixel_width, pixel_height, capture_date, camera_make, camera_model, lens_model,
                 iso, aperture, shutter_speed, focal_length, imported_at, import_name, latitude, longitude)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
                """, [
                    .text(photo.originalPath),
                    .text(url.lastPathComponent),
                    .text(url.deletingLastPathComponent().path),
                    .text(photo.fileType),
                    .integer(photo.isRaw ? 1 : 0),
                    .integer(photo.fileSize),
                    Self.value(photo.fileModifiedAt),
                    Self.value(photo.pixelWidth),
                    Self.value(photo.pixelHeight),
                    Self.value(photo.captureDate),
                    Self.value(photo.cameraMake),
                    Self.value(photo.cameraModel),
                    Self.value(photo.lensModel),
                    Self.value(photo.iso),
                    Self.value(photo.aperture),
                    Self.value(photo.shutterSpeed),
                    Self.value(photo.focalLength),
                    .real(importedAt.timeIntervalSince1970),
                    Self.value(photo.importName),
                    Self.value(photo.latitude),
                    Self.value(photo.longitude),
                ])
            guard changed == 1 else { return nil }
            return try self.photo(id: database.lastInsertRowID)
        }
    }

    /// A photograph with this file name (now, or when it was imported) and size is already catalogued.
    public func hasPhoto(fileName: String, fileSize: Int64) throws -> Bool {
        try !database.query("""
            SELECT 1 FROM photos WHERE (file_name = ? OR import_name = ?) AND file_size = ? AND master_id IS NULL LIMIT 1
            """, [.text(fileName), .text(fileName), .integer(fileSize)]).isEmpty
    }

    public func contains(originalPath: String) throws -> Bool {
        try !database.query("SELECT 1 FROM photos WHERE original_path = ? AND master_id IS NULL LIMIT 1",
                            [.text(originalPath)]).isEmpty
    }

    /// Removes catalogue entries only. Original files are left untouched.
    public func removeFromCatalogue(ids: [Int64]) throws {
        try database.transaction {
            for id in ids {
                try database.execute("DELETE FROM photos WHERE id = ?", [.integer(id)])
            }
        }
    }

    // MARK: Locations

    /// Sets (or with `nil` clears) where photographs were taken.
    public func setLocation(latitude: Double?, longitude: Double?, forPhotoIDs ids: [Int64]) throws {
        let valid = latitude.map { (-90...90).contains($0) } ?? true && longitude.map { (-180...180).contains($0) } ?? true
        guard valid, (latitude == nil) == (longitude == nil) else {
            throw DatabaseError(code: 20, message: "Not a valid location")
        }
        try database.transaction {
            for id in ids {
                try database.execute("UPDATE photos SET latitude = ?, longitude = ? WHERE id = ?",
                                     [Self.value(latitude), Self.value(longitude), .integer(id)])
            }
        }
    }

    // MARK: Flags, titles and captions

    public func setFlag(_ flag: PhotoFlag, forPhotoIDs ids: [Int64]) throws {
        try database.transaction {
            for id in ids {
                try database.execute("UPDATE photos SET flag = ? WHERE id = ?", [.integer(Int64(flag.rawValue)), .integer(id)])
            }
        }
    }

    public func setTitle(_ title: String?, caption: String?, forPhotoID id: Int64) throws {
        func clean(_ text: String?) -> SQLValue {
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return .null }
            return .text(text)
        }
        try database.execute("UPDATE photos SET title = ?, caption = ? WHERE id = ?",
                             [clean(title), clean(caption), .integer(id)])
    }

    // MARK: Virtual copies

    /// Makes a second catalogue entry for the same file, with its own rating,
    /// flag, keywords and edits (starting from the source's current edit).
    /// No file is copied.
    @discardableResult
    public func createVirtualCopy(of id: Int64, at date: Date = Date()) throws -> PhotoRecord? {
        guard let source = try photo(id: id) else { return nil }
        let master = source.masterID ?? source.id
        return try database.transaction {
            let existing = Int(try database.query("SELECT COUNT(*) AS n FROM photos WHERE master_id = ?",
                                                  [.integer(master)]).first?["n"].int64 ?? 0)
            let columns = "original_path, file_name, folder_path, file_type, is_raw, file_size, file_modified_at, pixel_width, pixel_height, capture_date, camera_make, camera_model, lens_model, iso, aperture, shutter_speed, focal_length, rating, color_label, flag, title, caption, latitude, longitude"
            try database.execute("""
                INSERT INTO photos (\(columns), imported_at, master_id, copy_name)
                SELECT \(columns), ?, ?, ? FROM photos WHERE id = ?
                """, [.real(date.timeIntervalSince1970), .integer(master), .text("Copy \(existing + 1)"), .integer(id)])
            let copyID = database.lastInsertRowID
            try database.execute("""
                INSERT INTO edits (photo_id, settings, history, updated_at)
                SELECT ?, settings, NULL, ? FROM edits WHERE photo_id = ?
                """, [.integer(copyID), .real(date.timeIntervalSince1970), .integer(id)])
            try database.execute("INSERT INTO photo_keywords (photo_id, keyword_id) SELECT ?, keyword_id FROM photo_keywords WHERE photo_id = ?",
                                 [.integer(copyID), .integer(id)])
            return try photo(id: copyID)
        }
    }

    // MARK: Keywords

    /// Adds keywords to photographs, creating keywords that do not exist yet.
    public func addKeywords(_ names: [String], toPhotoIDs ids: [Int64]) throws {
        let cleaned = Self.cleanKeywords(names)
        guard !cleaned.isEmpty, !ids.isEmpty else { return }
        try database.transaction {
            for name in cleaned {
                try database.execute("INSERT OR IGNORE INTO keywords (name) VALUES (?)", [.text(name)])
                guard let keywordID = try database.query("SELECT id FROM keywords WHERE name = ? COLLATE NOCASE",
                                                         [.text(name)]).first?["id"].int64 else { continue }
                for id in ids {
                    try database.execute("INSERT OR IGNORE INTO photo_keywords (photo_id, keyword_id) VALUES (?,?)",
                                         [.integer(id), .integer(keywordID)])
                }
            }
        }
    }

    public func removeKeyword(_ name: String, fromPhotoIDs ids: [Int64]) throws {
        try database.transaction {
            for id in ids {
                try database.execute("""
                    DELETE FROM photo_keywords WHERE photo_id = ?
                    AND keyword_id IN (SELECT id FROM keywords WHERE name = ? COLLATE NOCASE)
                    """, [.integer(id), .text(name)])
            }
            try database.execute("DELETE FROM keywords WHERE id NOT IN (SELECT keyword_id FROM photo_keywords)")
        }
    }

    public func keywords(forPhotoID id: Int64) throws -> [String] {
        try database.query("""
            SELECT k.name FROM keywords k JOIN photo_keywords pk ON pk.keyword_id = k.id
            WHERE pk.photo_id = ? ORDER BY k.name COLLATE NOCASE
            """, [.integer(id)]).compactMap { $0["name"].string }
    }

    /// Every keyword with the number of photographs that have it.
    public func keywordCounts() throws -> [(name: String, count: Int)] {
        try database.query("""
            SELECT k.name, COUNT(pk.photo_id) AS n FROM keywords k
            LEFT JOIN photo_keywords pk ON pk.keyword_id = k.id
            GROUP BY k.id ORDER BY k.name COLLATE NOCASE
            """).compactMap { row in row["name"].string.map { ($0, Int(row["n"].int64 ?? 0)) } }
    }

    /// Keywords of every photograph, for smart collections.
    public func keywordsByPhoto() throws -> [Int64: Set<String>] {
        var result: [Int64: Set<String>] = [:]
        for row in try database.query("SELECT pk.photo_id, k.name FROM photo_keywords pk JOIN keywords k ON k.id = pk.keyword_id") {
            if let id = row["photo_id"].int64, let name = row["name"].string { result[id, default: []].insert(name) }
        }
        return result
    }

    /// Splits "a, b; c" style input, trims, drops empties and duplicates (ignoring case).
    public static func cleanKeywords(_ names: [String]) -> [String] {
        var seen = Set<String>(), result: [String] = []
        for part in names.flatMap({ $0.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == "\n" }) }) {
            let name = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty, seen.insert(name.lowercased()).inserted { result.append(String(name.prefix(100))) }
        }
        return result
    }

    // MARK: Collections

    public struct CollectionRecord: Identifiable, Equatable, Sendable {
        public var id: Int64
        public var name: String
        /// Rules for a smart collection (JSON owned by `SmartCollection`), or `nil`.
        public var smartRules: Data?
        public var photoCount: Int
        public var isSmart: Bool { smartRules != nil }
    }

    @discardableResult
    public func createCollection(name: String, smartRules: Data? = nil, at date: Date = Date()) throws -> Int64 {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return try database.transaction {
            try database.execute("INSERT INTO collections (name, smart_rules, created_at) VALUES (?,?,?)",
                                 [.text(trimmed.isEmpty ? "Untitled Collection" : trimmed),
                                  smartRules.map(SQLValue.blob) ?? .null, .real(date.timeIntervalSince1970)])
            return database.lastInsertRowID
        }
    }

    public func updateCollection(id: Int64, name: String, smartRules: Data?) throws {
        try database.execute("UPDATE collections SET name = ?, smart_rules = ? WHERE id = ?",
                             [.text(name), smartRules.map(SQLValue.blob) ?? .null, .integer(id)])
    }

    /// Deletes a collection. Its photographs stay in the catalogue.
    public func deleteCollection(id: Int64) throws {
        try database.execute("DELETE FROM collections WHERE id = ?", [.integer(id)])
    }

    /// Collections with the number of photographs in each (0 for smart collections,
    /// whose contents are worked out from their rules).
    public func collections() throws -> [CollectionRecord] {
        try database.query("""
            SELECT c.id, c.name, c.smart_rules, COUNT(cp.photo_id) AS n FROM collections c
            LEFT JOIN collection_photos cp ON cp.collection_id = c.id
            GROUP BY c.id ORDER BY c.name COLLATE NOCASE
            """).map { row in
            var rules: Data?
            if case .blob(let data) = row["smart_rules"] { rules = data }
            return CollectionRecord(id: row["id"].int64 ?? 0, name: row["name"].string ?? "", smartRules: rules,
                                    photoCount: Int(row["n"].int64 ?? 0))
        }
    }

    public func addToCollection(id: Int64, photoIDs: [Int64], at date: Date = Date()) throws {
        try database.transaction {
            for photo in photoIDs {
                try database.execute("INSERT OR IGNORE INTO collection_photos (collection_id, photo_id, added_at) VALUES (?,?,?)",
                                     [.integer(id), .integer(photo), .real(date.timeIntervalSince1970)])
            }
        }
    }

    public func removeFromCollection(id: Int64, photoIDs: [Int64]) throws {
        try database.transaction {
            for photo in photoIDs {
                try database.execute("DELETE FROM collection_photos WHERE collection_id = ? AND photo_id = ?",
                                     [.integer(id), .integer(photo)])
            }
        }
    }

    // MARK: Snapshots

    public struct SnapshotRecord: Identifiable, Equatable, Sendable {
        public var id: Int64
        public var name: String
        public var settings: Data
        public var createdAt: Date
    }

    @discardableResult
    public func addSnapshot(photoID: Int64, name: String, settings: Data, at date: Date = Date()) throws -> Int64 {
        try database.transaction {
            try database.execute("INSERT INTO snapshots (photo_id, name, settings, created_at) VALUES (?,?,?,?)",
                                 [.integer(photoID), .text(name), .blob(settings), .real(date.timeIntervalSince1970)])
            return database.lastInsertRowID
        }
    }

    public func snapshots(photoID: Int64) throws -> [SnapshotRecord] {
        try database.query("SELECT * FROM snapshots WHERE photo_id = ? ORDER BY created_at, id", [.integer(photoID)])
            .compactMap { row in
                guard case .blob(let data) = row["settings"] else { return nil }
                return SnapshotRecord(id: row["id"].int64 ?? 0, name: row["name"].string ?? "", settings: data,
                                      createdAt: Self.date(row["created_at"]) ?? Date(timeIntervalSince1970: 0))
            }
    }

    public func deleteSnapshot(id: Int64) throws {
        try database.execute("DELETE FROM snapshots WHERE id = ?", [.integer(id)])
    }

    // MARK: Ratings and labels

    public func setRating(_ rating: Int, forPhotoIDs ids: [Int64]) throws {
        let clamped = min(5, max(0, rating))
        try database.transaction {
            for id in ids {
                try database.execute("UPDATE photos SET rating = ? WHERE id = ?",
                                     [.integer(Int64(clamped)), .integer(id)])
            }
        }
    }

    public func setColorLabel(_ label: ColorLabel, forPhotoIDs ids: [Int64]) throws {
        try database.transaction {
            for id in ids {
                try database.execute("UPDATE photos SET color_label = ? WHERE id = ?",
                                     [.integer(Int64(label.rawValue)), .integer(id)])
            }
        }
    }

    // MARK: Queries

    public func photo(id: Int64) throws -> PhotoRecord? {
        try database.query("SELECT * FROM photos WHERE id = ?", [.integer(id)]).first.map(Self.record)
    }

    public func photoCount() throws -> Int {
        Int(try database.query("SELECT COUNT(*) AS n FROM photos").first?["n"].int64 ?? 0)
    }

    public func photos(matching filter: PhotoFilter = PhotoFilter(),
                       sortedBy sort: PhotoSortOrder = .captureDateNewest) throws -> [PhotoRecord] {
        var clauses: [String] = []
        var parameters: [SQLValue] = []

        let search = filter.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !search.isEmpty {
            // Every whitespace-separated term must match at least one searchable column.
            for term in search.split(whereSeparator: { $0.isWhitespace }) {
                let escaped = term
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "%", with: "\\%")
                    .replacingOccurrences(of: "_", with: "\\_")
                let pattern = SQLValue.text("%\(escaped)%")
                clauses.append("""
                    (file_name LIKE ? ESCAPE '\\' OR folder_path LIKE ? ESCAPE '\\'
                     OR IFNULL(camera_model,'') LIKE ? ESCAPE '\\' OR IFNULL(camera_make,'') LIKE ? ESCAPE '\\'
                     OR IFNULL(lens_model,'') LIKE ? ESCAPE '\\' OR IFNULL(title,'') LIKE ? ESCAPE '\\'
                     OR IFNULL(caption,'') LIKE ? ESCAPE '\\'
                     OR EXISTS (SELECT 1 FROM photo_keywords pk JOIN keywords k ON k.id = pk.keyword_id
                                WHERE pk.photo_id = photos.id AND k.name LIKE ? ESCAPE '\\'))
                    """)
                parameters.append(contentsOf: Array(repeating: pattern, count: 8))
            }
        }
        if filter.minimumRating > 0 {
            clauses.append("rating >= ?")
            parameters.append(.integer(Int64(filter.minimumRating)))
        }
        if let label = filter.colorLabel {
            clauses.append("color_label = ?")
            parameters.append(.integer(Int64(label.rawValue)))
        }
        switch filter.fileKind {
        case .all: break
        case .raw: clauses.append("is_raw = 1")
        case .nonRaw: clauses.append("is_raw = 0")
        }
        if let camera = filter.cameraModel {
            clauses.append("camera_model = ?")
            parameters.append(.text(camera))
        }
        if let folder = filter.folderPath {
            clauses.append("folder_path = ?")
            parameters.append(.text(folder))
        }
        switch filter.flag {
        case .any: break
        case .picked: clauses.append("flag = 1")
        case .unflagged: clauses.append("flag = 0")
        case .rejected: clauses.append("flag = -1")
        case .notRejected: clauses.append("flag <> -1")
        }
        if let keyword = filter.keyword {
            clauses.append("""
                id IN (SELECT pk.photo_id FROM photo_keywords pk JOIN keywords k ON k.id = pk.keyword_id
                       WHERE k.name = ? COLLATE NOCASE)
                """)
            parameters.append(.text(keyword))
        }
        if let collection = filter.collectionID {
            clauses.append("id IN (SELECT photo_id FROM collection_photos WHERE collection_id = ?)")
            parameters.append(.integer(collection))
        }
        if let ids = filter.photoIDs {
            // Whole numbers only, so they can be written into the statement
            // (a large set would exceed SQLite's parameter limit).
            clauses.append(ids.isEmpty ? "0" : "id IN (\(ids.sorted().map(String.init).joined(separator: ",")))")
        }

        let effectiveDate = "COALESCE(capture_date, file_modified_at, imported_at)"
        let order: String
        switch sort {
        case .captureDateNewest: order = "\(effectiveDate) DESC, file_name COLLATE NOCASE ASC"
        case .captureDateOldest: order = "\(effectiveDate) ASC, file_name COLLATE NOCASE ASC"
        case .fileName: order = "file_name COLLATE NOCASE ASC, id ASC"
        case .ratingHighest: order = "rating DESC, \(effectiveDate) DESC"
        case .importedNewest: order = "imported_at DESC, file_name COLLATE NOCASE ASC"
        }

        let whereClause = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        return try database.query("SELECT * FROM photos \(whereClause) ORDER BY \(order)", parameters)
            .map(Self.record)
    }

    /// Folders that contain catalogued photographs, with counts.
    public func folders() throws -> [FolderSummary] {
        try database.query("""
            SELECT folder_path, COUNT(*) AS n FROM photos
            GROUP BY folder_path ORDER BY folder_path COLLATE NOCASE
            """).compactMap { row in
                guard let path = row["folder_path"].string else { return nil }
                return FolderSummary(path: path, photoCount: Int(row["n"].int64 ?? 0))
            }
    }

    /// Distinct camera models present in the catalogue.
    public func cameraModels() throws -> [String] {
        try database.query("""
            SELECT DISTINCT camera_model FROM photos
            WHERE camera_model IS NOT NULL AND camera_model <> ''
            ORDER BY camera_model COLLATE NOCASE
            """).compactMap { $0["camera_model"].string }
    }

    // MARK: Edits

    /// The stored edit of a photograph: opaque JSON documents.
    public struct StoredEdit: Equatable, Sendable {
        public var settings: Data
        public var history: Data?
        public var updatedAt: Date
    }

    /// Saves (replacing) the edit for a photograph.
    public func saveEdit(photoID: Int64, settings: Data, history: Data?, updatedAt: Date = Date()) throws {
        try database.execute("""
            INSERT INTO edits (photo_id, settings, history, updated_at) VALUES (?,?,?,?)
            ON CONFLICT(photo_id) DO UPDATE SET
                settings = excluded.settings, history = excluded.history, updated_at = excluded.updated_at
            """, [.integer(photoID), .blob(settings), history.map(SQLValue.blob) ?? .null,
                  .real(updatedAt.timeIntervalSince1970)])
    }

    public func edit(photoID: Int64) throws -> StoredEdit? {
        guard let row = try database.query("SELECT * FROM edits WHERE photo_id = ?", [.integer(photoID)]).first,
              case .blob(let settings) = row["settings"] else { return nil }
        var history: Data?
        if case .blob(let data) = row["history"] { history = data }
        return StoredEdit(settings: settings, history: history,
                          updatedAt: Self.date(row["updated_at"]) ?? Date(timeIntervalSince1970: 0))
    }

    /// Discards the edit, returning the photograph to its unedited state.
    public func removeEdit(photoID: Int64) throws {
        try database.execute("DELETE FROM edits WHERE photo_id = ?", [.integer(photoID)])
    }

    /// When each edited photograph's edit last changed.
    public func editUpdatedDates() throws -> [Int64: Date] {
        var result: [Int64: Date] = [:]
        for row in try database.query("SELECT photo_id, updated_at FROM edits") {
            if let id = row["photo_id"].int64, let date = Self.date(row["updated_at"]) { result[id] = date }
        }
        return result
    }

    // MARK: Changed files

    /// Records new size and modification date for a photograph whose file
    /// changed on disk (for example after editing it in another app).
    public func updateFileInfo(photoID: Int64, fileSize: Int64, modifiedAt: Date?,
                               pixelWidth: Int?, pixelHeight: Int?) throws {
        try database.execute(
            "UPDATE photos SET file_size = ?, file_modified_at = ?, pixel_width = COALESCE(?, pixel_width), pixel_height = COALESCE(?, pixel_height) WHERE id = ?",
            [.integer(fileSize), modifiedAt.map { .real($0.timeIntervalSince1970) } ?? .null,
             pixelWidth.map { .integer(Int64($0)) } ?? .null, pixelHeight.map { .integer(Int64($0)) } ?? .null,
             .integer(photoID)])
    }

    // MARK: Delivery collections

    public struct DeliveryMember: Equatable, Sendable {
        public var photoID: Int64
        public var addedAt: Date
        public var deliveredAt: Date?
        public var exportedPath: String?
    }

    /// Adds photographs to a delivery collection. Photographs already in it are left as they are.
    public func addToDelivery(collectionID: String, photoIDs: [Int64], at date: Date = Date()) throws {
        try database.transaction {
            for id in photoIDs {
                try database.execute(
                    "INSERT OR IGNORE INTO delivery_members (collection_id, photo_id, added_at) VALUES (?,?,?)",
                    [.text(collectionID), .integer(id), .real(date.timeIntervalSince1970)])
            }
        }
    }

    /// Removes photographs from a delivery collection (not from the catalogue).
    public func removeFromDelivery(collectionID: String, photoIDs: [Int64]) throws {
        try database.transaction {
            for id in photoIDs {
                try database.execute("DELETE FROM delivery_members WHERE collection_id = ? AND photo_id = ?",
                                     [.text(collectionID), .integer(id)])
            }
        }
    }

    /// Forgets a whole delivery collection.
    public func removeDeliveryCollection(_ collectionID: String) throws {
        try database.execute("DELETE FROM delivery_members WHERE collection_id = ?", [.text(collectionID)])
    }

    public func deliveryMembers(collectionID: String) throws -> [DeliveryMember] {
        try database.query("SELECT * FROM delivery_members WHERE collection_id = ? ORDER BY added_at, photo_id",
                           [.text(collectionID)]).map { row in
            DeliveryMember(photoID: row["photo_id"].int64 ?? 0,
                           addedAt: Self.date(row["added_at"]) ?? Date(timeIntervalSince1970: 0),
                           deliveredAt: Self.date(row["delivered_at"]), exportedPath: row["exported_path"].string)
        }
    }

    public func markDelivered(collectionID: String, photoID: Int64, exportedPath: String, at date: Date = Date()) throws {
        try database.execute(
            "UPDATE delivery_members SET delivered_at = ?, exported_path = ? WHERE collection_id = ? AND photo_id = ?",
            [.real(date.timeIntervalSince1970), .text(exportedPath), .text(collectionID), .integer(photoID)])
    }

    public func editedPhotoIDs() throws -> Set<Int64> {
        Set(try database.query("SELECT photo_id FROM edits").compactMap { $0["photo_id"].int64 })
    }

    // MARK: Culling

    public func saveCullingAnalysis(photoID: Int64, analysis: Data, analysedAt: Date = Date()) throws {
        try database.execute("""
            INSERT INTO culling (photo_id, analysis, analysed_at) VALUES (?,?,?)
            ON CONFLICT(photo_id) DO UPDATE SET analysis = excluded.analysis, analysed_at = excluded.analysed_at
            """, [.integer(photoID), .blob(analysis), .real(analysedAt.timeIntervalSince1970)])
    }

    /// All stored analyses, keyed by photograph ID.
    public func cullingAnalyses() throws -> [Int64: Data] {
        var result: [Int64: Data] = [:]
        for row in try database.query("SELECT photo_id, analysis FROM culling WHERE analysis IS NOT NULL") {
            if let id = row["photo_id"].int64, case .blob(let data) = row["analysis"] { result[id] = data }
        }
        return result
    }

    /// Records (or with `nil` clears) the photographer's own category for photographs.
    public func setCullingUserCategory(_ category: String?, forPhotoIDs ids: [Int64]) throws {
        try database.transaction {
            for id in ids {
                try database.execute("""
                    INSERT INTO culling (photo_id, user_category) VALUES (?,?)
                    ON CONFLICT(photo_id) DO UPDATE SET user_category = excluded.user_category
                    """, [.integer(id), category.map(SQLValue.text) ?? .null])
            }
        }
    }

    public func cullingUserCategories() throws -> [Int64: String] {
        var result: [Int64: String] = [:]
        for row in try database.query("SELECT photo_id, user_category FROM culling WHERE user_category IS NOT NULL") {
            if let id = row["photo_id"].int64, let category = row["user_category"].string { result[id] = category }
        }
        return result
    }

    // MARK: Assistant requests

    public struct AssistantRequest: Identifiable, Equatable, Sendable {
        public var id: Int64
        public var createdAt: Date
        public var tool: String
        /// The tool input as JSON text.
        public var input: String
        public var description: String
        /// "pending", "approved", "denied" or "failed".
        public var status: String
        public var result: String?
    }

    /// Queues an action for the user to approve inside Rosina.
    @discardableResult
    public func enqueueAssistantRequest(tool: String, input: String, description: String,
                                        createdAt: Date = Date()) throws -> Int64 {
        try database.transaction {
            try database.execute(
                "INSERT INTO assistant_requests (created_at, tool, input, description) VALUES (?,?,?,?)",
                [.real(createdAt.timeIntervalSince1970), .text(tool), .text(input), .text(description)])
            return database.lastInsertRowID
        }
    }

    public func assistantRequests(status: String? = "pending") throws -> [AssistantRequest] {
        let rows = try status.map {
            try database.query("SELECT * FROM assistant_requests WHERE status = ? ORDER BY id", [.text($0)])
        } ?? database.query("SELECT * FROM assistant_requests ORDER BY id")
        return rows.map { row in
            AssistantRequest(id: row["id"].int64 ?? 0,
                             createdAt: Self.date(row["created_at"]) ?? Date(timeIntervalSince1970: 0),
                             tool: row["tool"].string ?? "", input: row["input"].string ?? "{}",
                             description: row["description"].string ?? "", status: row["status"].string ?? "",
                             result: row["result"].string)
        }
    }

    /// Records the outcome of a request. Only a pending request can be resolved.
    @discardableResult
    public func resolveAssistantRequest(id: Int64, status: String, result: String?) throws -> Bool {
        try database.execute(
            "UPDATE assistant_requests SET status = ?, result = ? WHERE id = ? AND status = 'pending'",
            [.text(status), result.map(SQLValue.text) ?? .null, .integer(id)]) == 1
    }

    // MARK: Row mapping

    private static func value(_ v: String?) -> SQLValue { v.map(SQLValue.text) ?? .null }
    private static func value(_ v: Int?) -> SQLValue { v.map { .integer(Int64($0)) } ?? .null }
    private static func value(_ v: Double?) -> SQLValue { v.map(SQLValue.real) ?? .null }
    private static func value(_ v: Date?) -> SQLValue { v.map { .real($0.timeIntervalSince1970) } ?? .null }

    private static func date(_ v: SQLValue) -> Date? { v.double.map(Date.init(timeIntervalSince1970:)) }

    private static func record(_ row: Row) -> PhotoRecord {
        PhotoRecord(
            id: row["id"].int64 ?? 0,
            originalPath: row["original_path"].string ?? "",
            fileName: row["file_name"].string ?? "",
            folderPath: row["folder_path"].string ?? "",
            fileType: row["file_type"].string ?? "",
            isRaw: (row["is_raw"].int64 ?? 0) != 0,
            fileSize: row["file_size"].int64 ?? 0,
            fileModifiedAt: date(row["file_modified_at"]),
            pixelWidth: row["pixel_width"].int64.map(Int.init),
            pixelHeight: row["pixel_height"].int64.map(Int.init),
            captureDate: date(row["capture_date"]),
            cameraMake: row["camera_make"].string,
            cameraModel: row["camera_model"].string,
            lensModel: row["lens_model"].string,
            iso: row["iso"].int64.map(Int.init),
            aperture: row["aperture"].double,
            shutterSpeed: row["shutter_speed"].double,
            focalLength: row["focal_length"].double,
            rating: Int(row["rating"].int64 ?? 0),
            colorLabel: ColorLabel(rawValue: Int(row["color_label"].int64 ?? 0)) ?? .none,
            importedAt: date(row["imported_at"]) ?? Date(timeIntervalSince1970: 0),
            flag: PhotoFlag(rawValue: Int(row["flag"].int64 ?? 0)) ?? .none,
            title: row["title"].string,
            caption: row["caption"].string,
            masterID: row["master_id"].int64,
            copyName: row["copy_name"].string,
            latitude: row["latitude"].double,
            longitude: row["longitude"].double
        )
    }
}
