import Foundation

/// The Rosina catalogue: a persistent SQLite database of photograph references,
/// metadata, ratings and colour labels.
///
/// The catalogue never opens original photographs for writing. Removing a
/// photograph from the catalogue removes only its catalogue row.
public final class Catalogue: @unchecked Sendable {
    public static let currentSchemaVersion = 5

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

    private func configureAndMigrate() throws {
        try database.executeScript("PRAGMA journal_mode = WAL; PRAGMA foreign_keys = ON;")
        let version = try database.query("PRAGMA user_version").first?["user_version"].int64 ?? 0
        if version < 1 {
            try database.transaction {
                try database.executeScript("""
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
                """)
            }
        }
        if version < 2 {
            try migrateToVersion2()
        }
        if version < 3 {
            // Phase 3: culling. The analysis is a JSON document owned by the
            // Culling module; user_category is the photographer's own decision.
            try database.transaction {
                try database.executeScript("""
                CREATE TABLE culling (
                    photo_id      INTEGER PRIMARY KEY REFERENCES photos(id) ON DELETE CASCADE,
                    analysis      BLOB,
                    user_category TEXT,
                    analysed_at   REAL
                );
                PRAGMA user_version = 3;
                """)
            }
        }
        if version < 4 {
            // Phase 7: actions requested by an external Claude client through
            // the MCP server wait here until the user approves them in Rosina.
            try database.transaction {
                try database.executeScript("""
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
                """)
            }
        }
        if version < 5 {
            // Delivery services (Pixieset): which photographs belong to each
            // delivery collection, and when each was last delivered.
            try database.transaction {
                try database.executeScript("""
                CREATE TABLE delivery_members (
                    collection_id TEXT NOT NULL,
                    photo_id      INTEGER NOT NULL REFERENCES photos(id) ON DELETE CASCADE,
                    added_at      REAL NOT NULL,
                    delivered_at  REAL,
                    exported_path TEXT,
                    PRIMARY KEY (collection_id, photo_id)
                );
                PRAGMA user_version = 5;
                """)
            }
        }
    }

    private func migrateToVersion2() throws {
        // Phase 2: non-destructive edits. One row per edited photograph;
        // settings and history are JSON documents owned by the Develop module.
        try database.transaction {
            try database.executeScript("""
            CREATE TABLE edits (
                photo_id   INTEGER PRIMARY KEY REFERENCES photos(id) ON DELETE CASCADE,
                settings   BLOB NOT NULL,
                history    BLOB,
                updated_at REAL NOT NULL
            );
            PRAGMA user_version = 2;
            """)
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
                 iso, aperture, shutter_speed, focal_length, imported_at)
                VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)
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
                ])
            guard changed == 1 else { return nil }
            return try self.photo(id: database.lastInsertRowID)
        }
    }

    public func contains(originalPath: String) throws -> Bool {
        try !database.query("SELECT 1 FROM photos WHERE original_path = ? LIMIT 1",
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
                     OR IFNULL(lens_model,'') LIKE ? ESCAPE '\\')
                    """)
                parameters.append(contentsOf: Array(repeating: pattern, count: 5))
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
            importedAt: date(row["imported_at"]) ?? Date(timeIntervalSince1970: 0)
        )
    }
}
