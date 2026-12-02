import Foundation

/// A small, dependency-free CSV/TSV reader.
///
/// Fields may be quoted, contain the delimiter, doubled quotes, or line
/// breaks. Blank lines are ignored and short rows are padded so the table
/// always has a rectangular shape.
enum CSVParser {
    struct DecodedText: Sendable {
        var text: String
        var encoding: String
    }

    /// The encoding of file bytes that are scanned without building a full
    /// `String` first. BOM presence is part of the case so the first content
    /// byte can be found without re-sniffing the data.
    enum SourceEncoding: Sendable {
        case utf8
        case utf8BOM
        case utf16LE
        case utf16BE
        case windows1252
        case isoLatin1
        case macRoman

        var label: String {
            switch self {
            case .utf8, .utf8BOM: return "UTF-8"
            case .utf16LE: return "UTF-16 LE"
            case .utf16BE: return "UTF-16 BE"
            case .windows1252: return "Windows-1252"
            case .isoLatin1: return "ISO Latin-1"
            case .macRoman: return "Mac Roman"
            }
        }

        var bomLength: Int {
            switch self {
            case .utf8BOM: return 3
            case .utf16LE, .utf16BE: return 2
            default: return 0
            }
        }

        var isUTF16: Bool {
            self == .utf16LE || self == .utf16BE
        }

        var foundationEncoding: String.Encoding? {
            switch self {
            case .utf8, .utf8BOM: return .utf8
            case .utf16LE: return .utf16LittleEndian
            case .utf16BE: return .utf16BigEndian
            case .windows1252: return .windowsCP1252
            case .isoLatin1: return .isoLatin1
            case .macRoman: return .macOSRoman
            }
        }
    }

    struct DecodedData: Sendable {
        var data: Data
        var sourceEncoding: SourceEncoding
        var encoding: String { sourceEncoding.label }
    }

    /// A chunk of parsed data rows. `headers` and `columnCount` can grow while
    /// a headerless file is still being scanned.
    struct ParseBatch: Sendable {
        var headers: [String]
        var rows: [[String]]
        var columnCount: Int
        var detectedTypes: [ColumnType]
        var delimiter: CSVDelimiter
        var usesHeaderRow: Bool
    }

    /// Metadata available once the whole file has been scanned. Callers that
    /// rendered `ParseBatch` values already hold the rows.
    struct ParseSummary: Sendable {
        var headers: [String]
        var detectedTypes: [ColumnType]
        var columnCount: Int
        var delimiter: CSVDelimiter
        var encoding: String
        var usesHeaderRow: Bool
        var raggedRowCount: Int
        var warnings: [String]
        var parseDuration: TimeInterval
    }

    static func decode(_ data: Data) throws -> DecodedText {
        if data.isEmpty {
            return DecodedText(text: "", encoding: "UTF-8")
        }

        // UTF-8 BOM
        if data.count >= 3, data[data.startIndex] == 0xEF, data[data.startIndex + 1] == 0xBB, data[data.startIndex + 2] == 0xBF {
            let body = data.dropFirst(3)
            guard let text = String(data: Data(body), encoding: .utf8) else {
                throw CSVParseError.undecodableText
            }
            return DecodedText(text: stripLeadingBOM(text), encoding: "UTF-8")
        }

        // UTF-16 BOMs
        if data.count >= 2 {
            let first = data[data.startIndex]
            let second = data[data.startIndex + 1]
            if first == 0xFF && second == 0xFE {
                let body = data.dropFirst(2)
                guard let text = String(data: Data(body), encoding: .utf16LittleEndian) else {
                    throw CSVParseError.undecodableText
                }
                return DecodedText(text: stripLeadingBOM(text), encoding: "UTF-16 LE")
            }
            if first == 0xFE && second == 0xFF {
                let body = data.dropFirst(2)
                guard let text = String(data: Data(body), encoding: .utf16BigEndian) else {
                    throw CSVParseError.undecodableText
                }
                return DecodedText(text: stripLeadingBOM(text), encoding: "UTF-16 BE")
            }
        }

        if let text = String(data: data, encoding: .utf8) {
            let text = stripLeadingBOM(text)
            if containsBinaryControls(text) {
                throw CSVParseError.undecodableText
            }
            return DecodedText(text: text, encoding: "UTF-8")
        }

        if containsBinaryBytes(data) {
            throw CSVParseError.undecodableText
        }

        let fallbacks: [(String.Encoding, String)] = [
            (.windowsCP1252, "Windows-1252"),
            (.isoLatin1, "ISO Latin-1"),
            (.macOSRoman, "Mac Roman")
        ]
        for (encoding, label) in fallbacks {
            if let text = String(data: data, encoding: encoding) {
                return DecodedText(text: stripLeadingBOM(text), encoding: label)
            }
        }

        throw CSVParseError.undecodableText
    }

