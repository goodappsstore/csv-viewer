import Foundation

/// The kind of data a column holds. Detected after parsing and overridable per tab.
enum ColumnType: String, CaseIterable, Identifiable, Codable, Sendable {
    case text
    case number
    case date
    case boolean

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .text: return "Text"
        case .number: return "Number"
        case .date: return "Date"
        case .boolean: return "Boolean"
        }
    }

    var symbol: String {
        switch self {
        case .text: return "textformat"
        case .number: return "number"
        case .date: return "calendar"
        case .boolean: return "checkmark.square"
        }
    }

    var shortLabel: String {
        switch self {
        case .text: return "ABC"
        case .number: return "123"
        case .date: return "DATE"
        case .boolean: return "BOOL"
        }
    }
}

/// A per-column filter condition. `any` means the column is not filtered.
enum FilterOperator: String, CaseIterable, Identifiable, Codable, Sendable {
    case any
    case isOneOf
    case contains
    case notContains
    case equals
    case notEquals
    case beginsWith
    case endsWith
    case isEmpty
    case isNotEmpty
    case greaterThan
    case greaterOrEqual
    case lessThan
    case lessOrEqual
    case between
    case before
    case after
    case on

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .any: return "Any"
        case .isOneOf: return "is one of"
        case .contains: return "contains"
        case .notContains: return "does not contain"
        case .equals: return "is"
        case .notEquals: return "is not"
        case .beginsWith: return "begins with"
        case .endsWith: return "ends with"
        case .isEmpty: return "is empty"
        case .isNotEmpty: return "is not empty"
        case .greaterThan: return ">"
        case .greaterOrEqual: return "≥"
        case .lessThan: return "<"
        case .lessOrEqual: return "≤"
        case .between: return "between"
        case .before: return "before"
        case .after: return "after"
        case .on: return "on"
        }
    }

    /// Whether the operator needs one value.
    var needsValue: Bool {
        switch self {
        case .any, .isEmpty, .isNotEmpty, .isOneOf: return false
        default: return true
        }
    }

    /// Whether the operator needs a second value (range operators).
    var needsSecondValue: Bool {
        self == .between
    }

    /// The operators offered for a column type, in menu order.
    static func operators(for type: ColumnType) -> [FilterOperator] {
        switch type {
        case .text:
            return [.any, .isOneOf, .contains, .notContains, .equals, .notEquals, .beginsWith, .endsWith, .isEmpty, .isNotEmpty]
        case .number:
            return [.any, .isOneOf, .equals, .notEquals, .greaterThan, .greaterOrEqual, .lessThan, .lessOrEqual, .between, .isEmpty, .isNotEmpty]
        case .date:
            return [.any, .isOneOf, .on, .before, .after, .between, .isEmpty, .isNotEmpty]
        case .boolean:
            return [.any, .isOneOf, .equals, .notEquals, .isEmpty, .isNotEmpty]
        }
    }

    /// Keep the current condition when a column's type is overridden, falling back
    /// to a sensible equivalent when the operator doesn't apply to the new type.
    func migrated(to type: ColumnType) -> FilterOperator {
        if type == .boolean {
            switch self {
            case .any, .isEmpty, .isNotEmpty, .isOneOf: return self
            default: return .equals
            }
        }
        if FilterOperator.operators(for: type).contains(self) { return self }
        switch type {
        case .text: return .contains
        case .number: return .equals
        case .date: return .on
        case .boolean: return .equals
        }
    }

    /// Placeholder shown in the filter value field.
    func placeholder(for type: ColumnType) -> String {
        switch type {
        case .number:
            return needsSecondValue ? "Min" : "Number"
        case .date:
            return needsSecondValue ? "From" : "2024-01-31"
        case .boolean:
            return "true / false"
        case .text:
            return "Text"
        }
    }
}

/// A user-configured filter for one column.
struct ColumnFilter: Identifiable, Hashable, Codable, Sendable {
    var column: Int
    var type: ColumnType
    var op: FilterOperator = .any
    var value: String = ""
    var value2: String = ""
    /// Checked values for `.isOneOf`. Optional so previously persisted filters
    /// decode unchanged.
    var values: Set<String>?

    var id: Int { column }

    var isActive: Bool { op != .any }

    /// Compiles the filter into values that can be tested against every row.
    func compiled() -> CompiledFilter? {
        guard isActive else { return nil }
        let first = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let second = value2.trimmingCharacters(in: .whitespacesAndNewlines)

        var filter = CompiledFilter(column: column, type: type, op: op, needle: first.lowercased())
        filter.values = values ?? []

        switch type {
        case .number:
            filter.number = ColumnValue.number(from: first)
            filter.number2 = ColumnValue.number(from: second)
        case .date:
            filter.date = ColumnValue.date(from: first)
            filter.date2 = ColumnValue.date(from: second)
        case .boolean:
            filter.boolean = ColumnValue.boolean(from: first)
        case .text:
            break
        }

        return filter
    }
}

/// A `ColumnFilter` with its comparison values parsed once, ready for row tests.
struct CompiledFilter: Sendable {
    var column: Int
    var type: ColumnType
    var op: FilterOperator
    var needle: String
    var number: Double?
    var number2: Double?
    var date: Date?
    var date2: Date?
    var boolean: Bool?
    var values: Set<String> = []

