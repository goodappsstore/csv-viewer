import Foundation

/// One distinct cell value and how often it appears in the scanned rows.
struct DistinctValue: Equatable, Sendable, Identifiable {
    var value: String
    var count: Int

    var id: String { value }

    /// Flattened, length-capped label for the filter checklist. The raw value
    /// is what the filter compares against.
    var displayText: String {
        guard !value.isEmpty else { return "(Empty)" }
        var text = value
        if text.contains("\r\n") {
            text = text.replacingOccurrences(of: "\r\n", with: " ")
        }
        if text.contains("\n") {
            text = text.replacingOccurrences(of: "\n", with: " ")
        }
        if text.contains("\r") {
            text = text.replacingOccurrences(of: "\r", with: " ")
        }
        if text.contains("\t") {
            text = text.replacingOccurrences(of: "\t", with: " ")
        }
        if text.count > 80 {
            text = String(text.prefix(80)) + "…"
        }
        return text
    }
}

/// The distinct values of one column over a set of rows, ordered by frequency.
/// High-cardinality columns are sampled and capped so the filter panel stays
/// responsive on very large files.
struct ColumnDistinctValues: Equatable, Sendable {
    var column: Int
    var values: [DistinctValue]
    var uniqueCount: Int
    var sampledRowCount: Int
    var totalRowCount: Int

    static let maxDisplayedValues = 200
    static let maxSampledRows = 50_000

    var isSampled: Bool { sampledRowCount < totalRowCount }
    var isTruncated: Bool { uniqueCount > values.count }

    /// Tallies trimmed cell values across `rowIndices`. When there are more
    /// than `maxSampledRows` rows, an evenly spaced sample is scanned instead.
    /// `transformedColumn` optionally supplies rewritten values indexed by
    /// source row, keeping the checklist consistent with the grid.
    static func compute(
        rows: [[String]],
        column: Int,
        rowIndices: [Int],
        transformedColumn: [String]? = nil,
        maxValues: Int = maxDisplayedValues,
        maxSampleRows: Int = maxSampledRows,
        checkCancellation: Bool = true
    ) -> ColumnDistinctValues {
        let total = rowIndices.count
        guard total > 0 else {
            return ColumnDistinctValues(
                column: column,
                values: [],
                uniqueCount: 0,
                sampledRowCount: 0,
                totalRowCount: 0
            )
        }

        let stride = max(1, (total + maxSampleRows - 1) / maxSampleRows)
        var counts: [String: Int] = [:]
        var sampled = 0

        for offset in Swift.stride(from: 0, to: total, by: stride) {
            if checkCancellation, sampled & 0x0FFF == 0, Task.isCancelled {
                return ColumnDistinctValues(
                    column: column,
                    values: [],
                    uniqueCount: 0,
                    sampledRowCount: 0,
                    totalRowCount: total
                )
            }

            let rowIndex = rowIndices[offset]
            guard rows.indices.contains(rowIndex),
                  rows[rowIndex].indices.contains(column) else { continue }

            let raw: String
            if let transformedColumn, transformedColumn.indices.contains(rowIndex) {
                raw = transformedColumn[rowIndex]
            } else {
                raw = rows[rowIndex][column]
            }
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            counts[value, default: 0] += 1
            sampled += 1
        }

        let sorted = counts.sorted { lhs, rhs in
            // Most frequent first, then alphabetical for a stable order.
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key.localizedStandardCompare(rhs.key) == .orderedAscending
        }
        let displayed = sorted.prefix(maxValues).map {
            DistinctValue(value: $0.key, count: $0.value)
        }

        return ColumnDistinctValues(
            column: column,
            values: Array(displayed),
            uniqueCount: counts.count,
            sampledRowCount: sampled,
            totalRowCount: total
        )
    }
}
