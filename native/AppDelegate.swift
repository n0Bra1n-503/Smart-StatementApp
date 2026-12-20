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
        guard value.range(of: #"^[+-]?[0-9]{1,13}(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil else {
            return nil
        }
        let parts = value.split(separator: ".")
        let whole = Int(parts[0]) ?? 0
        let fraction = parts.count == 2 ? (Int(parts[1]) ?? 0) * (parts[1].count == 1 ? 10 : 1) : 0
        return whole * 100 + (value.hasPrefix("-") ? -fraction : fraction)
    }

    static func narration(_ raw: [String], indus: Bool) -> (String, String) {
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
        if indus, let code = parts.first?.uppercased() {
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

    static func parse(_ document: PDFDocument, bank: String) throws -> [String: Any] {
        let indus = bank == "indus"
        var rows: [[String: Any]] = []
        var skipped = 0
        var from: String?
        var to: String?
        var ocrPages = 0
        var unreadablePages = 0
        for index in 0..<document.pageCount {
            guard let page = document.page(at: index) else {
                unreadablePages += 1
                continue
            }
            let bounds = page.bounds(for: .cropBox)
            guard page.rotation == 0, !bounds.isEmpty, !bounds.isInfinite else {
                unreadablePages += 1
                continue
            }
            let scale: CGFloat = (indus ? 842 : 782) / bounds.width
            let nativeLines = lines(page, bounds: bounds, scale: scale)
            if index == 0 && wrongBank(nativeLines, indus: indus) {
                throw StatementFailure("This PDF appears to be from the other bank. Use that bank’s Add button.")
            }
            var pageLines = nativeLines
            var pageRows = parseRows(pageLines, page: index, bounds: bounds, scale: scale, indus: indus)
            if pageRows.rows.isEmpty {
                if let scanned = try? recognizedLines(page, bounds: bounds, scale: scale) {
                    if index == 0 && wrongBank(scanned, indus: indus) {
                        throw StatementFailure("This PDF appears to be from the other bank. Use that bank’s Add button.")
                    }
                    let scannedRows = parseRows(scanned, page: index, bounds: bounds, scale: scale, indus: indus)
                    if !scannedRows.rows.isEmpty {
                        ocrPages += 1
                        pageLines = scanned
                        pageRows = scannedRows
                    }
                }
            }
            if pageRows.rows.isEmpty { unreadablePages += 1 }
            rows.append(contentsOf: pageRows.rows)
            skipped += pageRows.skipped
            for line in pageLines {
                let text = line.text
                if indus, let colon = text.firstIndex(of: ":"), text.lowercased().contains("period") {
                    let parts = text[text.index(after: colon)...].components(separatedBy: " - ")
                    if parts.count == 2 {
                        let format = DateFormatter()
                        format.locale = Locale(identifier: "en_US_POSIX")
                        format.timeZone = TimeZone(secondsFromGMT: 0)
                        format.dateFormat = "d MMMM yyyy"
                        let dates = parts.compactMap { format.date(from: $0.trimmingCharacters(in: .whitespaces)) }
                        format.dateFormat = "yyyy-MM-dd"
                        if dates.count == 2 { from = format.string(from: dates[0]); to = format.string(from: dates[1]) }
                    }
                } else if !indus, text.lowercased().contains("date from"), text.lowercased().contains("date to") {
                    from = date(line.column(200, 315), yearFirst: false)
                    to = date(line.column(582, 685), yearFirst: false)
                }
            }
        }
        guard !rows.isEmpty else {
            let label = indus ? "IndusInd" : "Saraswat"
            throw StatementFailure("No dated transactions with readable amounts were found for \(label). Check that you selected the right bank. This export may use a different layout.")
        }
        let dates = rows.compactMap { $0["day"] as? String }.sorted()
        return ["rows": rows, "from": from ?? dates.first!, "to": to ?? dates.last!,
                "periodFromHeader": from != nil && to != nil, "skipped": skipped,
                "ocrPages": ocrPages, "unreadablePages": unreadablePages]
    }

    private static func wrongBank(_ lines: [Line], indus: Bool) -> Bool {
        let heading = lines.prefix {
            date($0.column(0, 124), yearFirst: true) == nil
        }
        let body = heading.map(\.text).joined(separator: " ").lowercased()
        if body.contains("saraswat") && body.contains("indusind") { return false }
        return indus ? body.contains("saraswat bank") : body.contains("indusind bank")
    }

    private static func parseRows(_ lines: [Line], page: Int, bounds: CGRect, scale: CGFloat, indus: Bool)
        -> (rows: [[String: Any]], skipped: Int) {
        let dateRight: CGFloat = indus ? 120 : 124
        let table = lines.filter { $0.y > (indus ? 26 : 31) }
        let starts = table.indices.filter {
            date(table[$0].column(0, dateRight), yearFirst: indus) != nil
        }
        var rows: [[String: Any]] = []
        var skipped = 0
        for (number, start) in starts.enumerated() {
            let line = table[start]
            let end = number + 1 < starts.count ? starts[number + 1] : table.count
            let amountValue: Int?
            let descriptionLines: [String]
            let rowLines = table[start..<end].prefix { line.y - $0.y < (indus ? 82 : 76) }
            if indus {
                let debit = amount(line.column(528, 621))
                let credit = amount(line.column(621, 713))
                let withdrawal = line.column(528, 621)
                let deposit = line.column(621, 713)
                let blank: Set<String> = ["", "-", "–"]
                let valid = (debit != nil || blank.contains(withdrawal)) &&
                    (credit != nil || blank.contains(deposit)) &&
                    (debit ?? 0) >= 0 && (credit ?? 0) >= 0
                amountValue = valid && ((debit ?? 0) > 0) != ((credit ?? 0) > 0) ?
                    (credit ?? 0) - (debit ?? 0) : nil
                descriptionLines = rowLines.map { $0.column(120, 367) }.filter { !$0.isEmpty }
            } else {
                amountValue = amount(line.column(360, 530))
                descriptionLines = rowLines.dropFirst().map { $0.column(10, 255) }.filter { !$0.isEmpty }
            }
            guard !descriptionLines.isEmpty, let amountValue, let day = date(line.column(0, dateRight), yearFirst: indus) else {
                skipped += 1
                continue
            }
            let (description, party) = narration(descriptionLines, indus: indus)
            let sourceGlyphs = rowLines.flatMap(\.glyphs)
            let top = min(bounds.height * scale, (line.glyphs.map { $0.box.maxY }.max() ?? line.y) + 3)
            let bottom = max(0, (sourceGlyphs.map { $0.box.minY }.min() ?? line.y) - 3)
            let left: CGFloat = indus ? 36 : 10
            let right: CGFloat = indus ? 713 : 530
            rows.append(["day": day, "amount": amountValue, "party": party, "description": description,
                         "page": page, "crop": [bounds.minX + left / scale, bounds.minY + bottom / scale,
                                                  (right - left) / scale, (top - bottom) / scale]])
        }
        return (rows, skipped)
    }
}

private final class Vault {
    let fm = FileManager.default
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
        let supported: Set<String> = ["saras", "indus"]
        guard !banks.isEmpty, banks.allSatisfy({ supported.contains($0) }) else {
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
                guard let statement = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    throw StatementFailure("A saved statement could not be read.")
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

    private func readLocalPDF(_ source: URL) throws -> Data {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        // Check the location before coordination so a cloud selection never
        // triggers a provider download from this app.
        try requireLocalLocation(source)
        var coordinationError: NSError?
        var read: Result<Data, Error>?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinationError) { url in
            read = Result {
                try self.requireLocalLocation(url)
                let info = try url.resourceValues(forKeys: [
                    .isRegularFileKey, .isSymbolicLinkKey, .isUbiquitousItemKey, .fileSizeKey,
                ])
                guard info.isRegularFile == true, info.isSymbolicLink != true, info.isUbiquitousItem != true else {
                    throw StatementFailure("Choose a PDF saved under On My iPhone in Files.")
                }
                let size = info.fileSize ?? 0
                guard size > 0 && size <= 30 * 1024 * 1024 else {
                    throw StatementFailure("Choose a PDF up to 30 MB.")
                }
                return try Data(contentsOf: url)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let read else { throw StatementFailure("The selected PDF could not be opened.") }
        return try read.get()
    }

    private func requireLocalLocation(_ url: URL) throws {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        let localContainer = #"/Containers/(Data/Application/[A-Fa-f0-9-]+/Documents|Shared/AppGroup/[A-Fa-f0-9-]+/File Provider Storage)/"#
        guard url.isFileURL, path.range(of: localContainer, options: .regularExpression) != nil else {
            throw StatementFailure("Choose a PDF under On My iPhone in Files to import offline.")
        }
    }

    func add(_ source: URL, bank: String) throws -> [String: Any] {
        let bytes = try readLocalPDF(source)
        let id = SHA256.hash(data: bytes).map { String(format: "%02x", Int($0)) }.joined()
        let target = try find(id)
        guard !fm.fileExists(atPath: target.path) else { throw StatementFailure("This PDF is already in your register.") }
        guard let document = PDFDocument(data: bytes), !document.isLocked else {
            throw StatementFailure("Choose a readable PDF without password protection.")
        }
        var record = try Parser.parse(document, bank: bank)
        record["id"] = id
        record["bank"] = bank
        record["filename"] = source.lastPathComponent
        let stage = try directory().appendingPathComponent(".import-" + UUID().uuidString, isDirectory: true)
        try fm.createDirectory(at: stage, withIntermediateDirectories: false)
        defer { try? fm.removeItem(at: stage) }
        let pdf = stage.appendingPathComponent("source.pdf")
        let json = stage.appendingPathComponent("statement.json")
        try bytes.write(to: pdf, options: [.atomic, .completeFileProtection])
        try JSONSerialization.data(withJSONObject: record).write(to: json, options: [.atomic, .completeFileProtection])
        try fm.moveItem(at: stage, to: target)
        return record
    }

    func crop(_ id: String, index: Int, rect: [Double]) throws -> Data {
        guard rect.count == 4, rect.allSatisfy(\.isFinite),
              let document = try PDFDocument(url: find(id).appendingPathComponent("source.pdf")),
              let page = document.page(at: index) else {
            throw StatementFailure("The original transaction is unavailable.")
        }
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
            self.queue.async {
                do {
                    let value: Any?
                    switch call.method {
                    case "list": value = try self.vault.list()
                    case "enabledBanks": value = try self.vault.enabledBanks()
                    case "saveEnabledBanks":
                        try self.vault.saveEnabledBanks(call.arguments as? [String] ?? [])
                        value = nil
                    case "remove":
                        try self.vault.fm.removeItem(at: self.vault.find(args["id"] as? String ?? ""))
                        value = nil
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
        guard let bank, ["saras", "indus"].contains(bank), pendingImport == nil,
              let root = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
                .filter({ $0.activationState == .foregroundActive }).flatMap(\.windows)
                .first(where: { $0.isKeyWindow })?.rootViewController else {
            reply(FlutterError(code: "picker", message: "Could not open Files.", details: nil))
            return
        }
        var presenter = root
        while let presented = presenter.presentedViewController { presenter = presented }
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.pdf], asCopy: false)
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
            do {
                let statement = try self.vault.add(url, bank: bank)
                DispatchQueue.main.async { self.finishImport(statement) }
            } catch {
                DispatchQueue.main.async {
                    self.finishImport(FlutterError(code: "import", message: error.localizedDescription, details: nil))
                }
            }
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