    /// Detects the source encoding from a prefix of the file. The bytes stay in
    /// their original form; UTF-8 files are scanned directly and other
    /// encodings are converted chunk by chunk while parsing.
    static func detectEncoding(_ data: Data) throws -> DecodedData {
        if data.isEmpty {
            return DecodedData(data: data, sourceEncoding: .utf8)
        }

        // UTF-8 BOM
        if data.count >= 3,
           data[data.startIndex] == 0xEF,
           data[data.startIndex + 1] == 0xBB,
           data[data.startIndex + 2] == 0xBF {
            guard isValidUTF8Prefix(data.dropFirst(3)) else {
                throw CSVParseError.undecodableText
            }
            return DecodedData(data: data, sourceEncoding: .utf8BOM)
        }

        // UTF-16 BOMs
        if data.count >= 2 {
            let first = data[data.startIndex]
            let second = data[data.startIndex + 1]
            if first == 0xFF && second == 0xFE {
                guard canDecodePrefix(data.dropFirst(2), sourceEncoding: .utf16LE) else {
                    throw CSVParseError.undecodableText
                }
                return DecodedData(data: data, sourceEncoding: .utf16LE)
            }
            if first == 0xFE && second == 0xFF {
                guard canDecodePrefix(data.dropFirst(2), sourceEncoding: .utf16BE) else {
                    throw CSVParseError.undecodableText
                }
                return DecodedData(data: data, sourceEncoding: .utf16BE)
            }
        }

        if containsBinaryBytes(data) {
            throw CSVParseError.undecodableText
        }

        if isValidUTF8Prefix(data) {
            return DecodedData(data: data, sourceEncoding: .utf8)
        }

        let fallbacks: [SourceEncoding] = [.windows1252, .isoLatin1, .macRoman]
        for encoding in fallbacks {
            if canDecodePrefix(data, sourceEncoding: encoding) {
                return DecodedData(data: data, sourceEncoding: encoding)
            }
        }

        throw CSVParseError.undecodableText
    }

    private static func isValidUTF8Prefix(_ data: Data) -> Bool {
        var needed = 0
        var codePoint: UInt32 = 0
        var minimum: UInt32 = 0

        for byte in data.prefix(65_536) {
            if needed == 0 {
                switch byte {
                case 0x00...0x7F:
                    continue
                case 0xC2...0xDF:
                    needed = 1
                    codePoint = UInt32(byte & 0x1F)
                    minimum = 0x80
                case 0xE0...0xEF:
                    needed = 2
                    codePoint = UInt32(byte & 0x0F)
                    minimum = 0x800
                case 0xF0...0xF4:
                    needed = 3
                    codePoint = UInt32(byte & 0x07)
                    minimum = 0x10000
                default:
                    return false
                }
            } else {
                guard byte & 0xC0 == 0x80 else { return false }
                codePoint = (codePoint << 6) | UInt32(byte & 0x3F)
                needed -= 1
                if needed == 0 {
                    guard codePoint >= minimum,
                          codePoint <= 0x10FFFF,
                          !(0xD800...0xDFFF).contains(codePoint) else { return false }
                }
            }
        }
        // An incomplete scalar at the end is just a truncated sample.
        return true
    }

    private static func canDecodePrefix(_ data: Data, sourceEncoding: SourceEncoding) -> Bool {
        guard let encoding = sourceEncoding.foundationEncoding else { return false }
        var sample = data.prefix(65_536)
        if sourceEncoding.isUTF16 {
            if sample.count % 2 != 0 { sample = sample.dropLast(1) }
            if sample.count >= 2, trailingHighSurrogate(in: data, endingAt: sample.endIndex, sourceEncoding: sourceEncoding) {
                sample = sample.dropLast(2)
            }
        }
        guard !sample.isEmpty else { return true }
        return String(data: Data(sample), encoding: encoding) != nil
    }