    func matches(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)

        switch op {
        case .any:
            return true
        case .isOneOf:
            // No checked values means no constraint yet, not "match nothing".
            return values.isEmpty || values.contains(trimmed)
        case .isEmpty:
            return trimmed.isEmpty
        case .isNotEmpty:
            return !trimmed.isEmpty
        default:
            break
        }

        guard !trimmed.isEmpty else { return false }

        switch type {
        case .text:
            // A cleared value field means "no constraint yet", not "match nothing".
            guard !needle.isEmpty else { return true }
            return matchesText(trimmed)
        case .number:
            guard let candidate = ColumnValue.number(from: trimmed) else { return false }
            return compare(candidate, number, number2, op: op)
        case .date:
            guard let candidate = ColumnValue.date(from: trimmed) else { return false }
            return compare(candidate, date, date2, op: op)
        case .boolean:
            guard let candidate = ColumnValue.boolean(from: trimmed) else { return false }
            guard let expected = boolean else { return true }
            switch op {
            case .notEquals: return candidate != expected
            default: return candidate == expected
            }
        }
    }

    private func matchesText(_ value: String) -> Bool {
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        switch op {
        case .contains:
            return value.range(of: needle, options: options) != nil
        case .notContains:
            return value.range(of: needle, options: options) == nil
        case .equals:
            return value.compare(needle, options: options) == .orderedSame
        case .notEquals:
            return value.compare(needle, options: options) != .orderedSame
        case .beginsWith:
            return value.range(of: needle, options: options.union(.anchored)) != nil
        case .endsWith:
            return value.range(of: needle, options: options.union(.anchored).union(.backwards)) != nil
        default:
            return true
        }
    }

    private func compare(_ candidate: Double, _ lower: Double?, _ upper: Double?, op: FilterOperator) -> Bool {
        switch op {
        case .equals: return lower.map { candidate == $0 } ?? true
        case .notEquals: return lower.map { candidate != $0 } ?? true
        case .greaterThan: return lower.map { candidate > $0 } ?? true
        case .greaterOrEqual: return lower.map { candidate >= $0 } ?? true
        case .lessThan: return lower.map { candidate < $0 } ?? true
        case .lessOrEqual: return lower.map { candidate <= $0 } ?? true
        case .between:
            guard let lower, let upper else { return true }
            let low = min(lower, upper)
            let high = max(lower, upper)
            return candidate >= low && candidate <= high
        default: return true
        }
    }

    private func compare(_ candidate: Date, _ lower: Date?, _ upper: Date?, op: FilterOperator) -> Bool {
        switch op {
        case .on: return lower.map { candidate == $0 } ?? true
        case .before: return lower.map { candidate < $0 } ?? true
        case .after: return lower.map { candidate > $0 } ?? true
        case .between:
            guard let lower, let upper else { return true }
            let low = min(lower, upper)
            let high = max(lower, upper)
            return candidate >= low && candidate <= high
        default: return true
        }
    }
}

/// Value parsing shared by filtering, sorting, and type detection.
enum ColumnValue {
    private static let currencySymbols: Set<Character> = ["$", "€", "£", "¥", "₹", "%"]

    /// Parses a numeric cell, tolerating thousands separators, currency symbols,
    /// non-breaking spaces, and parenthesised negatives.
    static func number(from raw: String) -> Double? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let value = Double(trimmed) { return value }

        var negative = false
        var body = Substring(trimmed)
        if body.hasPrefix("("), body.hasSuffix(")") {
            negative = true
            body = body.dropFirst().dropLast()
        }
        var cleaned = ""
        cleaned.reserveCapacity(body.count)
        for character in body {
            if character == "," || character == "_" || character == "\u{00A0}"
                || character == "\u{202F}" || character == " " || currencySymbols.contains(character) {
                continue
            }
            cleaned.append(character)
        }
        guard let value = Double(cleaned) else { return nil }
        return negative ? -value : value
    }

    static func boolean(from raw: String) -> Bool? {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "true", "yes", "y", "t": return true
        case "false", "no", "n", "f": return false
        default: return nil
        }
    }

    static func date(from raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 4 else { return nil }
        // Cheap rejection of values that can't be dates before trying formatters.
        var hasDigit = false
        var hasSeparator = false
        for character in trimmed {
            if character.isNumber { hasDigit = true }
            if character == "-" || character == "/" || character == "," || character == "." || character == ":" {
                hasSeparator = true
            }
        }
        guard hasDigit, hasSeparator else { return nil }

        dateLock.lock()
        defer { dateLock.unlock() }
        if let value = isoFormatter.date(from: trimmed) { return value }
        for formatter in dateFormatters {
            if let value = formatter.date(from: trimmed) { return value }
        }
        return nil
    }

    // MARK: - Cached formatters

    private static let dateLock = NSLock()
    private static let isoFormatter = ISO8601DateFormatter()

    private static let dateFormatters: [DateFormatter] = {
        let formats = [
            "yyyy-MM-dd'T'HH:mm:ss",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd",
            "yyyy/MM/dd",
            "MM/dd/yyyy",
            "dd/MM/yyyy",
            "MMM d, yyyy",
            "d MMM yyyy",
            "MMM yyyy",
            "yyyy-MM"
        ]
        return formats.map { format in
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            return formatter
        }
    }()
}
