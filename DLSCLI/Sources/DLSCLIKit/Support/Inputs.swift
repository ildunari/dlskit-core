import ArgumentParser
import DLSWorkspace
import Foundation

/// The JSON `dlskit` prints for records and reads back, so commands chain:
///
///     { "kind": "dlskit.records", "version": 1, "generator": "dlskit 0.1.0",
///       "records": [ DLSMeasurement, … ] }
///
/// Each record is DLSWorkspace's `DLSMeasurement` as its `Codable` conformance
/// writes it, so a record read back is the record that was written.
struct RecordsDocument: Codable, Sendable {
    static let kindName = "dlskit.records"
    static let currentVersion = 1

    var kind: String = RecordsDocument.kindName
    var version: Int = RecordsDocument.currentVersion
    var generator: String = "dlskit \(DLSKitCommand.version)"
    var records: [DLSMeasurement]

    init(records: [DLSMeasurement]) {
        self.records = records
    }
}

/// The records a command works on: every record it read, and the ones selected.
struct LoadedRecords {
    var all: [DLSMeasurement]
    var selected: [DLSMeasurement]

    /// The 1-based position of a record in the input, as `info` lists it.
    func index(of id: DLSMeasurement.ID) -> Int? {
        all.firstIndex { $0.id == id }.map { $0 + 1 }
    }
}

/// Input files and the record selection, shared by every command that reads records.
struct InputOptions: ParsableArguments {
    @Argument(help: ArgumentHelp(
        "Zetasizer .dts files, ZS XPLORER .zmes files, Malvern text exports, folders of them, or records JSON from another dlskit command. `-` (the default) reads standard input.",
        valueName: "file"
    ))
    var inputs: [String] = []

    @Option(name: .customLong("record"), help: ArgumentHelp(
        "Use only this record (repeatable): its label (REC3, \"Record 2\"), FILE:LABEL when several files are read, its id, or its name.",
        valueName: "label"
    ))
    var records: [String] = []

    @Option(name: .customLong("index"), help: ArgumentHelp("Use only the record at this 1-based position, as `dlskit info` numbers them (repeatable).", valueName: "n"))
    var indices: [Int] = []

    @Option(help: ArgumentHelp("Use only records whose name, file, label, type or comment contain every word of this text.", valueName: "text"))
    var match: String?

    @Flag(help: "Leave out averages and re-analyses (including records edited in the Zetasizer software).")
    var measuredOnly = false

    /// Folder contents read by extension; single files are read by content.
    static let folderExtensions: Set<String> = ["dts", "zmes", "txt", "csv", "tsv", "json"]