    /// Parses a whole document in one call. Used for reparses and for small
    /// in-memory sources; file loads use `parseIncrementally` so rows can be
    /// shown while the scan is still running.
    static func parse(text: String, options: CSVParseOptions, encoding: String) -> ParsedCSV {
        var rows: [[String]] = []
        let summary = parseIncrementally(text: text, options: options, encoding: encoding) { batch in
            guard !Task.isCancelled else { return false }
            if !batch.rows.isEmpty {
                rows.append(contentsOf: batch.rows)
            }
            return true
        }

        if rows.contains(where: { $0.count < summary.columnCount }) {
            for index in rows.indices where rows[index].count < summary.columnCount {
                rows[index].append(
                    contentsOf: repeatElement("", count: summary.columnCount - rows[index].count)
                )
            }
        }

        return ParsedCSV(
            headers: summary.headers,
            rows: rows,
            detectedTypes: summary.detectedTypes,
            delimiter: summary.delimiter,
            encoding: summary.encoding,
            usesHeaderRow: summary.usesHeaderRow,
            raggedRowCount: summary.raggedRowCount,
            warnings: summary.warnings,
            parseDuration: summary.parseDuration
        )
    }

    /// Whole-file parse from retained source bytes. Used for reparses so a
    /// file tab never has to decode the entire document into one `String`.
    static func parse(
        data: Data,
        options: CSVParseOptions,
        sourceEncoding: SourceEncoding
    ) throws -> ParsedCSV {
        var rows: [[String]] = []
        let summary = try parseIncrementally(
            data: data,
            options: options,
            sourceEncoding: sourceEncoding
        ) { batch in
            guard !Task.isCancelled else { return false }
            if !batch.rows.isEmpty {
                rows.append(contentsOf: batch.rows)
            }
            return true
        }

        if rows.contains(where: { $0.count < summary.columnCount }) {
            for index in rows.indices where rows[index].count < summary.columnCount {
                rows[index].append(
                    contentsOf: repeatElement("", count: summary.columnCount - rows[index].count)
                )
            }
        }

        return ParsedCSV(
            headers: summary.headers,
            rows: rows,
            detectedTypes: summary.detectedTypes,
            delimiter: summary.delimiter,
            encoding: summary.encoding,
            usesHeaderRow: summary.usesHeaderRow,
            raggedRowCount: summary.raggedRowCount,
            warnings: summary.warnings,
            parseDuration: summary.parseDuration
        )
    }

    /// Scans the document once, handing back batches of parsed data rows as
    /// they become available. Returning `false` from `onBatch` stops the scan.
    static func parseIncrementally(
        text: String,
        options: CSVParseOptions,
        encoding: String,
        onBatch: @escaping (ParseBatch) -> Bool
    ) -> ParseSummary {
        let start = DispatchTime.now().uptimeNanoseconds
        let delimiter = options.delimiterMode.delimiter
            ?? detectDelimiter(in: text, preferred: options.preferredDelimiter)

        if let summary = text.utf8.withContiguousStorageIfAvailable({ bytes in
            parseBuffer(
                bytes,
                delimiter: delimiter,
                options: options,
                encoding: encoding,
                start: start,
                onBatch: onBatch
            )
        }) {
            return summary
        }

        let bytes = Array(text.utf8)
        return bytes.withUnsafeBufferPointer { buffer in
            parseBuffer(
                buffer,
                delimiter: delimiter,
                options: options,
                encoding: encoding,
                start: start,
                onBatch: onBatch
            )
        }
    }

    /// Scans source bytes in place. UTF-8 is fed straight to the record parser;
    /// other encodings are converted in fixed-size chunks so rows can still be
    /// published before the whole file has been decoded.
    static func parseIncrementally(
        data: Data,
        options: CSVParseOptions,
        sourceEncoding: SourceEncoding,
        onBatch: @escaping (ParseBatch) -> Bool
    ) throws -> ParseSummary {
        let start = DispatchTime.now().uptimeNanoseconds
        let delimiter = options.delimiterMode.delimiter
            ?? detectDelimiter(
                in: data,
                sourceEncoding: sourceEncoding,
                preferred: options.preferredDelimiter
            )

        let parser = IncrementalParser(
            delimiter: delimiter,
            encoding: sourceEncoding.label,
            options: options,
            start: start,
            onBatch: onBatch
        )
        try feed(data, sourceEncoding: sourceEncoding, to: parser)
        return parser.finish()
    }

