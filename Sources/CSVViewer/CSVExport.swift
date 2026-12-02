import Foundation

struct CSVExportData: Sendable {
    var headers: [String]
    var rows: [[String]]
    var includesHeaderRow: Bool
}

enum CSVExporter {
    static func text(from data: CSVExportData) -> String {
        var lines: [String] = []
        lines.reserveCapacity(data.rows.count + (data.includesHeaderRow ? 1 : 0))

        if data.includesHeaderRow, !data.headers.isEmpty {
            lines.append(line(for: data.headers, delimiter: ","))
        }
        for row in data.rows {
            lines.append(line(for: row, delimiter: ","))
        }

        guard !lines.isEmpty else { return "" }
        return lines.joined(separator: "\n") + "\n"
    }

    /// A paste-friendly single column: one value per line, optionally headed.
    static func columnText(header: String?, values: [String]) -> String {
        var lines: [String] = []
        if let header {
            lines.append(header)
        }
        lines.append(contentsOf: values)
        return lines.joined(separator: "\n")
    }

    /// Tab-separated grid text for pasting a rectangular cell selection into a
    /// spreadsheet. Fields containing tabs or newlines are quoted.
    static func tabSeparatedText(rows: [[String]]) -> String {
        rows.map { line(for: $0, delimiter: "\t") }.joined(separator: "\n")
    }

    static func line(for fields: [String], delimiter: Character) -> String {
        fields.map { escaped($0, delimiter: delimiter) }.joined(separator: String(delimiter))
    }

    static func escaped(_ value: String, delimiter: Character) -> String {
        let needsQuoting = value.contains(delimiter)
            || value.contains("\"")
            || value.contains("\n")
            || value.contains("\r")
        guard needsQuoting else { return value }
        return "\"\(value.replacingOccurrences(of: "\"", with: "\"\""))\""
    }
}
