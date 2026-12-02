import Foundation

/// A per-column display rewrite: one global regular-expression find-and-replace
/// applied to cell text before it reaches the grid. Raw `ParsedCSV.rows` is
/// never mutated; the transform only changes the text used by display, search,
/// filters, sorting, copying, export, and the inspector.
struct ColumnTransform: Codable, Sendable, Equatable {
    var pattern: String = ""
    var replacement: String = ""
    var isEnabled: Bool = true

    /// The transform only has an effect when enabled and given a pattern.
    /// A disabled or empty transform is identity.
    var isActive: Bool { isEnabled && !pattern.isEmpty }

    /// Compiles this transform for a source column. Returns `nil` (identity)
    /// when the transform is inactive or the pattern is invalid. Invalid
    /// patterns are surfaced as inline UI errors and must never throw or crash
    /// the view pipeline.
    func compiled(column: Int) -> CompiledTransform? {
        guard isActive else { return nil }
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        return CompiledTransform(column: column, regex: regex, template: replacement)
    }

    /// The compiler's message for a non-empty invalid pattern, or `nil` when
    /// the pattern is empty or valid. Kept enabled-independent so editing a
    /// disabled transform still reports the problem.
    var validationError: String? {
        guard !pattern.isEmpty else { return nil }
        do {
            _ = try NSRegularExpression(pattern: pattern)
            return nil
        } catch {
            return (error as NSError).localizedDescription
        }
    }
}

/// A compiled, thread-safe column transform. `NSRegularExpression` is
/// immutable and safe to share across threads.
struct CompiledTransform: Sendable {
    var column: Int
    var regex: NSRegularExpression
    var template: String

    /// Replaces every match with the ICU template (`$0` whole match, `$1`
    /// capture group). Empty input is returned unchanged so a transform never
    /// invents text for an empty cell.
    func apply(_ value: String) -> String {
        guard !value.isEmpty else { return value }
        return regex.stringByReplacingMatches(
            in: value,
            options: [],
            range: NSRange(value.startIndex..<value.endIndex, in: value),
            withTemplate: template
        )
    }

    /// Builds the per-source-row cache for this column. Only transformed
    /// columns are cached, so the rest of the table stays raw.
    func apply(to rows: [[String]], checkCancellation: Bool = true) -> [String] {
        var values: [String] = []
        values.reserveCapacity(rows.count)
        for (rowIndex, row) in rows.enumerated() {
            if checkCancellation, rowIndex & 0x0FFF == 0, Task.isCancelled {
                return []
            }
            let raw = row.indices.contains(column) ? row[column] : ""
            values.append(apply(raw))
        }
        return values
    }
}