    private static func feed(
        _ data: Data,
        sourceEncoding: SourceEncoding,
        to parser: IncrementalParser
    ) throws {
        let skip = sourceEncoding.bomLength
        guard data.count > skip else { return }

        // UTF-8 can be scanned as-is, avoiding a full String allocation and
        // letting the first rows arrive after the first few pages are read.
        if sourceEncoding == .utf8 || sourceEncoding == .utf8BOM {
            data.withUnsafeBytes { raw in
                let slice = UnsafeRawBufferPointer(rebasing: raw[skip...])
                _ = parser.consume(slice.bindMemory(to: UInt8.self))
            }
            return
        }

        guard let foundationEncoding = sourceEncoding.foundationEncoding else {
            throw CSVParseError.undecodableText
        }

        let chunkSize = 1 << 20
        var start = data.startIndex + skip
        while start < data.endIndex {
            if Task.isCancelled { break }

            var end = min(start + chunkSize, data.endIndex)
            if sourceEncoding.isUTF16 {
                if (end - start) % 2 != 0 { end -= 1 }
                if end - start >= 2,
                   trailingHighSurrogate(in: data, endingAt: end, sourceEncoding: sourceEncoding) {
                    end -= 2
                }
            }
            guard end > start else { break }

            var chunk = data[start..<end]
            var decoded = String(data: Data(chunk), encoding: foundationEncoding)
            var attempts = 0
            while decoded == nil, attempts < 8, chunk.count > 1 {
                chunk = chunk.dropLast(sourceEncoding.isUTF16 ? 2 : 1)
                if sourceEncoding.isUTF16, chunk.count % 2 != 0 {
                    chunk = chunk.dropLast(1)
                }
                decoded = String(data: Data(chunk), encoding: foundationEncoding)
                attempts += 1
            }
            guard let decoded else { throw CSVParseError.undecodableText }
            if !feed(decoded, to: parser) { break }
            start += chunk.count
        }
    }

    private static func feed(_ text: String, to parser: IncrementalParser) -> Bool {
        if let result = text.utf8.withContiguousStorageIfAvailable({ parser.consume($0) }) {
            return result
        }
        let bytes = Array(text.utf8)
        return bytes.withUnsafeBufferPointer { parser.consume($0) }
    }

    private static func detectDelimiter(
        in data: Data,
        sourceEncoding: SourceEncoding,
        preferred: CSVDelimiter?
    ) -> CSVDelimiter {
        let byteLimit = sourceEncoding.isUTF16 ? 262_144 : 131_072
        let text = decodedPrefix(data, sourceEncoding: sourceEncoding, byteLimit: byteLimit)
        return detectDelimiter(in: text, preferred: preferred)
    }

    private static func decodedPrefix(
        _ data: Data,
        sourceEncoding: SourceEncoding,
        byteLimit: Int
    ) -> String {
        let start = data.startIndex + min(sourceEncoding.bomLength, data.count)
        guard start < data.endIndex else { return "" }

        if sourceEncoding == .utf8 || sourceEncoding == .utf8BOM {
            let end = min(start + byteLimit, data.endIndex)
            return String(decoding: data[start..<end], as: UTF8.self)
        }

        guard let encoding = sourceEncoding.foundationEncoding else { return "" }
        var end = min(start + byteLimit, data.endIndex)
        if sourceEncoding.isUTF16 {
            if (end - start) % 2 != 0 { end -= 1 }
            if end - start >= 2,
               trailingHighSurrogate(in: data, endingAt: end, sourceEncoding: sourceEncoding) {
                end -= 2
            }
        }

        for _ in 0..<4 {
            if let text = String(data: Data(data[start..<end]), encoding: encoding) {
                return text
            }
            end -= sourceEncoding.isUTF16 ? 2 : 1
            if end <= start { break }
        }
        return ""
    }

    private static func trailingHighSurrogate(
        in data: Data,
        endingAt end: Int,
        sourceEncoding: SourceEncoding
    ) -> Bool {
        guard end - data.startIndex >= 2 else { return false }
        let previous = data[end - 2]
        let last = data[end - 1]
        let unit: UInt16
        if sourceEncoding == .utf16LE {
            unit = UInt16(previous) | (UInt16(last) << 8)
        } else {
            unit = UInt16(last) | (UInt16(previous) << 8)
        }
        return unit >= 0xD800 && unit <= 0xDBFF
    }

