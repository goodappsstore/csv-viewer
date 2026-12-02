import Foundation

/// A stable identity for a file's persisted view state. Size and modification
/// date are included so a changed file starts with fresh view settings.
struct SessionFileIdentity: Hashable {
    var path: String
    var size: Int64
    var modified: TimeInterval

    var key: String { "\(path)|\(size)|\(modified)" }

    static func make(for url: URL) -> SessionFileIdentity? {
        let standardized = url.standardizedFileURL
        guard let values = try? standardized.resourceValues(
            forKeys: [.fileSizeKey, .contentModificationDateKey]
        ),
        let size = values.fileSize,
        let modified = values.contentModificationDate else {
            return nil
        }
        return SessionFileIdentity(
            path: standardized.path,
            size: Int64(size),
            modified: modified.timeIntervalSince1970
        )
    }
}

/// Per-file presentation state restored when a file is opened again.
struct PersistedFileViewState: Codable {
    var path: String
    var lastUsed: Date
    var hasHeaderRow: Bool
    var delimiterMode: DelimiterMode
    var typeOverrides: [Int: ColumnType]
    var filters: [Int: ColumnFilter]
    var transforms: [Int: ColumnTransform]
    var columnLayout: ColumnLayout
    var sortColumn: Int?
    var sortAscending: Bool
    var frozenColumnCount: Int

    init(
        path: String,
        lastUsed: Date,
        hasHeaderRow: Bool,
        delimiterMode: DelimiterMode,
        typeOverrides: [Int: ColumnType],
        filters: [Int: ColumnFilter],
        transforms: [Int: ColumnTransform] = [:],
        columnLayout: ColumnLayout,
        sortColumn: Int?,
        sortAscending: Bool,
        frozenColumnCount: Int
    ) {
        self.path = path
        self.lastUsed = lastUsed
        self.hasHeaderRow = hasHeaderRow
        self.delimiterMode = delimiterMode
        self.typeOverrides = typeOverrides
        self.filters = filters
        self.transforms = transforms
        self.columnLayout = columnLayout
        self.sortColumn = sortColumn
        self.sortAscending = sortAscending
        self.frozenColumnCount = frozenColumnCount
    }

    /// Decoding is lenient on `transforms` so view state written before the
    /// feature existed still restores instead of being discarded.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        path = try container.decode(String.self, forKey: .path)
        lastUsed = try container.decode(Date.self, forKey: .lastUsed)
        hasHeaderRow = try container.decode(Bool.self, forKey: .hasHeaderRow)
        delimiterMode = try container.decode(DelimiterMode.self, forKey: .delimiterMode)
        typeOverrides = try container.decode([Int: ColumnType].self, forKey: .typeOverrides)
        filters = try container.decode([Int: ColumnFilter].self, forKey: .filters)
        transforms = try container.decodeIfPresent(
            [Int: ColumnTransform].self,
            forKey: .transforms
        ) ?? [:]
        columnLayout = try container.decode(ColumnLayout.self, forKey: .columnLayout)
        sortColumn = try container.decodeIfPresent(Int.self, forKey: .sortColumn)
        sortAscending = try container.decode(Bool.self, forKey: .sortAscending)
        frozenColumnCount = try container.decode(Int.self, forKey: .frozenColumnCount)
    }
}

enum SessionStore {
    static func viewState(for url: URL) -> PersistedFileViewState? {
        guard let identity = SessionFileIdentity.make(for: url) else { return nil }
        return loadStates()[identity.key]
    }

    static func persist(_ states: [String: PersistedFileViewState]) {
        guard let data = try? JSONEncoder().encode(pruned(states)) else { return }
        UserDefaults.standard.set(data, forKey: PreferenceKey.sessionFileStates)
    }

    static func loadStates() -> [String: PersistedFileViewState] {
        guard let data = UserDefaults.standard.data(forKey: PreferenceKey.sessionFileStates),
              let decoded = try? JSONDecoder().decode([String: PersistedFileViewState].self, from: data) else {
            return [:]
        }
        return decoded
    }

    /// Drops states for files that no longer exist and caps how many are kept.
    private static func pruned(_ states: [String: PersistedFileViewState]) -> [String: PersistedFileViewState] {
        let sorted = states
            .filter { FileManager.default.fileExists(atPath: $0.value.path) }
            .sorted { $0.value.lastUsed > $1.value.lastUsed }
            .prefix(100)
        return Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
    }
}
