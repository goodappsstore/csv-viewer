import Foundation

/// A delimiter supported by the reader.
enum CSVDelimiter: Character, CaseIterable, Identifiable, Sendable {
    case comma = ","
    case tab = "\t"
    case semicolon = ";"
    case pipe = "|"

    var id: String { String(rawValue) }

    var displayName: String {
        switch self {
        case .comma: return "Comma"
        case .tab: return "Tab"
        case .semicolon: return "Semicolon"
        case .pipe: return "Pipe"
        }
    }

    var shortName: String {
        switch self {
        case .comma: return ","
        case .tab: return "⇥"
        case .semicolon: return ";"
        case .pipe: return "|"
        }
    }
}

/// How the delimiter should be chosen.
enum DelimiterMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case automatic
    case comma
    case tab
    case semicolon
    case pipe

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .automatic: return "Automatic"
        case .comma: return "Comma"
        case .tab: return "Tab"
        case .semicolon: return "Semicolon"
        case .pipe: return "Pipe"
        }
    }

    var delimiter: CSVDelimiter? {
        switch self {
        case .automatic: return nil
        case .comma: return .comma
        case .tab: return .tab
        case .semicolon: return .semicolon
        case .pipe: return .pipe
        }
    }
}

struct CSVParseOptions: Sendable {
    var delimiterMode: DelimiterMode = .automatic
    var hasHeaderRow: Bool = true
    var preferredDelimiter: CSVDelimiter? = nil
}

/// The result of parsing a CSV document.
struct ParsedCSV: Sendable {
    var headers: [String]
    var rows: [[String]]
    var detectedTypes: [ColumnType]
    var delimiter: CSVDelimiter
    var encoding: String
    var usesHeaderRow: Bool
    var raggedRowCount: Int
    var warnings: [String]
    var parseDuration: TimeInterval

    var columnCount: Int { headers.count }

    func detectedType(forColumn column: Int) -> ColumnType {
        detectedTypes.indices.contains(column) ? detectedTypes[column] : .text
    }
}

enum CSVParseError: LocalizedError {
    case undecodableText
    case fileReadFailed(String)

    var errorDescription: String? {
        switch self {
        case .undecodableText:
            return "The file isn't readable text."
        case .fileReadFailed(let message):
            return message
        }
    }

    var recoverySuggestion: String? {
        switch self {
        case .undecodableText:
            return "CSV Viewer supports UTF-8, UTF-16, Windows-1252, Mac Roman, and ISO Latin-1 text files. The file may be binary or use another encoding."
        case .fileReadFailed:
            return "Check that the file still exists and that you have permission to read it."
        }
    }
}

/// Number and byte formatting shared across the UI.
enum Formatting {
    static let rowNumber: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.maximumFractionDigits = 0
        return formatter
    }()

    static func count(_ value: Int) -> String {
        rowNumber.string(from: NSNumber(value: value)) ?? String(value)
    }

    static func bytes(_ value: Int) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useKB, .useMB, .useGB]
        formatter.countStyle = .file
        formatter.allowsNonnumericFormatting = false
        return formatter.string(fromByteCount: Int64(value))
    }
}