    private static func parseBuffer(
        _ bytes: UnsafeBufferPointer<UInt8>,
        delimiter: CSVDelimiter,
        options: CSVParseOptions,
        encoding: String,
        start: UInt64,
        onBatch: @escaping (ParseBatch) -> Bool
    ) -> ParseSummary {
        let parser = IncrementalParser(
            delimiter: delimiter,
            encoding: encoding,
            options: options,
            start: start,
            onBatch: onBatch
        )
        _ = parser.consume(bytes)
        return parser.finish()
    }

    /// Stateful record scanner shared by whole-buffer and chunked file
    /// parsing. A field or quoted value can span any number of `consume` calls.
    private final class IncrementalParser {
        private let delimiter: CSVDelimiter
        private let delimiterByte: UInt8
        private let encoding: String
        private let usesHeaderOption: Bool
        private let start: UInt64
        private let onBatch: (ParseBatch) -> Bool

        private var record: [String] = []
        private var field: [UInt8] = []
        private var inQuotes = false
        private var atFieldStart = true
        private var rowHasContent = false

        private var headerResolved = false
        private var headers: [String] = []
        private var columnCount = 0
        private var batchRows: [[String]] = []
        private var nextEmitAt: Int
        private var totalRecords = 0
        private var widthCounts: [Int: Int] = [:]
        private var sampler = TypeSampler()
        private var isCancelled = false

        init(
            delimiter: CSVDelimiter,
            encoding: String,
            options: CSVParseOptions,
            start: UInt64,
            onBatch: @escaping (ParseBatch) -> Bool
        ) {
            self.delimiter = delimiter
            self.delimiterByte = delimiter.rawValue.asciiValue ?? 44
            self.encoding = encoding
            self.usesHeaderOption = options.hasHeaderRow
            self.start = start
            self.onBatch = onBatch
            self.nextEmitAt = options.hasHeaderRow ? 1_000 : 1
            self.field.reserveCapacity(64)
        }

        private func flush() -> Bool {
            guard !batchRows.isEmpty else { return true }
            let batch = ParseBatch(
                headers: headers,
                rows: batchRows,
                columnCount: columnCount,
                detectedTypes: sampler.types(columnCount: headers.count),
                delimiter: delimiter,
                usesHeaderRow: usesHeaderOption && totalRecords > 0
            )
            batchRows = []
            return onBatch(batch)
        }

        private func handleRecord(_ fields: [String]) -> Bool {
            totalRecords += 1
            widthCounts[fields.count, default: 0] += 1

            if usesHeaderOption && !headerResolved {
                headerResolved = true
                headers = fields.enumerated().map { index, value in
                    CSVParser.normalisedHeader(value, fallbackIndex: index)
                }
                columnCount = headers.count
                sampler.ensureCapacity(columnCount)
                // Show the column titles immediately, even before enough data
                // rows have arrived for the first full batch.
                return onBatch(ParseBatch(
                    headers: headers,
                    rows: [],
                    columnCount: columnCount,
                    detectedTypes: sampler.types(columnCount: columnCount),
                    delimiter: delimiter,
                    usesHeaderRow: true
                ))
            }

            if !usesHeaderOption, fields.count > columnCount {
                columnCount = fields.count
                headers = (0..<columnCount).map { "Column \($0 + 1)" }
                sampler.ensureCapacity(columnCount)
            }

            var row = fields
            if row.count < columnCount {
                row.append(contentsOf: repeatElement("", count: columnCount - row.count))
            }
            sampler.sample(row: fields, columnCount: columnCount)
            batchRows.append(row)

            if batchRows.count >= nextEmitAt {
                if !flush() { return false }
                nextEmitAt = nextEmitAt < 1_000 ? 1_000 : min(nextEmitAt * 2, 100_000)
            }
            return true
        }

