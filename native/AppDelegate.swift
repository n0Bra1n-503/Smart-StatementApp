import CryptoKit
import Flutter
import PDFKit
import UIKit
import UniformTypeIdentifiers
import Vision

private struct StatementFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// The PDF is locked and either no password or the wrong one was supplied.
private struct PasswordNeeded: Error {
    let wrong: Bool
}

private struct Glyph {
    let text: String
    let box: CGRect
}

private struct Line {
    var glyphs: [Glyph]
    var y: CGFloat { glyphs[0].box.midY }

    func column(_ left: CGFloat, _ right: CGFloat) -> String {
        let selected = glyphs.filter { $0.box.midX >= left && $0.box.midX < right }
            .sorted { $0.box.minX < $1.box.minX }
        var output = ""
        var previous: CGRect?
        for glyph in selected {
            if let previous, glyph.box.minX - previous.maxX > 2.4,
               !output.hasSuffix(" ") { output += " " }
            output += glyph.text
            previous = glyph.box
        }
        return output.trimmingCharacters(in: .whitespaces)
    }

    var text: String { column(-.greatestFiniteMagnitude, .greatestFiniteMagnitude) }
}

private enum StatementBank: String, CaseIterable {
    case saras, indus, axis, sbi, bob, canara, icici, hdfc, rbl

    /// Layouts read from the PDF's own line selections rather than rebuilt glyphs.
    var readsSelections: Bool { [.sbi, .bob, .canara, .icici, .hdfc, .rbl].contains(self) }

    var width: CGFloat {
        switch self {
        case .saras: return 782
        case .indus: return 842
        case .axis, .sbi, .bob, .icici: return 595
        case .canara: return 709
        case .hdfc: return 638
        case .rbl: return 612
        }
    }

    var dateColumn: Range<CGFloat> {
        switch self {
        case .saras: return 0..<124
        case .indus: return 0..<120
        case .axis: return 35..<83
        case .sbi: return 15..<85.5
        case .bob: return 49..<103
        case .canara: return 14..<96
        case .icici: return 20..<72
        case .hdfc: return 28..<66
        case .rbl: return 300..<390
        }
    }

    var cropColumn: Range<CGFloat> {
        switch self {
        case .saras: return 10..<530
        case .indus: return 36..<713
        case .axis: return 36..<444
        case .sbi: return 15..<588
        case .bob: return 20..<576
        case .canara: return 14..<696
        case .icici: return 24..<588
        case .hdfc: return 28..<632
        case .rbl: return 10..<600
        }
    }

    var brandMarkers: [String] {
        switch self {
        case .saras: return ["saraswat bank", "saraswat co-operative bank"]
        case .indus: return ["indusind bank"]
        case .axis: return ["statement of axis account"]
        case .sbi: return ["state bank of india"]
        case .bob: return ["barb0", "bank of baroda", "bob world"]
        case .canara: return ["cnrb0", "canara bank"]
        case .icici: return ["icicibank.com"]
        case .hdfc: return ["ifsc: hdfc0"]
        case .rbl: return ["code: ratn0"]
        }
    }
}

private struct RowResult {
    var rows: [[String: Any]] = []
    var issues: [[String: Any]] = []
    /// Narration at the top of a page that finishes the previous page's last row.
    var carried: [(text: String, indented: Bool)] = []
    var usedAmountOCR = false
}

private enum Parser {
    static func lines(_ page: PDFPage, bounds: CGRect, scale: CGFloat) -> [Line] {
        guard let text = page.string else { return [] }
        let units = text as NSString
        var glyphs: [Glyph] = []
        for index in 0..<min(units.length, page.numberOfCharacters) {
            let char = units.substring(with: NSRange(location: index, length: 1))
            if char.rangeOfCharacter(from: .newlines) != nil { continue }
            let box = page.characterBounds(at: index)
            if box.isEmpty || box.isInfinite { continue }
            let normalized = box.offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                .applying(CGAffineTransform(scaleX: scale, y: scale))
            glyphs.append(Glyph(text: char, box: normalized))
        }
        return groupLines(glyphs)
    }