    func load(in context: CLIContext) throws -> LoadedRecords {
        var all: [DLSMeasurement] = []
        // A records JSON given twice brings its record IDs twice. Each document's
        // repeated IDs are replaced, along with that document's references to them
        // (re-analysis originals, average sources), so commands can tell the copies
        // apart and each copy keeps its own links (`review` marks the second copy
        // as duplicates).
        var seen = Set<DLSMeasurement.ID>()
        func add(_ document: [DLSMeasurement]) {
            all += Self.renumbered(document, avoiding: &seen)
        }
        for path in inputs.isEmpty ? ["-"] : inputs {
            if path == "-" {
                let data = context.standardInput()
                guard !data.isEmpty else {
                    throw CLIError("No input. Give .dts files, Malvern text exports or records JSON, or pipe records JSON in.")
                }
                add(try Self.records(from: data, fileName: "stdin"))
                continue
            }
            let url = context.url(for: path)
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
                throw CLIError("\(path) does not exist.")
            }
            if isDirectory.boolValue {
                try folder(url, path: path, in: context).forEach(add)
            } else {
                add(try Self.records(from: Self.read(url, path: path), fileName: url.lastPathComponent))
            }
        }
        return LoadedRecords(all: all, selected: try select(all))
    }

    /// `document` with every ID already in `seen` replaced by a new one, inside
    /// the document too, so its re-analyses and averages still point at its own records.
    static func renumbered(_ document: [DLSMeasurement], avoiding seen: inout Set<DLSMeasurement.ID>) -> [DLSMeasurement] {
        var map: [DLSMeasurement.ID: DLSMeasurement.ID] = [:]
        for m in document where seen.contains(m.id) { map[m.id] = UUID() }
        var result = document
        if !map.isEmpty {
            for index in result.indices {
                result[index].id = map[result[index].id] ?? result[index].id
                if let original = result[index].reanalysis?.originalID, let new = map[original] {
                    result[index].reanalysis?.originalID = new
                }
                if case .average(let sources) = result[index].origin {
                    result[index].origin = .average(of: sources.map { map[$0] ?? $0 })
                }
            }
        }
        seen.formUnion(result.map(\.id))
        return result
    }

    /// The records of each readable file in the folder, one array per file.
    private func folder(_ url: URL, path: String, in context: CLIContext) throws -> [[DLSMeasurement]] {
        let files = (FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants])?
            .compactMap { $0 as? URL } ?? [])
            .filter { Self.folderExtensions.contains($0.pathExtension.lowercased()) }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.path < $1.path }
        var found: [[DLSMeasurement]] = []
        for file in files {
            do {
                found.append(try Self.records(from: Self.read(file, path: file.path), fileName: file.lastPathComponent))
            } catch {
                context.warn("skipped \(file.lastPathComponent): \(ErrorMessages.describe(error))")
            }
        }
        guard found.contains(where: { !$0.isEmpty }) else { throw CLIError("\(path) holds no .dts file, Malvern text export or records JSON.") }
        return found
    }

    static func read(_ url: URL, path: String) throws -> Data {
        do {
            return try Data(contentsOf: url)
        } catch {
            throw CLIError("\(path) could not be read (\(ErrorMessages.text(error))).")
        }
    }

    /// Records JSON when the bytes are a JSON object, otherwise the app's importers
    /// (`MeasurementImport`), which pick the reader from the content.
    static func records(from data: Data, fileName: String) throws -> [DLSMeasurement] {
        let first = data.first { ![0x20, 0x09, 0x0A, 0x0D, 0xEF, 0xBB, 0xBF].contains($0) }
        if first == UInt8(ascii: "{") {
            struct Header: Decodable {
                var kind: String?
                var version: Int?
                var format: String?
            }
            let header: Header
            do {
                header = try JSONOutput.decoder().decode(Header.self, from: data)
            } catch {
                throw CLIError("\(fileName) is JSON but not a dlskit records document (\(error)).")
            }
            if let format = header.format, format == ProjectFile.formatName, header.kind == nil {
                throw CLIError("\(fileName) is a DLSKit project file (\(format)), not a dlskit records document. Export records JSON or pass the source measurement files instead.")
            }
            guard let kind = header.kind else {
                throw CLIError("\(fileName) is JSON but not a dlskit records document (missing \"kind\").")
            }
            guard kind == RecordsDocument.kindName else {
                throw CLIError("\(fileName) is a \"\(kind)\" document, not dlskit records.")
            }
            guard let version = header.version, version >= 1 else {
                throw CLIError("\(fileName) has an unsupported records version (\(header.version.map(String.init) ?? "missing")).")
            }
            guard version <= RecordsDocument.currentVersion else {
                throw CLIError("\(fileName) is records version \(version); this dlskit reads version \(RecordsDocument.currentVersion).")
            }
            let document: RecordsDocument
            do {
                document = try JSONOutput.decoder().decode(RecordsDocument.self, from: data)
            } catch {
                throw CLIError("\(fileName) is JSON but not a valid dlskit records document (\(error)).")
            }
            return document.records
        }
        return try MeasurementImport.measurements(from: data, fileName: fileName)
    }

    func select(_ all: [DLSMeasurement]) throws -> [DLSMeasurement] {
        var chosen = all
        if !records.isEmpty || !indices.isEmpty {
            var wanted = Set<DLSMeasurement.ID>()
            for index in indices {
                guard all.indices.contains(index - 1) else {
                    throw CLIError("--index \(index) is out of range: the input has \(all.count) record\(all.count == 1 ? "" : "s").")
                }
                wanted.insert(all[index - 1].id)
            }
            for label in records {
                let matches = all.filter { Self.matches($0, label: label) }
                guard !matches.isEmpty else { throw CLIError("No record matches --record \(label).") }
                wanted.formUnion(matches.map(\.id))
            }
            chosen = all.filter { wanted.contains($0.id) }
        }
        if let match {
            let visible = Set(Workspace(measurements: chosen).filtered(by: match).map(\.id))
            chosen = chosen.filter { visible.contains($0.id) }
        }
        if measuredOnly {
            chosen = chosen.filter { !$0.origin.isAverage && $0.reanalysis == nil }
        }
        guard !chosen.isEmpty else { throw CLIError("No records match the selection.") }
        return chosen
    }

    static func matches(_ m: DLSMeasurement, label: String) -> Bool {
        func same(_ a: String, _ b: String) -> Bool { a.caseInsensitiveCompare(b) == .orderedSame }
        if same(m.source.record, label) || same(m.id.uuidString, label) || m.displayName == label || m.sampleName == label {
            return true
        }
        if let colon = label.lastIndex(of: ":") {
            let file = String(label[..<colon]), record = String(label[label.index(after: colon)...])
            return same(m.source.fileName, file) && same(m.source.record, record)
        }
        return false
    }
}