        func consume(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
            guard !isCancelled else { return false }

            let quote: UInt8 = 34
            let lineFeed: UInt8 = 10
            let carriageReturn: UInt8 = 13
            var index = 0

            while index < bytes.count {
                let byte = bytes[index]

                if inQuotes {
                    if byte == quote {
                        if index + 1 < bytes.count && bytes[index + 1] == quote {
                            field.append(quote)
                            index += 2
                            continue
                        }
                        inQuotes = false
                        index += 1
                        continue
                    }
                    field.append(byte)
                    rowHasContent = true
                    index += 1
                    continue
                }

                if byte == quote && atFieldStart {
                    inQuotes = true
                    rowHasContent = true
                    atFieldStart = false
                    index += 1
                    continue
                }

                if byte == delimiterByte {
                    record.append(String(decoding: field, as: UTF8.self))
                    field.removeAll(keepingCapacity: true)
                    atFieldStart = true
                    rowHasContent = true
                    index += 1
                    continue
                }

                if byte == lineFeed || byte == carriageReturn {
                    if rowHasContent || !record.isEmpty || !field.isEmpty {
                        record.append(String(decoding: field, as: UTF8.self))
                        if !handleRecord(record) {
                            isCancelled = true
                            break
                        }
                    }
                    record.removeAll(keepingCapacity: true)
                    field.removeAll(keepingCapacity: true)
                    rowHasContent = false
                    atFieldStart = true

                    if byte == carriageReturn && index + 1 < bytes.count && bytes[index + 1] == lineFeed {
                        index += 2
                    } else {
                        index += 1
                    }
                    continue
                }

                field.append(byte)
                rowHasContent = true
                atFieldStart = false
                index += 1
            }

            return !isCancelled
        }

        func finish() -> ParseSummary {
            if !isCancelled, rowHasContent || !record.isEmpty || !field.isEmpty {
                record.append(String(decoding: field, as: UTF8.self))
                _ = handleRecord(record)
            }

            if !isCancelled {
                _ = flush()
            }

            let end = DispatchTime.now().uptimeNanoseconds
            let duration = Double(end - start) / 1_000_000_000

            var warnings: [String] = []
            let maximumWidth = widthCounts.keys.max() ?? 0
            let raggedRowCount = maximumWidth > 0
                ? totalRecords - (widthCounts[maximumWidth] ?? 0)
                : 0
            if raggedRowCount > 0 {
                let noun = raggedRowCount == 1 ? "row has" : "rows have"
                warnings.append("\(raggedRowCount) \(noun) a different number of columns; missing cells were left empty.")
            }

            return ParseSummary(
                headers: headers,
                detectedTypes: sampler.types(columnCount: headers.count),
                columnCount: headers.count,
                delimiter: delimiter,
                encoding: encoding,
                usesHeaderRow: usesHeaderOption && totalRecords > 0,
                raggedRowCount: raggedRowCount,
                warnings: warnings,
                parseDuration: duration
            )
        }
    }

    private static func containsBinaryControls(_ text: String) -> Bool {
        var suspicious = 0
        var checked = 0
        for scalar in text.unicodeScalars {
            checked += 1
            if scalar.value == 0 || (scalar.value < 0x20 && scalar.value != 0x09 && scalar.value != 0x0A && scalar.value != 0x0D && scalar.value != 0x0C) {
                suspicious += 1
                if suspicious > max(8, checked / 100) { return true }
            }
            if checked >= 65_536 { break }
        }
        return false
    }

    private static func containsBinaryBytes(_ data: Data) -> Bool {
        let sample = data.prefix(65_536)
        guard !sample.isEmpty else { return false }
        var suspicious = 0
        for byte in sample {
            if byte == 0 || (byte < 0x20 && byte != 0x09 && byte != 0x0A && byte != 0x0D && byte != 0x0C) {
                suspicious += 1
                if suspicious > max(8, sample.count / 100) { return true }
            }
        }
        return false
    }

    // MARK: - Delimiter detection