    static func recognizedLines(_ page: PDFPage, bounds: CGRect, scale: CGFloat) throws -> [Line] {
        guard let source = page.pageRef else { return [] }
        let longestSide = max(bounds.width, bounds.height)
        let rasterScale = min(3.5, 3200 / longestSide)
        let format = UIGraphicsImageRendererFormat()
        format.scale = rasterScale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: bounds.size, format: format)
        let image = renderer.image { rendering in
            let context = rendering.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: bounds.size))
            context.translateBy(x: -bounds.minX, y: bounds.maxY)
            context.scaleBy(x: 1, y: -1)
            context.drawPDFPage(source)
        }
        guard let cgImage = image.cgImage else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["en-US"]
        request.usesLanguageCorrection = false
        try VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
        let tokens = try NSRegularExpression(pattern: #"\S+"#)
        var glyphs: [Glyph] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            let matches = tokens.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
            for match in matches {
                guard let range = Range(match.range, in: text),
                      let boundsOfWord = try? candidate.boundingBox(for: range) else { continue }
                let word = boundsOfWord.boundingBox
                let box = word.applying(CGAffineTransform(scaleX: bounds.width * scale, y: bounds.height * scale))
                glyphs.append(Glyph(text: String(text[range]), box: box))
            }
        }
        return groupLines(glyphs)
    }

    private static func groupLines(_ glyphs: [Glyph]) -> [Line] {
        var result: [Line] = []
        for glyph in glyphs.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let last = result.indices.last, abs(result[last].y - glyph.box.midY) < 3.5 {
                result[last].glyphs.append(glyph)
            } else {
                result.append(Line(glyphs: [glyph]))
            }
        }
        return result
    }

    static func date(_ text: String, yearFirst: Bool) -> String? {
        let compact = text.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        let isoPattern = #"^[0-9]{4}[/.-][0-9]{1,2}[/.-][0-9]{1,2}$"#
        let dayPattern = #"^[0-9]{1,2}[/.-][0-9]{1,2}[/.-][0-9]{4}$"#
        let isISO = compact.range(of: isoPattern, options: .regularExpression) != nil
        guard (yearFirst && isISO) || compact.range(of: dayPattern, options: .regularExpression) != nil else {
            return nil
        }
        let values = compact.split(whereSeparator: { "/.-".contains($0) }).compactMap { Int($0) }
        guard values.count == 3 else { return nil }
        let year = isISO ? values[0] : values[2]
        let month = values[1]
        let day = isISO ? values[2] : values[0]
        let iso = String(format: "%04d-%02d-%02d", year, month, day)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = "yyyy-MM-dd"
        guard let parsed = format.date(from: iso), format.string(from: parsed) == iso else { return nil }
        return iso
    }

    static func amount(_ input: String) -> Int? {
        let value = input.replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "−", with: "-").replacingOccurrences(of: "₹", with: "")
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: #"^([+-])\s+"#, with: "$1", options: .regularExpression)
        guard value.range(of: #"^[+-]?(?:[0-9]{1,13}(?:\.[0-9]{1,2})?|\.[0-9]{1,2})$"#,
                          options: .regularExpression) != nil else { return nil }
        let parts = value.split(separator: ".", omittingEmptySubsequences: false)
        let whole = Int(parts[0]) ?? 0
        let fraction = parts.count == 2 ? (Int(parts[1]) ?? 0) * (parts[1].count == 1 ? 10 : 1) : 0
        return whole * 100 + (value.hasPrefix("-") ? -fraction : fraction)
    }

    static func narration(_ raw: [String], bank: StatementBank) -> (String, String) {
        let indus = bank == .indus
        var text = ""
        for (index, piece) in raw.enumerated() {
            if index == 0 { text = piece; continue }
            let last = text.split(whereSeparator: { "/:".contains($0) }).last.map(String.init) ?? text
            let prefix = text.split(whereSeparator: { "/:".contains($0) }).first?.uppercased()
            let delimiters = text.filter { "/:".contains($0) }.count
            let referenceWrap = !indus && delimiters <= (prefix == "IB" ? 2 : 1) &&
                piece.first?.isNumber == true && last.last?.isNumber == true
            // The IndusInd export wraps particulars at 32 characters.
            // A 31-character line ends at a word boundary in this layout.
            let indusWrap = indus && raw[index - 1].count == 32
            let adjacent = text.last.map { "/:".contains($0) } == true ||
                piece.first.map { "/:".contains($0) } == true
            text += (adjacent || referenceWrap || indusWrap ? "" : " ") + piece
        }
        let parts = text.split(whereSeparator: { "/:".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var party: String?
        if bank == .axis {
            let code = parts.first?.uppercased()
            if let code, ["NEFT", "RTGS", "IMPS"].contains(code), parts.count >= 3 {
                party = parts.last
            } else if code == "UPI", parts.count >= 4 {
                party = parts[3]
            }
        } else if indus, let code = parts.first?.uppercased() {
            let index: Int? = ["N", "R"].contains(code) ? 3 : (code == "IMPS" ? 4 : nil)
            if let index, parts.indices.contains(index) {
                party = parts[index].replacingOccurrences(of: #"(?i)MSME$"#, with: "", options: .regularExpression)
            }
        } else if let index = parts.firstIndex(where: { ["NEFT", "RTGS"].contains($0.uppercased()) }),
                  parts.indices.contains(index + 2) {
            party = parts[index + 2]
        } else if parts.first?.uppercased() == "IMPS", parts.count >= 4 {
            party = parts[3]
        }
        return (text, party?.isEmpty == false ? party! : (text.isEmpty ? "Unknown party" : text))
    }

    static func indusParty(_ narration: String, amount: Int, fallback: String) -> String {
        let joined = narration.replacingOccurrences(of: #"\\[ \t]*\r?\n[ \t]*"#, with: "", options: .regularExpression)
        let fields = joined.split(separator: "/", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let code = fields.first?.uppercased()
        if code == "IMPS", fields.count >= 5,
           fields[3].range(of: #"^[A-Z]{4}$"#, options: [.regularExpression, .caseInsensitive]) != nil {
            let party = fields[4].replacingOccurrences(of: #"(?i)MSME$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            return party.isEmpty ? fallback : party
        }
        if amount > 0, code == "R" || code == "N" {
            let details = fields.dropFirst(3).filter { !$0.isEmpty }
            if !details.isEmpty { return details.suffix(3).joined(separator: " / ") }
        }
        return fallback
    }

    static func parse(_ document: PDFDocument, bank identifier: String) throws -> [String: Any] {
        guard let bank = StatementBank(rawValue: identifier), document.pageCount > 0 else {
            throw StatementFailure("Choose a bank statement PDF with at least one page.")
        }
        var rows: [[String: Any]] = []
        var issues: [[String: Any]] = []
        var period: (String, String)?
        var ocrPages = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else { continue }
            let bounds = page.bounds(for: .cropBox)
            guard page.rotation == 0, !bounds.isEmpty, !bounds.isInfinite else {
                issues.append(pageIssue(index))
                continue
            }
            let scale = bank.width / bounds.width
            if index == 0, let signed = signatureBank(page.string ?? ""), signed != bank { throw wrongBankError() }
            if bank.readsSelections {
                // These exports report character positions out of step with their text, or
                // wrap cells unevenly, so they are read through PDF selections.
                let text = page.string ?? ""
                if index == 0 && wrongBank([text], bank: bank) {
                    throw wrongBankError()
                }
                let parsed: RowResult
                switch bank {
                case .bob: parsed = parseBoBRows(page, index: index, bounds: bounds)
                case .canara: parsed = parseCanaraRows(page, index: index, bounds: bounds)
                case .icici: parsed = parseICICIRows(page, index: index, bounds: bounds)
                case .hdfc: parsed = parseHDFCRows(page, index: index, bounds: bounds)
                case .rbl: parsed = parseRBLRows(page, index: index, bounds: bounds)
                default: parsed = parseSBIRows(page, index: index, bounds: bounds, scale: scale)
                }
                if !parsed.carried.isEmpty, var last = rows.last, let started = last["description"] as? String {
                    let description = hdfcNarration([(started, false)] + parsed.carried)
                    last["description"] = description
                    last["party"] = hdfcParty(description)
                    rows[rows.count - 1] = last
                }
                rows.append(contentsOf: parsed.rows)
                issues.append(contentsOf: parsed.issues)
                if parsed.rows.isEmpty && parsed.issues.isEmpty &&
                    !isClosingPage(page, text: text, bounds: bounds, scale: scale, bank: bank) {
                    issues.append(pageIssue(index))
                }
                if period == nil { period = headerPeriod(text, bank: bank) }
                continue
            }
            var pageLines = lines(page, bounds: bounds, scale: scale)
            if index == 0 && wrongBank(pageLines, bank: bank) { throw wrongBankError() }
            var parsed = parseRows(pageLines, page: index, bounds: bounds, scale: scale, bank: bank,
                                   sourcePage: bank == .saras ? nil : page)
            // Keep the original page-level OCR decision when the Saraswat glyphs cannot form any rows.
            if bank == .saras && !parsed.rows.isEmpty {
                parsed = parseRows(pageLines, page: index, bounds: bounds, scale: scale, bank: bank,
                                   sourcePage: page)
            }
            var usedOCR = parsed.usedAmountOCR
            if parsed.rows.isEmpty && !isNonTransactionPage(pageLines),
               let scanned = try? recognizedLines(page, bounds: bounds, scale: scale) {
                if index == 0 && wrongBank(scanned, bank: bank) { throw wrongBankError() }
                let scannedRows = parseRows(scanned, page: index, bounds: bounds, scale: scale, bank: bank,
                                            sourcePage: bank == .saras ? page : nil)
                if !scannedRows.rows.isEmpty || scannedRows.issues.count > parsed.issues.count {
                    pageLines = scanned
                    parsed = scannedRows
                    usedOCR = true
                }
            }
            if usedOCR { ocrPages += 1 }
            if parsed.rows.isEmpty && parsed.issues.isEmpty && !isNonTransactionPage(pageLines) {
                issues.append(pageIssue(index))
            }
            rows.append(contentsOf: parsed.rows)
            issues.append(contentsOf: parsed.issues)
            if period == nil { period = statementPeriod(pageLines, bank: bank) }
        }
        guard !rows.isEmpty || !issues.isEmpty else {
            throw StatementFailure("No transaction rows or pages to review were found in this PDF.")
        }
        let dates = rows.compactMap { $0["day"] as? String }.sorted()
        // A header period that does not cover the rows is not this file's period.
        if bank.readsSelections, let header = period, let first = dates.first, let last = dates.last,
           first < header.0 || last > header.1 {
            period = nil
        }
        var record: [String: Any] = [
            "rows": rows, "reviewItems": issues,
            "periodFromHeader": period != nil,
            "skipped": issues.filter { $0["crop"] != nil }.count,
            "ocrPages": ocrPages, "unreadablePages": issues.filter { $0["crop"] == nil }.count,
        ]
        record["from"] = period?.0 ?? dates.first
        record["to"] = period?.1 ?? dates.last
        return record
    }

    private static func statementPeriod(_ lines: [Line], bank: StatementBank) -> (String, String)? {
        for line in lines {
            let text = line.text
            switch bank {
            case .axis:
                let pattern = #"(?i)from\s*:\s*([0-9 -]+?)\s+to\s*:\s*([0-9 -]+)"#
                guard let regex = try? NSRegularExpression(pattern: pattern),
                      let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
                      let first = Range(match.range(at: 1), in: text),
                      let last = Range(match.range(at: 2), in: text),
                      let start = date(String(text[first]), yearFirst: false),
                      let end = date(String(text[last]), yearFirst: false) else { continue }
                return (start, end)
            case .indus:
                guard text.lowercased().contains("period"), let colon = text.firstIndex(of: ":") else { continue }
                let parts = text[text.index(after: colon)...].components(separatedBy: " - ")
                guard parts.count == 2 else { continue }
                let format = DateFormatter()
                format.locale = Locale(identifier: "en_US_POSIX")
                format.timeZone = TimeZone(secondsFromGMT: 0)
                format.dateFormat = "d MMMM yyyy"
                let dates = parts.compactMap { format.date(from: $0.trimmingCharacters(in: .whitespaces)) }
                guard dates.count == 2 else { continue }
                format.dateFormat = "yyyy-MM-dd"
                return (format.string(from: dates[0]), format.string(from: dates[1]))
            case .sbi, .bob, .canara, .icici, .hdfc, .rbl:
                return nil
            case .saras:
                guard text.lowercased().contains("date from"), text.lowercased().contains("date to"),
                      let start = date(line.column(200, 315), yearFirst: false),
                      let end = date(line.column(582, 685), yearFirst: false) else { continue }
                return (start, end)
            }
        }
        return nil
    }

    private static func wrongBankError() -> StatementFailure {
        StatementFailure("This PDF appears to be from another bank. Use that bank’s Add button.")
    }

    private static func wrongBank(_ lines: [Line], bank: StatementBank) -> Bool {
        let column = bank.dateColumn
        let heading = lines.prefix { date($0.column(column.lowerBound, column.upperBound), yearFirst: true) == nil }
        return wrongBank(heading.prefix(25).map(\.text), bank: bank)
    }

    private static func wrongBank(_ heading: [String], bank: StatementBank) -> Bool {
        // Only the top of the page: narrations further down can name other banks.
        let text = String(heading.joined(separator: " ").lowercased().prefix(600))
        let recognized = StatementBank.allCases.filter { candidate in
            candidate.brandMarkers.contains { text.contains($0) }
        }
        return recognized.count == 1 && recognized.first != bank
    }

    private static func isNonTransactionPage(_ lines: [Line]) -> Bool {
        let heading = lines.prefix(8).map(\.text).joined(separator: " ").lowercased()
        return heading.contains("legends :") || heading.contains("legends:") ||
            heading.hasPrefix("invoice ") || heading == "invoice"
    }

    private static func pageIssue(_ index: Int) -> [String: Any] {
        ["page": index, "reason": "Could not locate individual transaction rows on this page."]
    }

    static let sarasAmountColumn: Range<CGFloat> = 360..<530
    private static let indusDebit: Range<CGFloat> = 528..<621
    private static let indusCredit: Range<CGFloat> = 621..<713

    private static func cellAmount(_ cells: [String], normalizeSpacing: Bool) -> Int? {
        let blank: Set<String> = ["", "-", "–", "—", "−"]
        let values = cells.map { text in
            text.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }.filter { !blank.contains($0) }
        guard values.count <= 1 else { return nil }
        guard let value = values.first else { return 0 }
        if let parsed = amount(value) { return parsed }
        guard normalizeSpacing else { return nil }

        // A PDF may place the separator in its own text fragment.
        let joined = value.replacingOccurrences(of: #"\s*([,.])\s*"#, with: "$1", options: .regularExpression)
        if let parsed = amount(joined) { return parsed }
        // Accept spaces used as thousands separators, without joining arbitrary numbers.
        guard joined.range(of: #"^[+-]?[0-9]{1,3}(?: [0-9]{3})+\.[0-9]{2}$"#,
                           options: .regularExpression) != nil else { return nil }
        return amount(joined.replacingOccurrences(of: " ", with: ""))
    }

    private static func cellTexts(_ lines: [Line], column: Range<CGFloat>) -> [String] {
        lines.map { $0.column(column.lowerBound, column.upperBound) }
    }

    private static func signedAmount(withdrawal: Int?, deposit: Int?) -> Int? {
        guard let withdrawal, let deposit, withdrawal >= 0, deposit >= 0,
              (withdrawal > 0) != (deposit > 0) else { return nil }
        return deposit - withdrawal
    }

    static func cellRegion(_ column: Range<CGFloat>, row: CGRect, bounds: CGRect, scale: CGFloat) -> CGRect {
        CGRect(x: bounds.minX + column.lowerBound / scale, y: row.minY,
               width: (column.upperBound - column.lowerBound) / scale, height: row.height)
    }

    private static func bankAmount(
        _ lines: [Line], source: PDFPage?, row: CGRect, bounds: CGRect, scale: CGFloat, bank: StatementBank
    ) -> (value: Int?, usedOCR: Bool) {
        let debit = bank == .axis ? 318.5..<381.3 : indusDebit
        let credit = bank == .axis ? 381.3..<444.1 : indusCredit
        let normalizeSpacing = bank == .indus
        if let source, !row.isEmpty {
            // Reassembled PDF glyphs can mix a digit from an adjacent cell with this one.
            // Read each original cell before considering the reconstructed text.
            let debitText = source.selection(for: cellRegion(debit, row: row, bounds: bounds, scale: scale))?.string
            let creditText = source.selection(for: cellRegion(credit, row: row, bounds: bounds, scale: scale))?.string
            let withdrawal = cellAmount([debitText ?? ""], normalizeSpacing: normalizeSpacing)
            let deposit = cellAmount([creditText ?? ""], normalizeSpacing: normalizeSpacing)
            if let value = signedAmount(withdrawal: withdrawal, deposit: deposit) {
                return (value, false)
            }
            if let withdrawal, let deposit, (withdrawal != 0 || deposit != 0) {
                // Two readable nonzero values or a negative value cannot be assigned safely.
                return (nil, false)
            }
        }

        let withdrawal = cellAmount(cellTexts(lines, column: debit), normalizeSpacing: normalizeSpacing)
        let deposit = cellAmount(cellTexts(lines, column: credit), normalizeSpacing: normalizeSpacing)
        if let value = signedAmount(withdrawal: withdrawal, deposit: deposit) {
            return (value, false)
        }
        guard bank == .indus, let source, !row.isEmpty,
              !((withdrawal ?? 0) > 0 && (deposit ?? 0) > 0) else { return (nil, false) }

        // OCR is a fallback for these two cells only. Exclude cheque and running balance.
        let boundsOfAmounts = cellRegion(debit.lowerBound..<credit.upperBound, row: row, bounds: bounds, scale: scale)
        guard let scanned = try? recognizedLines(source, bounds: boundsOfAmounts, scale: scale) else {
            return (nil, false)
        }
        let divider = credit.lowerBound - debit.lowerBound
        let scanDebit = cellAmount(cellTexts(scanned, column: 0..<divider), normalizeSpacing: true)
        let scanCredit = cellAmount(
            cellTexts(scanned, column: divider..<(credit.upperBound - debit.lowerBound)),
            normalizeSpacing: true
        )
        if let withdrawal, withdrawal > 0, scanDebit != withdrawal { return (nil, false) }
        if let deposit, deposit > 0, scanCredit != deposit { return (nil, false) }
        let value = signedAmount(withdrawal: scanDebit, deposit: scanCredit)
        return (value, value != nil)
    }

    private static func amountReviewReason(_ bank: StatementBank, lines: [Line], anchor: Line) -> String {
        if bank == .saras {
            return anchor.column(sarasAmountColumn.lowerBound, sarasAmountColumn.upperBound).isEmpty
                ? "The PDF text layer did not provide a value in the amount column."
                : "The text in the amount column could not be interpreted as a signed number."
        }
        let debitColumn = bank == .axis ? 318.5..<381.3 : indusDebit
        let creditColumn = bank == .axis ? 381.3..<444.1 : indusCredit
        let debit = cellAmount(cellTexts(lines, column: debitColumn), normalizeSpacing: bank == .indus)
        let credit = cellAmount(cellTexts(lines, column: creditColumn), normalizeSpacing: bank == .indus)
        if let debit, let credit {
            if debit > 0 && credit > 0 { return "The PDF text shows nonzero values in both debit and credit." }
            if debit < 0 || credit < 0 { return "A debit or credit cell contains an unexpected negative value." }
            if debit == 0 && credit == 0 { return "The PDF text did not provide a nonzero debit or credit." }
        }
        if debit == nil && credit == nil { return "The text in both amount columns could not be interpreted." }
        if debit == nil { return "The text in the debit column could not be interpreted." }
        if credit == nil { return "The text in the credit column could not be interpreted." }
        return "The amount could not be recovered consistently from this row."
    }

    private static func recoverAxisDates(_ lines: [Line], page: PDFPage, bounds: CGRect, scale: CGFloat) -> [Line] {
        let column = StatementBank.axis.dateColumn
        let region = cellRegion(column, row: bounds, bounds: bounds, scale: scale)
        guard let selected = page.selection(for: region) else { return lines }
        var repaired = lines
        for item in selected.selectionsByLine() {
            guard let text = item.string, date(text, yearFirst: false) != nil else { continue }
            let rect = item.bounds(for: page)
                .offsetBy(dx: -bounds.minX, dy: -bounds.minY)
                .applying(CGAffineTransform(scaleX: scale, y: scale))
            guard !rect.isEmpty, !rect.isInfinite, column.contains(rect.midX) else { continue }
            let dateGlyph = Glyph(text: text, box: rect)
            if let index = repaired.indices.min(by: {
                abs(repaired[$0].y - rect.midY) < abs(repaired[$1].y - rect.midY)
            }), abs(repaired[index].y - rect.midY) < 4 {
                let original = repaired[index].column(column.lowerBound, column.upperBound)
                if date(original, yearFirst: false) != nil { continue }
                repaired[index].glyphs.removeAll { column.contains($0.box.midX) }
                repaired[index].glyphs.append(dateGlyph)
            } else {
                repaired.append(Line(glyphs: [dateGlyph]))
            }
        }
        return repaired.sorted { $0.y > $1.y }
    }

    /// SBI dates are written as dd-mm-yy.
    static func sbiDate(_ text: String) -> String? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "-")
        guard parts.count == 3, parts[2].count == 2 else { return nil }
        return date("\(parts[0])-\(parts[1])-20\(parts[2])", yearFirst: false)
    }

    private static func sbiAmount(_ text: String, suffix: String) -> Int? {
        let value = text.replacingOccurrences(of: #"\s+"#, with: "", options: .regularExpression)
        if value.isEmpty || value == "-" { return 0 }
        guard value.hasSuffix(suffix) else { return nil }
        return amount(String(value.dropLast(suffix.count)))
    }

    static func sbiNarration(_ lines: [String]) -> (String, String) {
        var text = ""
        for piece in lines {
            guard let last = text.last, let first = piece.first else { text += piece; continue }
            let delimiters = "/*-,"
            let fragment = text.split(whereSeparator: { "/*".contains($0) }).last.map(String.init) ?? text
            let next = piece.split(whereSeparator: { "/*".contains($0) }).first.map(String.init) ?? piece
            var joins = delimiters.contains(last) || delimiters.contains(first) ||
                (last.isNumber && first.isNumber)
            if text.uppercased().hasPrefix("UPI/") && text.filter({ $0 == "/" }).count == 3 {
                // UPI payee names are cut to eight characters, which shows where a wrap
                // split a word and where it fell on a space.
                joins = joins || fragment.count + 1 + next.count > 8 ||
                    (next.count == 1 && fragment == fragment.uppercased())
            } else {
                joins = joins || fragment.count == 1
            }
            text += (joins ? "" : " ") + piece
        }
        var party = text
        let slashed = text.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        let starred = text.split(separator: "*").map { $0.trimmingCharacters(in: .whitespaces) }
        if slashed.first?.uppercased() == "UPI", slashed.count >= 4 {
            party = slashed[3]
        } else if ["NEFT", "RTGS"].contains(starred.first?.uppercased() ?? ""), starred.count >= 4 {
            party = starred[3]
        } else {
            let name = text.replacingOccurrences(of: #"^ACH(?:Cr|Dr) [A-Z]{4}[0-9]+\s*"#, with: "",
                                                 options: .regularExpression)
            if !name.isEmpty { party = name }
        }
        return (text, party.isEmpty ? "Unknown party" : party)
    }

    private static func parseSBIRows(_ page: PDFPage, index: Int, bounds: CGRect, scale: CGFloat) -> RowResult {
        var result = RowResult()
        let dateRegion = cellRegion(StatementBank.sbi.dateColumn, row: bounds, bounds: bounds, scale: scale)
        let anchors: [(day: String?, y: CGFloat)] = (page.selection(for: dateRegion)?.selectionsByLine() ?? [])
            .compactMap { line in
                let text = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard text.range(of: #"^[0-9]{2}-[0-9]{2}-[0-9]{2}$"#, options: .regularExpression) != nil else {
                    return nil
                }
                return (sbiDate(text), line.bounds(for: page).midY)
            }
            .sorted { $0.y > $1.y }
        for (number, anchor) in anchors.enumerated() {
            // Cells are centred on the date. Stop halfway to the neighbouring rows.
            var half = 15 / scale
            if number > 0 { half = min(half, (anchors[number - 1].y - anchor.y) / 2) }
            if number + 1 < anchors.count { half = min(half, (anchor.y - anchors[number + 1].y) / 2) }
            let row = CGRect(x: 0, y: anchor.y - half, width: 0, height: half * 2)
            func cell(_ column: Range<CGFloat>) -> String {
                let region = cellRegion(column, row: row, bounds: bounds, scale: scale).insetBy(dx: 1, dy: 0.5)
                return (page.selection(for: region)?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let descriptionLines = cell(155.5..<306.5).components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            let amountValue = signedAmount(withdrawal: sbiAmount(cell(377..<437.5), suffix: "DR"),
                                           deposit: sbiAmount(cell(437.5..<508), suffix: "CR"))
            let columns = StatementBank.sbi.cropColumn
            let crop = [bounds.minX + columns.lowerBound / scale, row.minY,
                        (columns.upperBound - columns.lowerBound) / scale, row.height]
            guard let day = anchor.day, let amountValue, !descriptionLines.isEmpty else {
                var reasons: [String] = []
                if anchor.day == nil { reasons.append("The transaction date is missing or invalid.") }
                if amountValue == nil { reasons.append("The debit or credit amount could not be read.") }
                if descriptionLines.isEmpty { reasons.append("No transaction description was found.") }
                var issue: [String: Any] = ["page": index, "crop": crop, "reason": reasons.joined(separator: " ")]
                issue["day"] = anchor.day
                result.issues.append(issue)
                continue
            }
            let (description, party) = sbiNarration(descriptionLines)
            result.rows.append(["day": day, "amount": amountValue, "party": party, "description": description,
                                "page": index, "crop": crop])
        }
        return result
    }

    // MARK: - Layouts read from PDF selections

    private struct TextItem {
        let text: String
        let x: CGFloat
        let y: CGFloat
    }

    /// The text lines inside one table column, top to bottom.
    private static func columnItems(
        _ page: PDFPage, bounds: CGRect, _ column: Range<CGFloat>, centre: (CGRect) -> CGFloat = { $0.midY }
    ) -> [TextItem] {
        let region = CGRect(x: bounds.minX + column.lowerBound, y: bounds.minY,
                            width: column.upperBound - column.lowerBound, height: bounds.height)
        return (page.selection(for: region)?.selectionsByLine() ?? []).compactMap { line in
            let text = (line.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let box = line.bounds(for: page)
            return text.isEmpty ? nil : TextItem(text: text, x: box.minX - bounds.minX, y: centre(box))
        }.sorted { $0.y > $1.y }
    }

    private static func isAmount(_ text: String) -> Bool {
        text.range(of: #"^-?[0-9][0-9,]*\.[0-9]{2}$"#, options: .regularExpression) != nil
    }

    private static func leadingDate(_ text: String) -> String? {
        guard let range = text.range(of: #"^[0-9]{2}-[0-9]{2}-[0-9]{4}(?![0-9])"#,
                                     options: .regularExpression) else { return nil }
        return date(String(text[range]), yearFirst: false)
    }

    private static func nearest(_ items: [TextItem], to y: CGFloat, within distance: CGFloat) -> String? {
        items.filter { abs($0.y - y) <= distance }.min { abs($0.y - y) < abs($1.y - y) }?.text
    }

    private static func appendRow(
        _ result: inout RowResult, page: Int, bounds: CGRect, bank: StatementBank, top: CGFloat, bottom: CGFloat,
        day: String?, amount: Int?, description: String, party: String
    ) {
        let columns = bank.cropColumn
        let crop = [bounds.minX + columns.lowerBound, bottom, columns.upperBound - columns.lowerBound, top - bottom]
        guard let day, let amount, !description.isEmpty else {
            var reasons: [String] = []
            if day == nil { reasons.append("The transaction date is missing or invalid.") }
            if amount == nil { reasons.append("The debit or credit amount could not be read.") }
            if description.isEmpty { reasons.append("No transaction description was found.") }
            var issue: [String: Any] = ["page": page, "crop": crop, "reason": reasons.joined(separator: " ")]
            issue["day"] = day
            result.issues.append(issue)
            return
        }
        result.rows.append(["day": day, "amount": amount, "party": party.isEmpty ? description : party,
                            "description": description, "page": page, "crop": crop])
    }

    private static func fields(_ text: String, by separator: Character) -> [String] {
        text.split(separator: separator, omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
    }

    static func bobParty(_ text: String) -> String {
        let parts = fields(text, by: "/")
        switch parts.first?.uppercased() {
        case "UPI" where parts.count >= 5: return parts[4]
        case "IMPS" where parts.count >= 4: return parts[3...].joined(separator: " / ")
        case "MBK" where parts.count >= 4: return parts[3]
        case "ACH DEBIT", "ACH CREDIT": return parts.count >= 2 ? parts[1] : text
        default: return text
        }
    }

    private static func parseBoBRows(_ page: PDFPage, index: Int, bounds: CGRect) -> RowResult {
        var result = RowResult()
        let dates = columnItems(page, bounds: bounds, StatementBank.bob.dateColumn)
        guard let header = dates.first(where: { $0.text.hasPrefix("Transaction") }) else { return result }
        let balances = columnItems(page, bounds: bounds, 495..<576).filter { $0.y < header.y - 10 && isAmount($0.text) }
        let debits = columnItems(page, bounds: bounds, 363..<429)
        let credits = columnItems(page, bounds: bounds, 429..<495)
        for anchor in balances {
            func cell(_ items: [TextItem]) -> Int? {
                guard let text = nearest(items, to: anchor.y, within: 6) else { return nil }
                return text == "-" ? 0 : amount(text)
            }
            // Read from the date column too: a long reference can start underneath the dates.
            let region = CGRect(x: bounds.minX + 46, y: anchor.y - 10.5, width: 258, height: 21)
            var pieces = (page.selection(for: region)?.string ?? "")
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces).replacingOccurrences(
                    of: #"^(?:[0-9]{1,2}-[0-9]{1,2}-[0-9]{4,5}\s*|[0-9]{1,2}-\s*)+"#,
                    with: "", options: .regularExpression) }
                .filter { !$0.isEmpty && !($0.count == 1 && $0.first?.isNumber == true) }
            // A wrapped last letter is sometimes listed before the line it belongs to.
            if pieces.count > 1, pieces[0].count <= 2, pieces[0] != "U", pieces[1].contains("/") {
                pieces.append(pieces.removeFirst())
            }
            // Long cells wrap mid-word.
            let description = pieces.joined()
            let withdrawal = cell(debits)
            let deposit = cell(credits)
            if description.contains("Opening Balance") && withdrawal == 0 && deposit == 0 { continue }
            appendRow(&result, page: index, bounds: bounds, bank: .bob, top: anchor.y + 11, bottom: anchor.y - 11,
                      day: nearest(dates, to: anchor.y, within: 10).flatMap(leadingDate),
                      amount: signedAmount(withdrawal: withdrawal, deposit: deposit),
                      description: description, party: bobParty(description))
        }
        return result
    }

    static func canaraParty(_ text: String) -> String {
        let upper = text.uppercased()
        let parts = fields(text, by: "-")
        if upper.hasPrefix("NEFT ") || upper.hasPrefix("RTGS "), parts.count >= 4 { return parts[3] }
        if upper.hasPrefix("UPI-") || upper.hasPrefix("SELF-"), parts.count >= 2 { return parts[1] }
        if upper.hasPrefix("FUNDS TRANSFER"), parts.count >= 2 { return parts[1] }
        if let payee = text.range(of: "for payee", options: .caseInsensitive) {
            let name = text[payee.upperBound...].trimmingCharacters(in: CharacterSet(charactersIn: " -"))
            if !name.isEmpty { return name }
        }
        return text
    }

    private static func parseCanaraRows(_ page: PDFPage, index: Int, bounds: CGRect) -> RowResult {
        var result = RowResult()
        let dates = columnItems(page, bounds: bounds, StatementBank.canara.dateColumn)
        guard let header = dates.first(where: { $0.text.hasPrefix("Txn Date") }) else { return result }
        let anchors = dates.filter {
            $0.y < header.y - 10 && $0.text.range(of: #"^[0-9]{2}-[0-9]{2}-[0-9]{4}"#, options: .regularExpression) != nil
        }
        let narrations = columnItems(page, bounds: bounds, 252..<409).filter {
            $0.text.range(of: #"^[0-9]{2}:[0-9]{2}:[0-9]{2}$"#, options: .regularExpression) == nil
        }
        let debits = columnItems(page, bounds: bounds, 463..<538).filter { isAmount($0.text) }
        let credits = columnItems(page, bounds: bounds, 538..<612).filter { isAmount($0.text) }
        for (number, anchor) in anchors.enumerated() {
            // Cells are aligned to the top, so a row runs down to the next date.
            let floor = number + 1 < anchors.count ? anchors[number + 1].y + 4 : bounds.minY + 30
            var lines: [TextItem] = []
            for item in narrations where item.y <= anchor.y + 4 && item.y > floor {
                if (lines.last?.y ?? anchor.y) - item.y > 26 { break }
                lines.append(item)
            }
            var description = ""
            for line in lines {
                description += (description.isEmpty || description.hasSuffix("-") ? "" : " ") + line.text
            }
            let debit = nearest(debits, to: anchor.y, within: 7)
            let credit = nearest(credits, to: anchor.y, within: 7)
            appendRow(&result, page: index, bounds: bounds, bank: .canara, top: anchor.y + 8,
                      bottom: (lines.last?.y ?? anchor.y) - 8, day: leadingDate(anchor.text),
                      amount: signedAmount(withdrawal: debit.map { amount($0) } ?? 0,
                                           deposit: credit.map { amount($0) } ?? 0),
                      description: description, party: canaraParty(description))
        }
        return result
    }

    static func iciciNarration(_ lines: [String]) -> (String, String) {
        var text = ""
        for piece in lines {
            guard let last = text.last else { text = piece; continue }
            let next = piece.prefix { $0 != " " && $0 != "/" }
            // A lone letter or a lower-case start is the rest of a word cut by the cell edge.
            let joins = "/-@".contains(last) || piece.hasPrefix("/") || next.count == 1 ||
                piece.first?.isLowercase == true
            text += (joins ? "" : " ") + piece
        }
        let parts = fields(text, by: "/")
        var party = text
        switch parts.first?.uppercased() {
        case "UPI" where parts.count >= 4: party = parts[3]
        case "MMT" where parts.count >= 4: party = parts.count >= 6 ? parts[4] : parts[3]
        case "VPS", "IPS": if parts.count >= 3 { party = parts[1] }
        case "BIL", "INF": if parts.count >= 3 { party = parts.last { !$0.isEmpty } ?? text }
        case "CLG": if parts.count >= 2 { party = parts[1] }
        default:
            let dashed = fields(text, by: "-")
            if ["NEFT", "RTGS"].contains(dashed.first?.uppercased() ?? ""), dashed.count >= 3 {
                party = dashed[2]
            } else if let colon = text.range(of: #"^TRFR (TO|FROM):\s*"#, options: .regularExpression) {
                party = String(text[colon.upperBound...])
            }
        }
        return (text, party)
    }

    private static func parseICICIRows(_ page: PDFPage, index: Int, bounds: CGRect) -> RowResult {
        var result = RowResult()
        // Line boxes stretch downwards past the text; their top edge is dependable.
        func items(_ column: Range<CGFloat>) -> [TextItem] {
            columnItems(page, bounds: bounds, column) { $0.maxY - 4 }
        }
        let particulars = items(156..<386)
        guard let header = particulars.first(where: { $0.text.hasPrefix("PARTICULARS") }) else { return result }
        // The closing totals row ends the table.
        let total = (items(20..<72) + items(72..<150) + particulars)
            .filter { $0.y < header.y && $0.text.hasPrefix("TOTAL") }.map(\.y).max() ?? bounds.minY
        let balances = items(520..<592).filter { $0.y < header.y - 5 && $0.y > total + 4 && isAmount($0.text) }
        let narrations = particulars.filter { $0.y < header.y - 5 && $0.y > total + 4 }
        let dates = items(20..<72)
        let deposits = items(386..<440).filter { isAmount($0.text) }
        let withdrawals = items(440..<520).filter { isAmount($0.text) }
        var next = 0
        for anchor in balances {
            // The amount is centred on its cell: the last line mirrors the first about it.
            var lines: [String] = []
            var half: CGFloat = 5
            if next < narrations.count, narrations[next].y >= anchor.y - 3 {
                half = max(5, narrations[next].y - anchor.y + 5)
                while next < narrations.count, narrations[next].y > anchor.y - half + 1.5 {
                    lines.append(narrations[next].text)
                    next += 1
                }
            }
            if lines == ["B/F"] { continue }
            let debit = nearest(withdrawals, to: anchor.y, within: 4)
            let credit = nearest(deposits, to: anchor.y, within: 4)
            let (description, party) = iciciNarration(lines)
            appendRow(&result, page: index, bounds: bounds, bank: .icici, top: anchor.y + half, bottom: anchor.y - half,
                      day: nearest(dates, to: anchor.y, within: 7).flatMap(leadingDate),
                      amount: signedAmount(withdrawal: debit.map { amount($0) } ?? 0,
                                           deposit: credit.map { amount($0) } ?? 0),
                      description: description, party: party)
        }
        return result
    }

    // HDFC cuts long narrations at the cell edge, often inside a word.
    static func hdfcNarration(_ lines: [(text: String, indented: Bool)]) -> String {
        var text = ""
        for line in lines {
            text += (!text.isEmpty && (line.indented || text.hasSuffix(",")) ? " " : "") + line.text
        }
        return text
    }

    static func hdfcParty(_ text: String) -> String {
        let parts = fields(text, by: "-")
        let code = parts.first?.uppercased() ?? ""
        if code == "UPI", parts.count >= 3 { return parts.dropFirst().first { $0.contains("@") } ?? parts[1] }
        if ["NEFT DR", "NEFT CR", "IMPS"].contains(code), parts.count >= 3 { return parts[2] }
        if code == "REV", parts.count >= 4 { return parts[3] }
        if code == "FT", parts.count >= 4 { return parts[3...].joined(separator: "-") }
        if text.hasPrefix("ACH ") {
            let name = text.replacingOccurrences(of: #"^ACH [CD]-\s*|-[0-9]+$"#, with: "", options: .regularExpression)
            return name.isEmpty ? text : name
        }
        if text.hasPrefix("POS ") {
            let name = text.replacingOccurrences(of: #"^POS [0-9X]+ |\s*PO ?S DEB(IT)?$"#, with: "",
                                                 options: .regularExpression)
            return name.isEmpty ? text : name
        }
        let slashed = fields(text, by: "/")
        if slashed.count == 2, slashed[0].range(of: #"^[NP]HDF[0-9]+$"#, options: .regularExpression) != nil {
            return slashed[1]
        }
        return text
    }

    private static func parseHDFCRows(_ page: PDFPage, index: Int, bounds: CGRect) -> RowResult {
        var result = RowResult()
        let dates = columnItems(page, bounds: bounds, StatementBank.hdfc.dateColumn)
        let narrations = columnItems(page, bounds: bounds, 68..<272)
        // Only the first page repeats the column titles; later pages start under the period line.
        guard let header = narrations.first(where: { $0.text == "Narration" }) ??
                columnItems(page, bounds: bounds, 28..<70).first(where: { $0.text.hasPrefix("From") }) else {
            return result
        }
        // The summary below the last row ends the table; so does the page footer.
        let end = narrations.first { $0.text.hasPrefix("STATEMENT SUMMARY") }?.y ?? bounds.minY + 58
        let table = narrations.filter { $0.y < header.y - 8 && $0.y > end + 4 }
        let anchors = dates.filter {
            $0.y < header.y - 8 && $0.text.range(of: #"^[0-9]{2}/[0-9]{2}/[0-9]{2}$"#, options: .regularExpression) != nil
        }
        let withdrawals = columnItems(page, bounds: bounds, 405..<482).filter { isAmount($0.text) }
        let deposits = columnItems(page, bounds: bounds, 482..<560).filter { isAmount($0.text) }
        func piece(_ item: TextItem) -> (text: String, indented: Bool) { (item.text, item.x > 75) }
        if let first = anchors.first {
            result.carried = table.filter { $0.y > first.y + 4 }.map(piece)
        }
        for (number, anchor) in anchors.enumerated() {
            let floor = number + 1 < anchors.count ? anchors[number + 1].y + 4 : end + 4
            let lines = table.filter { $0.y <= anchor.y + 4 && $0.y > floor }
            let description = hdfcNarration(lines.map(piece))
            let debit = nearest(withdrawals, to: anchor.y, within: 4)
            let credit = nearest(deposits, to: anchor.y, within: 4)
            let parts = anchor.text.split(separator: "/")
            appendRow(&result, page: index, bounds: bounds, bank: .hdfc, top: anchor.y + 8,
                      bottom: (lines.last?.y ?? anchor.y) - 8,
                      day: date("\(parts[0])/\(parts[1])/20\(parts[2])", yearFirst: false),
                      amount: signedAmount(withdrawal: debit.map { amount($0) } ?? 0,
                                           deposit: credit.map { amount($0) } ?? 0),
                      description: description, party: hdfcParty(description))
        }
        return result
    }

    private static func parseRBLRows(_ page: PDFPage, index: Int, bounds: CGRect) -> RowResult {
        var result = RowResult()
        let dates = columnItems(page, bounds: bounds, StatementBank.rbl.dateColumn)
        guard let header = dates.first(where: { $0.text == "Value Date" }) else { return result }
        let narrations = columnItems(page, bounds: bounds, 0..<235)
        let withdrawals = columnItems(page, bounds: bounds, 390..<495).filter { isAmount($0.text) }
        let deposits = columnItems(page, bounds: bounds, 495..<600).filter { isAmount($0.text) }
        for anchor in dates where anchor.y < header.y - 10 &&
            anchor.text.range(of: #"^[0-9]{2}/[0-9]{2}/[0-9]{4}$"#, options: .regularExpression) != nil {
            // The date is centred beside a two-line narration.
            let description = narrations.filter { $0.y >= anchor.y - 8 && $0.y <= anchor.y + 14 }
                .map(\.text).joined(separator: " ")
            let debit = nearest(withdrawals, to: anchor.y, within: 8)
            let credit = nearest(deposits, to: anchor.y, within: 8)
            let parts = fields(description, by: "/")
            appendRow(&result, page: index, bounds: bounds, bank: .rbl, top: anchor.y + 17, bottom: anchor.y - 15,
                      day: date(anchor.text, yearFirst: false),
                      amount: signedAmount(withdrawal: debit.map { amount($0) } ?? 0,
                                           deposit: credit.map { amount($0) } ?? 0),
                      description: description,
                      party: parts.first == "UPI" && parts.count >= 4 ? parts[parts.count - 1] : description)
        }
        return result
    }

    /// Header fields that only one bank's export carries. Some of these sit too far into the
    /// text, or behind a logo, for the other banks' heading checks to find them.
    private static func signatureBank(_ text: String) -> StatementBank? {
        let lower = text.lowercased()
        let signatures: [(StatementBank, [String])] = [
            (.bob, ["account statement from", "customer name", "barb0"]),
            (.hdfc, ["account branch", "ifsc: hdfc0"]),
            (.rbl, ["accountholder name", "code: ratn0"]),
        ]
        return signatures.first { $0.1.allSatisfy { lower.contains($0) } }?.0
    }

    /// Pages after the table that carry no transactions.
    private static func isClosingPage(
        _ page: PDFPage, text: String, bounds: CGRect, scale: CGFloat, bank: StatementBank
    ) -> Bool {
        let lower = text.lowercased()
        switch bank {
        case .sbi: return lower.contains("computer generated statement")
        case .icici: return lower.contains("legends for transactions")
        case .bob:
            // Baroda's closing advice page is a picture, so it has to be recognized to be skipped.
            guard lower.isEmpty, let scanned = try? recognizedLines(page, bounds: bounds, scale: scale) else {
                return false
            }
            // Recognition does not keep the spacing reliably.
            let words = scanned.map(\.text).joined().lowercased().filter(\.isLetter)
            return words.contains("bobworld") && words.contains("unknownlinks")
        default: return false
        }
    }

    private static func headerPeriod(_ text: String, bank: StatementBank) -> (String, String)? {
        let pattern: String
        let style: String
        switch bank {
        case .bob:
            pattern = #"Statement from\s+([0-9]{2}-[0-9]{2}-[0-9]{4}) to ([0-9]{2}-[0-9]{2}-[0-9]{4})"#
            style = "dd-MM-yyyy"
        case .canara:
            pattern = #"From ([0-9]{2} [A-Za-z]{3} [0-9]{4}) To ([0-9]{2} [A-Za-z]{3} [0-9]{4})"#
            style = "dd MMM yyyy"
        case .hdfc:
            pattern = #"From\s*:\s*([0-9]{2}/[0-9]{2}/[0-9]{4})\s*To\s*:\s*([0-9]{2}/[0-9]{2}/[0-9]{4})"#
            style = "dd/MM/yyyy"
        case .rbl:
            pattern = #"Period:\s*([0-9]{4}-[0-9]{2}-[0-9]{2}) to ([0-9]{4}-[0-9]{2}-[0-9]{2})"#
            style = "yyyy-MM-dd"
        case .icici:
            pattern = #"for the period\s+([A-Za-z]+ [0-9]{1,2}, [0-9]{4})\s*-\s*([A-Za-z]+ [0-9]{1,2}, [0-9]{4})"#
            style = "MMMM d, yyyy"
        default: return nil
        }
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)),
              let first = Range(match.range(at: 1), in: text),
              let last = Range(match.range(at: 2), in: text) else { return nil }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(secondsFromGMT: 0)
        format.dateFormat = style
        guard let start = format.date(from: String(text[first])),
              let end = format.date(from: String(text[last])) else { return nil }
        format.dateFormat = "yyyy-MM-dd"
        return (format.string(from: start), format.string(from: end))
    }

    private static func parseRows(
        _ lines: [Line], page: Int, bounds: CGRect, scale: CGFloat, bank: StatementBank,
        sourcePage: PDFPage? = nil
    ) -> RowResult {
        let dateColumn = bank.dateColumn
        let cropColumn = bank.cropColumn
        let pageLines: [Line]
        if bank == .axis, let sourcePage {
            pageLines = recoverAxisDates(lines, page: sourcePage, bounds: bounds, scale: scale)
        } else {
            pageLines = lines
        }
        let table = pageLines.filter { $0.y > (bank == .indus ? 26 : 31) }
        let starts = table.indices.filter { index in
            let value = table[index].column(dateColumn.lowerBound, dateColumn.upperBound)
            if date(value, yearFirst: bank == .indus) != nil { return true }
            let compact = value.replacingOccurrences(of: " ", with: "")
            return compact.range(of: #"^(?:[0-9OIl]{1,2}[-./][0-9OIl]{1,2}[-./][0-9OIl]{4}|[0-9OIl]{4}[-./][0-9OIl]{1,2}[-./][0-9OIl]{1,2})$"#,
                                 options: .regularExpression) != nil
        }
        var result = RowResult()
        for (number, start) in starts.enumerated() {
            let line = table[start]
            let end = number + 1 < starts.count ? starts[number + 1] : table.count
            var amountValue: Int? = nil
            let descriptionLines: [String]
            let rowLines: [Line]
            switch bank {
            case .axis:
                // Axis aligns the date with the bottom line of wrapped particulars.
                // Only take text above it inside this row, before the preceding dated row.
                let previous = number > 0 ? starts[number - 1] + 1 : 0
                rowLines = Array(table[previous...start].reversed().prefix { $0.y - line.y < 20 }.reversed())
                descriptionLines = rowLines.map { $0.column(130, 318.5) }.filter { !$0.isEmpty }
            case .indus:
                rowLines = Array(table[start..<end].prefix { line.y - $0.y < 82 })
                descriptionLines = rowLines.map { $0.column(120, 367) }.filter { !$0.isEmpty }
            case .sbi, .bob, .canara, .icici, .hdfc, .rbl:
                // Read from PDF selections before reaching this function.
                return result
            case .saras:
                rowLines = Array(table[start..<end].prefix { line.y - $0.y < 76 })
                amountValue = amount(line.column(sarasAmountColumn.lowerBound, sarasAmountColumn.upperBound))
                descriptionLines = rowLines.dropFirst().map { $0.column(10, 255) }.filter { !$0.isEmpty }
            }

            let sourceGlyphs = rowLines.flatMap(\.glyphs)
            let top = min(bounds.height * scale, (sourceGlyphs.map { $0.box.maxY }.max() ?? line.y) + 2)
            let bottom = max(0, (sourceGlyphs.map { $0.box.minY }.min() ?? line.y) - 2)
            let crop = [bounds.minX + cropColumn.lowerBound / scale, bounds.minY + bottom / scale,
                        (cropColumn.upperBound - cropColumn.lowerBound) / scale, (top - bottom) / scale]
            let day = date(line.column(dateColumn.lowerBound, dateColumn.upperBound), yearFirst: bank == .indus)
            let row = CGRect(x: crop[0], y: crop[1], width: crop[2], height: crop[3])
            if bank == .saras, let sourcePage, day != nil, !row.isEmpty {
                // Even when Vision locates the row, the PDF may contain a clean signed amount.
                let cell = cellRegion(sarasAmountColumn, row: row, bounds: bounds, scale: scale)
                let selected = sourcePage.selection(for: cell)?.string ?? ""
                amountValue = amount(selected) ?? amountValue
            } else if bank == .indus || bank == .axis {
                let recovered = bankAmount(
                    rowLines, source: day == nil ? nil : sourcePage, row: row, bounds: bounds, scale: scale, bank: bank
                )
                amountValue = recovered.value
                result.usedAmountOCR = result.usedAmountOCR || recovered.usedOCR
            }
            guard !descriptionLines.isEmpty, let amountValue, let day else {
                var reasons: [String] = []
                if day == nil { reasons.append("The transaction date is missing or invalid.") }
                if amountValue == nil { reasons.append(amountReviewReason(bank, lines: rowLines, anchor: line)) }
                if descriptionLines.isEmpty { reasons.append("No transaction description was found.") }
                var issue: [String: Any] = [
                    "page": page, "crop": crop, "reason": reasons.joined(separator: " "),
                ]
                issue["day"] = day
                result.issues.append(issue)
                continue
            }
            let (description, extractedParty) = narration(descriptionLines, bank: bank)
            let party = bank == .indus
                ? indusParty(description, amount: amountValue, fallback: extractedParty)
                : extractedParty
            result.rows.append(["day": day, "amount": amountValue, "party": party, "description": description,
                                "page": page, "crop": crop])
        }
        return result
    }
}

private struct DiagnosticsZIP {
    private struct Entry {
        let name: Data
        let crc: UInt32
        let size: UInt32
        let offset: UInt32
    }

    private static let table: [UInt32] = (0..<256).map { index in
        var value = UInt32(index)
        for _ in 0..<8 {
            value = (value >> 1) ^ ((value & 1) == 0 ? 0 : 0xedb88320)
        }
        return value
    }

    private var bytes = Data()
    private var entries: [Entry] = []

    mutating func add(_ name: String, data: Data) {
        // Stored ZIP members use CRC-32 for integrity and need no compression library.
        let path = Data(name.utf8)
        let crc = data.reduce(UInt32.max) { value, byte in
            Self.table[Int((value ^ UInt32(byte)) & 0xff)] ^ (value >> 8)
        } ^ UInt32.max
        let entry = Entry(name: path, crc: crc, size: UInt32(data.count), offset: UInt32(bytes.count))
        entries.append(entry)
        bytes.appendLE(UInt32(0x04034b50))
        Self.appendFileFields(entry, to: &bytes)
        bytes.append(path)
        bytes.append(data)
    }

    func finish() -> Data {
        var output = bytes
        let centralStart = UInt32(output.count)
        for entry in entries {
            output.appendLE(UInt32(0x02014b50))
            output.appendLE(UInt16(20))
            Self.appendFileFields(entry, to: &output)
            output.appendLE(UInt16(0)) // Comment length
            output.appendLE(UInt16(0)) // Disk number
            output.appendLE(UInt16(0)) // Internal attributes
            output.appendLE(UInt32(0)) // External attributes
            output.appendLE(entry.offset)
            output.append(entry.name)
        }
        let centralSize = UInt32(output.count) - centralStart
        output.appendLE(UInt32(0x06054b50))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(0))
        output.appendLE(UInt16(entries.count))
        output.appendLE(UInt16(entries.count))
        output.appendLE(centralSize)
        output.appendLE(centralStart)
        output.appendLE(UInt16(0))
        return output
    }

    private static func appendFileFields(_ entry: Entry, to data: inout Data) {
        data.appendLE(UInt16(20)) // Version needed
        data.appendLE(UInt16(0x800)) // UTF-8 filenames
        data.appendLE(UInt16(0)) // Stored
        data.appendLE(UInt16(0)) // DOS time
        data.appendLE(UInt16(0x21)) // 1980-01-01
        data.appendLE(entry.crc)
        data.appendLE(entry.size)
        data.appendLE(entry.size)
        data.appendLE(UInt16(entry.name.count))
        data.appendLE(UInt16(0)) // Extra field length
    }
}

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }
}

private final class Vault {
    let fm = FileManager.default
    private var lastImportError: [String: Any]?
    var inbox: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    func protect(_ url: URL) throws {
        var target = url
        var resources = URLResourceValues()
        resources.isExcludedFromBackup = true
        try target.setResourceValues(resources)
        try fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }

    func directory() throws -> URL {
        try protect(inbox)
        let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true)
        let root = support.appendingPathComponent("Statements", isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try protect(root)
        return root
    }

    func enabledBanks() throws -> [String]? {
        let path = try directory().appendingPathComponent(".bank-settings.json")
        guard fm.fileExists(atPath: path.path) else { return nil }
        let banks = try JSONDecoder().decode([String].self, from: Data(contentsOf: path))
        return banks.isEmpty ? nil : banks
    }

    func saveEnabledBanks(_ banks: [String]) throws {
        guard !banks.isEmpty, banks.allSatisfy({ StatementBank(rawValue: $0) != nil }) else {
            throw StatementFailure("Choose at least one supported bank.")
        }
        let path = try directory().appendingPathComponent(".bank-settings.json")
        try JSONEncoder().encode(banks).write(to: path, options: [.atomic, .completeFileProtection])
    }

    func list() throws -> [[String: Any]] {
        try fm.contentsOfDirectory(at: directory(), includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { isID($0.lastPathComponent) }
            .map {
                let data = try Data(contentsOf: $0.appendingPathComponent("statement.json"))
                guard var statement = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw StatementFailure("A saved statement could not be read.")
                }
                if statement["bank"] as? String == StatementBank.indus.rawValue,
                   let rows = statement["rows"] as? [[String: Any]] {
                    statement["rows"] = rows.map { original in
                        guard let narration = original["description"] as? String,
                              let amount = original["amount"] as? Int,
                              let party = original["party"] as? String else { return original }
                        var row = original
                        row["party"] = Parser.indusParty(narration, amount: amount, fallback: party)
                        return row
                    }
                }
                return statement
            }
    }

    func isID(_ id: String) -> Bool {
        id.range(of: #"^[a-f0-9]{64}$"#, options: .regularExpression) != nil
    }

    func find(_ id: String) throws -> URL {
        guard isID(id) else { throw StatementFailure("Invalid statement.") }
        return try directory().appendingPathComponent(id, isDirectory: true)
    }

    func readPickedPDF(_ source: URL) throws -> Data {
        let info = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard source.isFileURL, info.isRegularFile == true, info.isSymbolicLink != true else {
            throw StatementFailure("The selected PDF could not be opened.")
        }
        let size = info.fileSize ?? 0
        guard size > 0 && size <= 30 * 1024 * 1024 else {
            throw StatementFailure("Choose a PDF up to 30 MB.")
        }
        return try Data(contentsOf: source)
    }

    func add(_ bytes: Data, name: String, bank: String, password: String?) throws -> [String: Any] {
        do {
            let result = try importStatement(bytes, name: name, bank: bank, password: password)
            lastImportError = nil
            return result
        } catch let locked as PasswordNeeded {
            throw locked
        } catch {
            let reportable = error as NSError
            lastImportError = ["bank": bank, "operation": "import", "errorDomain": reportable.domain,
                               "errorCode": reportable.code]
            if let failure = error as? StatementFailure { lastImportError?["reason"] = failure.errorDescription }
            throw error
        }
    }

    /// Returns the document to read and the bytes to keep. A locked PDF is kept as an unlocked
    /// copy, so that its rows can be shown later without saving the password anywhere.
    private func openPDF(_ bytes: Data, password: String?) throws -> (PDFDocument, Data) {
        let unreadable = StatementFailure("Choose a readable PDF.")
        guard let document = PDFDocument(data: bytes) else { throw unreadable }
        guard document.isLocked else { return (document, bytes) }
        guard let password else { throw PasswordNeeded(wrong: false) }
        guard document.unlock(withPassword: password) else { throw PasswordNeeded(wrong: true) }
        // Saving the unlocked document itself would encrypt it again; copying its pages does not.
        let copy = PDFDocument()
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index)?.copy() as? PDFPage else { throw unreadable }
            copy.insert(page, at: index)
        }
        guard let data = copy.dataRepresentation(), let opened = PDFDocument(data: data),
              !opened.isLocked, opened.pageCount == document.pageCount else { throw unreadable }
        return (opened, data)
    }

    private func importStatement(_ bytes: Data, name: String, bank: String, password: String?) throws -> [String: Any] {
        let id = SHA256.hash(data: bytes).map { String(format: "%02x", Int($0)) }.joined()
        let target = try find(id)
        guard !fm.fileExists(atPath: target.path) else { throw StatementFailure("This PDF is already in your register.") }
        let (document, stored) = try openPDF(bytes, password: password)
        var record = try Parser.parse(document, bank: bank)
        record["diagnosticsParserRevision"] = 3
        record["id"] = id
        record["bank"] = bank
        record["filename"] = name
        let stage = try directory().appendingPathComponent(".import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let pdf = stage.appendingPathComponent("source.pdf")
        let json = stage.appendingPathComponent("statement.json")
        try stored.write(to: pdf, options: [.atomic, .completeFileProtection])
        try JSONSerialization.data(withJSONObject: record).write(to: json, options: [.atomic, .completeFileProtection])
        try fm.moveItem(at: stage, to: target)
        return record
    }

    func refreshReview(_ id: String) throws -> [String: Any] {
        let folder = try find(id)
        let index = folder.appendingPathComponent("statement.json")
        let pdf = folder.appendingPathComponent("source.pdf")
        guard let old = try JSONSerialization.jsonObject(with: Data(contentsOf: index)) as? [String: Any],
              let bank = old["bank"] as? String, let name = old["filename"] as? String,
              let document = PDFDocument(url: pdf), !document.isLocked else {
            throw StatementFailure("The saved statement is unavailable.")
        }
        var record = try Parser.parse(document, bank: bank)
        let previousCount = (old["rows"] as? [[String: Any]])?.count ?? 0
        let rescannedCount = (record["rows"] as? [[String: Any]])?.count ?? 0
        guard rescannedCount >= previousCount else {
            throw StatementFailure("The rescan found \(rescannedCount) transactions. Your saved \(previousCount) transactions are still available.")
        }
        record["diagnosticsParserRevision"] = 3
        record["id"] = id
        record["bank"] = bank
        record["filename"] = name
        try JSONSerialization.data(withJSONObject: record).write(to: index, options: [.atomic, .completeFileProtection])
        return record
    }

    func exportDiagnostics(id: String?, includeCrops: Bool) throws -> String {
        var report: [String: Any] = [
            "reportVersion": 1,
            "appVersion": Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
            "appBuild": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "",
            "diagnosticsParserRevision": 3,
            "iosVersion": ProcessInfo.processInfo.operatingSystemVersionString,
        ]
        var archive = DiagnosticsZIP()
        if let id {
            let folder = try find(id)
            let manifest = try Data(contentsOf: folder.appendingPathComponent("statement.json"))
            guard let record = try JSONSerialization.jsonObject(with: manifest) as? [String: Any],
                  let bank = record["bank"] as? String,
                  let layout = StatementBank(rawValue: bank),
                  let document = PDFDocument(url: folder.appendingPathComponent("source.pdf")) else {
                throw StatementFailure("The saved PDF or its review details are unavailable.")
            }
            let items = record["reviewItems"] as? [[String: Any]] ?? []
            report["statement"] = [
                "bank": bank, "pageCount": document.pageCount,
                "parsedRows": (record["rows"] as? [[String: Any]])?.count ?? 0,
                "unreadableRows": record["skipped"] as? Int ?? 0,
                "unreadablePages": record["unreadablePages"] as? Int ?? 0,
                "ocrPages": record["ocrPages"] as? Int ?? 0,
                "savedParserRevision": record["diagnosticsParserRevision"] as? Int ?? 0,
            ]
            report["includesRequestedCrops"] = includeCrops
            var imageBytes = 0
            var pages: [Int: [Line]] = [:]
            var details: [[String: Any]] = []
            for (index, item) in items.enumerated() {
                guard let pageIndex = item["page"] as? Int else { continue }
                let rect = item["crop"] as? [Double] ?? []
                var detail: [String: Any] = [
                    "page": pageIndex + 1,
                    "reason": item["reason"] as? String ?? "Unreadable entry",
                ]
                if let page = document.page(at: pageIndex) {
                    let bounds = page.bounds(for: .cropBox)
                    detail["pageSizePoints"] = [bounds.width, bounds.height]
                    detail["rotation"] = page.rotation
                    if !bounds.isEmpty && !bounds.isInfinite && page.rotation == 0 {
                        let scale = layout.width / bounds.width
                        if pages[pageIndex] == nil {
                            pages[pageIndex] = Parser.lines(page, bounds: bounds, scale: scale)
                        }
                        let lines = pages[pageIndex] ?? []
                        detail["selectableTextLineCount"] = lines.count
                        if rect.count == 4 {
                            detail["rowBoundsPoints"] = rect
                            detail["amountTextPatterns"] = amountPatterns(
                                layout, lines: lines, page: page, bounds: bounds, rect: rect, scale: scale
                            )
                        }
                    }
                }
                if includeCrops && rect.count == 4 {
                    // Whole pages may contain account information outside the flagged transaction.
                    if imageBytes < 24 * 1024 * 1024, index < 500,
                       let image = try? crop(id, index: pageIndex, rect: rect),
                       imageBytes + image.count <= 24 * 1024 * 1024 {
                        let name = "row-crops/page-\(pageIndex + 1)-item-\(index + 1).png"
                        archive.add(name, data: image)
                        detail["image"] = name
                        imageBytes += image.count
                    } else {
                        detail["imageOmitted"] = "Crop unavailable or export image limit reached."
                    }
                }
                details.append(detail)
            }
            report["reviewItems"] = details
        } else {
            guard let lastImportError else { throw StatementFailure("There is no recent import error to export.") }
            report["importError"] = lastImportError
        }
        let info = """
        Smart Statement diagnostics
        report.json lists review reasons, PDF geometry, and masked amount text.
        9 stands for a digit, x stands for a letter, and ? stands for another character.
        If row-crops is present, it contains original transaction images. Review these before sharing.
        """
        archive.add("README.txt", data: Data(info.utf8))
        archive.add("report.json", data: try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]))
        _ = try directory()
        let destination = inbox.appendingPathComponent("Diagnostics", isDirectory: true)
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        try protect(destination)
        let name = "SmartStatement-Diagnostics-\(UUID().uuidString.lowercased()).zip"
        try archive.finish().write(to: destination.appendingPathComponent(name), options: [.atomic, .completeFileProtection])
        return name
    }

    private func amountPatterns(
        _ bank: StatementBank, lines: [Line], page: PDFPage, bounds: CGRect, rect: [Double], scale: CGFloat
    ) -> [[String: Any]] {
        let columns: [(String, Range<CGFloat>)]
        switch bank {
        case .saras: columns = [("amount", Parser.sarasAmountColumn)]
        case .indus: columns = [("withdrawal", 528..<621), ("deposit", 621..<713)]
        case .axis: columns = [("debit", 318.5..<381.3), ("credit", 381.3..<444.1)]
        case .sbi: columns = [("debit", 377..<437.5), ("credit", 437.5..<508)]
        case .bob: columns = [("debit", 363..<429), ("credit", 429..<495)]
        case .canara: columns = [("debit", 463..<538), ("credit", 538..<612)]
        case .icici: columns = [("debit", 440..<520), ("credit", 386..<440)]
        case .hdfc: columns = [("debit", 405..<482), ("credit", 482..<560)]
        case .rbl: columns = [("debit", 390..<495), ("credit", 495..<600)]
        }
        let bottom = (rect[1] - bounds.minY) * scale
        let top = bottom + rect[3] * scale
        return columns.map { name, range in
            let glyphText = lines.filter { (bottom...top).contains($0.y) }
                .map { $0.column(range.lowerBound, range.upperBound) }.filter { !$0.isEmpty }
            let row = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
            let cell = Parser.cellRegion(range, row: row, bounds: bounds, scale: scale)
            return [
                "column": name, "glyphText": glyphText.map(maskAmount),
                "regionText": maskAmount(page.selection(for: cell)?.string ?? ""),
            ]
        }
    }

    private func maskAmount(_ text: String) -> String {
        String(text.prefix(160).map { character in
            if character.isNumber { return "9" }
            if character.isLetter { return "x" }
            if " .,+-–—−₹()\n".contains(character) { return character }
            return character.isWhitespace ? " " : "?"
        })
    }

    func crop(_ id: String, index: Int, rect: [Double]) throws -> Data {
        guard (rect.isEmpty || rect.count == 4), rect.allSatisfy(\.isFinite),
              let document = try PDFDocument(url: find(id).appendingPathComponent("source.pdf")),
              let page = document.page(at: index) else {
            throw StatementFailure("The original transaction is unavailable.")
        }
        if rect.isEmpty, let image = page.thumbnail(of: CGSize(width: 1600, height: 2000), for: .cropBox).pngData() {
            return image
        }
        guard rect.count == 4 else { throw StatementFailure("The page could not be rendered.") }
        let clip = CGRect(x: rect[0], y: rect[1], width: rect[2], height: rect[3])
            .intersection(page.bounds(for: .cropBox))
        guard !clip.isEmpty else { throw StatementFailure("The source row has no visible area.") }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: clip.size, format: format)
        let image = renderer.image { rendering in
            let context = rendering.cgContext
            context.setFillColor(UIColor.white.cgColor)
            context.fill(CGRect(origin: .zero, size: clip.size))
            context.translateBy(x: -clip.minX, y: clip.maxY)
            context.scaleBy(x: 1, y: -1)
            if let pageRef = page.pageRef { context.drawPDFPage(pageRef) }
        }
        guard let data = image.pngData() else { throw StatementFailure("The source row could not be rendered.") }
        return data
    }
}

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate, UIDocumentPickerDelegate {
    private let queue = DispatchQueue(label: "smartstatement.local")
    private let vault = Vault()
    private var channel: FlutterMethodChannel?
    private var pendingImport: (bank: String, reply: FlutterResult)?
    /// A picked PDF waiting for its password. Held in memory only, and only used on `queue`.
    private var lockedImport: (bytes: Data, name: String, bank: String)?

    func didInitializeImplicitFlutterEngine(_ bridge: FlutterImplicitEngineBridge) {
        GeneratedPluginRegistrant.register(with: bridge.pluginRegistry)
        let channel = FlutterMethodChannel(name: "smartstatement/local", binaryMessenger: bridge.applicationRegistrar.messenger())
        self.channel = channel
        channel.setMethodCallHandler { [weak self] call, result in
            guard let self else { result(FlutterMethodNotImplemented); return }
            if call.method == "print" {
                self.printRows(call.arguments, result)
                return
            }
            let args = call.arguments as? [String: Any] ?? [:]
            if call.method == "pickAndAdd" {
                self.pickPDF(bank: args["bank"] as? String, reply: result)
                return
            }
            if call.method == "unlockAndAdd" {
                self.unlock(password: args["password"] as? String ?? "", reply: result)
                return
            }
            self.queue.async {
                do {
                    let value: Any?
                    switch call.method {
                    case "list": value = try self.vault.list()
                    case "cancelUnlock":
                        self.lockedImport = nil
                        value = nil
                    case "enabledBanks": value = try self.vault.enabledBanks()
                    case "saveEnabledBanks":
                        try self.vault.saveEnabledBanks(call.arguments as? [String] ?? [])
                        value = nil
                    case "remove":
                        try self.vault.fm.removeItem(at: self.vault.find(args["id"] as? String ?? ""))
                        value = nil
                    case "refreshReview":
                        value = try self.vault.refreshReview(args["id"] as? String ?? "")
                    case "exportDiagnostics":
                        value = try self.vault.exportDiagnostics(
                            id: args["id"] as? String, includeCrops: args["includeCrops"] as? Bool ?? false
                        )
                    case "crop":
                        let data = try self.vault.crop(args["id"] as? String ?? "",
                            index: args["page"] as? Int ?? -1, rect: args["crop"] as? [Double] ?? [])
                        value = FlutterStandardTypedData(bytes: data)
                    default: value = FlutterMethodNotImplemented
                    }
                    DispatchQueue.main.async { result(value) }
                } catch {
                    DispatchQueue.main.async {
                        result(FlutterError(code: "local", message: error.localizedDescription, details: nil))
                    }
                }
            }
        }
    }

    private func pickPDF(bank: String?, reply: @escaping FlutterResult) {
        guard let bank, StatementBank(rawValue: bank) != nil, pendingImport == nil,
              let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .filter({ $0.activationState == .foregroundActive }).flatMap(\.windows)
                .first(where: { $0.isKeyWindow })?.rootViewController else {
            reply(FlutterError(code: "picker", message: "Could not open Files.", details: nil))
            return
        }
        var presenter = root
        while let presented = presenter.presentedViewController { presenter = presented }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: true)
        picker.modalPresentationStyle = .fullScreen
        picker.allowsMultipleSelection = false
        picker.delegate = self
        pendingImport = (bank, reply)
        presenter.present(picker, animated: true)
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finishImport(nil)
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard let bank = pendingImport?.bank, let url = urls.first else {
            finishImport(nil)
            return
        }
        queue.async {
            defer { try? self.vault.fm.removeItem(at: url) }
            do {
                let bytes = try self.vault.readPickedPDF(url)
                self.importPDF(bytes, name: url.lastPathComponent, bank: bank, password: nil)
            } catch {
                self.failImport(error)
            }
        }
    }

    private func unlock(password: String, reply: @escaping FlutterResult) {
        guard pendingImport == nil else {
            reply(FlutterError(code: "picker", message: "Another import is in progress.", details: nil))
            return
        }
        pendingImport = ("", reply)
        queue.async {
            guard let locked = self.lockedImport else {
                self.failImport(StatementFailure("Choose the PDF again."))
                return
            }
            self.importPDF(locked.bytes, name: locked.name, bank: locked.bank, password: password)
        }
    }

    private func importPDF(_ bytes: Data, name: String, bank: String, password: String?) {
        do {
            let statement = try vault.add(bytes, name: name, bank: bank, password: password)
            lockedImport = nil
            DispatchQueue.main.async { self.finishImport(statement) }
        } catch let needed as PasswordNeeded {
            lockedImport = (bytes, name, bank)
            DispatchQueue.main.async {
                self.finishImport(FlutterError(code: needed.wrong ? "wrongPassword" : "password",
                                               message: "This PDF is password protected.", details: nil))
            }
        } catch {
            lockedImport = nil
            failImport(error)
        }
    }

    private func failImport(_ error: Error) {
        DispatchQueue.main.async {
            self.finishImport(FlutterError(code: "import", message: error.localizedDescription, details: nil))
        }
    }

    private func finishImport(_ value: Any?) {
        let reply = pendingImport?.reply
        pendingImport = nil
        reply?(value)
    }

    private func printRows(_ arguments: Any?, _ result: @escaping FlutterResult) {
        guard let rows = arguments as? [[String]], !rows.isEmpty,
              UIPrintInteractionController.isPrintingAvailable else {
            result(FlutterError(code: "print", message: "Printing is unavailable.", details: nil))
            return
        }
        func escape(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
        let entries = rows.map { row in
            "<tr>" + row.map { "<td>\(escape($0))</td>" }.joined() + "</tr>"
        }.joined()
        let html = """
        <html><head><meta charset="utf-8"><style>
        body{font:12pt -apple-system,sans-serif;color:#182a27}
        h1{font-size:20pt} table{width:100%;border-collapse:collapse}
        thead{display:table-header-group} tr{break-inside:avoid}
        td,th{text-align:left;padding:7pt 4pt;border-bottom:1px solid #ddd}
        td:last-child,th:last-child{text-align:right;white-space:nowrap}
        </style></head><body><h1>Transaction register</h1><p>\(rows.count) transactions</p>
        <table><thead><tr><th>Date</th><th>Bank</th><th>Party</th><th>Amount</th></tr></thead>
        <tbody>\(entries)</tbody></table></body></html>
        """
        let printer = UIPrintInteractionController.shared
        let info = UIPrintInfo(dictionary: nil)
        info.jobName = "Smart Statement Register"
        info.outputType = .general
        printer.printInfo = info
        printer.printFormatter = UIMarkupTextPrintFormatter(markupText: html)
        let completion: UIPrintInteractionController.CompletionHandler = { _, completed, error in
            if let error {
                result(FlutterError(code: "print", message: error.localizedDescription, details: nil))
            } else { result(completed) }
        }
        let presented: Bool
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        if UIDevice.current.userInterfaceIdiom == .pad, let window {
            presented = printer.present(from: CGRect(x: window.bounds.midX, y: window.bounds.midY, width: 1, height: 1),
                                        in: window, animated: true, completionHandler: completion)
        } else {
            presented = printer.present(animated: true, completionHandler: completion)
        }
        if !presented {
            result(FlutterError(code: "print", message: "The print panel could not open.", details: nil))
        }
    }
}