    static func detectDelimiter(in text: String, preferred: CSVDelimiter? = nil) -> CSVDelimiter {
        let sample = String(text.prefix(131_072))
        let bytes = Array(sample.utf8)
        guard !bytes.isEmpty else { return .comma }

        var recordCounts: [CSVDelimiter: [Int]] = [:]
        for delimiter in CSVDelimiter.allCases {
            recordCounts[delimiter] = []
        }

        var counts: [CSVDelimiter: Int] = [:]
        var inQuotes = false
        var index = 0
        var processedRecords = 0
        let maximumRecords = 80

        func finishRecord() {
            guard processedRecords < maximumRecords else { return }
            let hasDelimiter = CSVDelimiter.allCases.contains { (counts[$0] ?? 0) > 0 }
            if hasDelimiter {
                for delimiter in CSVDelimiter.allCases {
                    recordCounts[delimiter, default: []].append(counts[delimiter] ?? 0)
                }
                processedRecords += 1
            }
            counts = [:]
        }

        while index < bytes.count && processedRecords < maximumRecords {
            let byte = bytes[index]
            if byte == 34 { // "
                if inQuotes && index + 1 < bytes.count && bytes[index + 1] == 34 {
                    index += 2
                    continue
                }
                inQuotes.toggle()
                index += 1
                continue
            }

            if !inQuotes && (byte == 10 || byte == 13) {
                finishRecord()
                if byte == 13 && index + 1 < bytes.count && bytes[index + 1] == 10 {
                    index += 2
                } else {
                    index += 1
                }
                continue
            }

            if !inQuotes {
                for delimiter in CSVDelimiter.allCases where byte == delimiter.rawValue.asciiValue {
                    counts[delimiter, default: 0] += 1
                }
            }
            index += 1
        }

        if processedRecords < maximumRecords {
            finishRecord()
        }

        var best: (delimiter: CSVDelimiter, score: Double) = (.comma, 0)
        for delimiter in CSVDelimiter.allCases {
            let countsForDelimiter = recordCounts[delimiter] ?? []
            guard !countsForDelimiter.isEmpty else { continue }

            let frequencies = Dictionary(grouping: countsForDelimiter, by: { $0 }).mapValues(\.count)
            guard let mode = frequencies.max(by: { lhs, rhs in
                lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value < rhs.value
            }) else { continue }

            guard mode.key > 0 else { continue }
            let consistency = Double(mode.value) / Double(countsForDelimiter.count)
            // Prefer a delimiter that appears in most records, then one that
            // produces a useful number of columns. File extensions give a
            // strong hint for tab- or pipe-delimited files.
            var score = consistency * 1_000 + Double(min(mode.key, 24))
            if delimiter == preferred, consistency >= 0.5 {
                score += 2_000
            }
            if score > best.score {
                best = (delimiter, score)
            }
        }

        return best.delimiter
    }

    // MARK: - Column metadata

    /// Bounded type sampling that tracks the first rows of a stream.
    private struct TypeSampler {
        private static let maximumRows = 4_000
        private static let maximumValuesPerColumn = 400

        private var sampledRows = 0
        private var sampled: [Int] = []
        private var numberCounts: [Int] = []
        private var dateCounts: [Int] = []
        private var booleanCounts: [Int] = []

        mutating func ensureCapacity(_ count: Int) {
            guard sampled.count < count else { return }
            let extra = count - sampled.count
            sampled.append(contentsOf: repeatElement(0, count: extra))
            numberCounts.append(contentsOf: repeatElement(0, count: extra))
            dateCounts.append(contentsOf: repeatElement(0, count: extra))
            booleanCounts.append(contentsOf: repeatElement(0, count: extra))
        }

        mutating func sample(row: [String], columnCount: Int) {
            guard sampledRows < Self.maximumRows else { return }
            ensureCapacity(columnCount)
            sampledRows += 1

            let limit = min(columnCount, row.count)
            var column = 0
            while column < limit {
                guard sampled[column] < Self.maximumValuesPerColumn else {
                    column += 1
                    continue
                }
                let value = row[column].trimmingCharacters(in: .whitespacesAndNewlines)
                if !value.isEmpty {
                    sampled[column] += 1
                    if ColumnValue.number(from: value) != nil {
                        numberCounts[column] += 1
                    } else if ColumnValue.boolean(from: value) != nil {
                        booleanCounts[column] += 1
                    } else if ColumnValue.date(from: value) != nil {
                        dateCounts[column] += 1
                    }
                }
                column += 1
            }
        }

        mutating func types(columnCount: Int) -> [ColumnType] {
            ensureCapacity(columnCount)
            return (0..<columnCount).map { index in
                guard sampled[index] > 0 else { return .text }
                let total = Double(sampled[index])
                if Double(numberCounts[index]) / total >= 0.9 { return .number }
                if Double(booleanCounts[index]) / total >= 0.9 { return .boolean }
                if Double(dateCounts[index]) / total >= 0.9 { return .date }
                return .text
            }
        }
    }

    // MARK: - Helpers

    private static func normalisedHeader(_ value: String, fallbackIndex: Int) -> String {
        let flattened = value
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return flattened.isEmpty ? "Column \(fallbackIndex + 1)" : flattened
    }

    private static func stripLeadingBOM(_ text: String) -> String {
        var result = text
        while result.hasPrefix("\u{FEFF}") {
            result.removeFirst()
        }
        return result
    }
}
