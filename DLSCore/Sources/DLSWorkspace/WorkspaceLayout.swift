import Foundation

/// A records-table column, by the id the app's table and its saved column layout
/// use. The order is the table's default order.
public enum RecordColumn: String, Sendable, Hashable, Codable, CaseIterable {
    case sample, record, type, measuredAt, temperature, zAverage, pdi, intercept, countRate, peak1
    case zetaPotential, mobility, conductivity, origin, quality, warning
}

/// A named window layout (Figma 30, Workspaces; manual p. 7-3 to 7-5): which
/// columns the records table shows, which record type it lists, and which view
/// the window opens on. Choosing one applies it to the window; nothing about the
/// records changes.
///
/// Layouts are shared by every window and project (`WorkspaceLayoutLibrary`), and
/// export and import as a JSON file, so a lab can hand one layout around. Every
/// setting is optional: a layout that leaves one out keeps the window's own.
/// Values are stored as plain strings so a layout written by a newer DLSKit, with
/// a view this build lacks, still opens; unknown values are skipped when applied.
public struct WorkspaceLayout: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var name: String
    /// The visible columns, by `RecordColumn` id, in order. The Sample column is
    /// always shown. nil keeps the table's columns as they are.
    public var columns: [String]?
    /// The table's record filter: "all", "size", "zeta" or "other".
    public var recordType: String?
    /// Whether the window shows the records table (true) or the plot (false).
    public var showsTable: Bool?
    /// The plot view, by the app's id ("distribution", "trend", …).
    public var plotView: String?
    /// The inspector tab, by the app's id ("result", "quality", …).
    public var inspectorTab: String?
    /// Whether the table nests sequence members and derived records under their
    /// parents (Figma 31).
    public var outline: Bool?
    /// The records table's own column layout as SwiftUI encodes it (order, widths
    /// and visibility), kept as text the app reads back. It is the only way to keep
    /// the column order, since SwiftUI can't set a column's place by id. `columns`
    /// still decides which columns show; nil keeps the table's order.
    public var tableColumns: String?

    public init(
        id: UUID = UUID(),
        name: String,
        columns: [String]? = nil,
        recordType: String? = nil,
        showsTable: Bool? = nil,
        plotView: String? = nil,
        inspectorTab: String? = nil,
        outline: Bool? = nil,
        tableColumns: String? = nil
    ) {
        self.id = id
        self.name = name
        self.columns = columns
        self.recordType = recordType
        self.showsTable = showsTable
        self.plotView = plotView
        self.inspectorTab = inspectorTab
        self.outline = outline
        self.tableColumns = tableColumns
    }

    /// The visible columns this build knows, in the layout's order, Sample first
    /// and without repeats. nil when the layout keeps the table's columns.
    public var knownColumns: [RecordColumn]? {
        guard let columns else { return nil }
        var seen: Set<RecordColumn> = [.sample]
        return [.sample] + columns.compactMap(RecordColumn.init(rawValue:)).filter { seen.insert($0).inserted }
    }

    /// Starting points listed until the user saves a layout of their own.
    public static let starters: [WorkspaceLayout] = [
        WorkspaceLayout(
            id: UUID(uuidString: "6F1D2A10-0000-4000-8000-000000000001") ?? UUID(),
            name: "Size results",
            columns: [RecordColumn.sample, .record, .measuredAt, .temperature, .zAverage, .pdi, .intercept, .countRate, .peak1, .quality].map(\.rawValue),
            recordType: "size",
            showsTable: true,
            inspectorTab: "result"
        ),
        WorkspaceLayout(
            id: UUID(uuidString: "6F1D2A10-0000-4000-8000-000000000002") ?? UUID(),
            name: "Zeta results",
            columns: [RecordColumn.sample, .record, .measuredAt, .temperature, .zetaPotential, .mobility, .conductivity, .quality].map(\.rawValue),
            recordType: "zeta",
            showsTable: true,
            inspectorTab: "result"
        ),
        WorkspaceLayout(
            id: UUID(uuidString: "6F1D2A10-0000-4000-8000-000000000003") ?? UUID(),
            name: "Temperature trend",
            columns: [RecordColumn.sample, .record, .type, .temperature, .zAverage, .pdi].map(\.rawValue),
            recordType: "all",
            showsTable: false,
            plotView: "trend",
            outline: true
        ),
    ]
}

/// The saved layouts, as `Workspaces.json` in the app's support folder or as a file
/// exported to share. The same layout is used for both, so an exported file can be
/// imported anywhere.
public struct WorkspaceLayoutFile: Sendable, Hashable {
    public static let formatName = "dlskit-workspaces"
    public static let currentVersion = 1

    public var layouts: [WorkspaceLayout]
    /// Entries kept verbatim because this build can't read them.
    public var unreadable: [Data]

    public init(layouts: [WorkspaceLayout] = [], unreadable: [Data] = []) {
        self.layouts = layouts
        self.unreadable = unreadable
    }

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        var entries: [Any] = []
        for layout in layouts {
            entries.append(try JSONSerialization.jsonObject(with: encoder.encode(layout)))
        }
        for data in unreadable {
            entries.append(try JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed))
        }
        let object: [String: Any] = ["format": Self.formatName, "version": Self.currentVersion, "workspaces": entries]
        return try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
    }

    public static func decode(_ data: Data) throws -> WorkspaceLayoutFile {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              object["format"] as? String == formatName else {
            throw WorkspaceLayoutFileError.notAWorkspaceFile
        }
        guard let version = object["version"] as? Int else {
            throw WorkspaceLayoutFileError.damaged("missing library version")
        }
        guard version >= 1 else {
            throw WorkspaceLayoutFileError.damaged("unsupported library version \(version)")
        }
        guard version <= currentVersion else {
            throw WorkspaceLayoutFileError.newerVersion(version)
        }
        guard let entries = object["workspaces"] as? [Any] else {
            throw WorkspaceLayoutFileError.damaged("no workspace list")
        }
        var file = WorkspaceLayoutFile()
        let decoder = JSONDecoder()
        for entry in entries {
            let entryData = try JSONSerialization.data(withJSONObject: entry, options: [.sortedKeys, .fragmentsAllowed])
            if let layout = try? decoder.decode(WorkspaceLayout.self, from: entryData) {
                file.layouts.append(layout)
            } else {
                file.unreadable.append(entryData)
            }
        }
        return file
    }

    /// Adds `layout`, or replaces the saved one with its id.
    public mutating func save(_ layout: WorkspaceLayout) {
        if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
            layouts[index] = layout
        } else {
            layouts.append(layout)
        }
    }

    /// Adds every layout of an imported file. One with the id of a saved layout
    /// replaces it (importing the same file again updates it); a new one whose
    /// name is taken gets a numbered name. Returns how many were added and replaced.
    @discardableResult
    public mutating func merge(_ imported: [WorkspaceLayout]) -> (added: Int, replaced: Int) {
        var added = 0
        var replaced = 0
        for var layout in imported {
            if let index = layouts.firstIndex(where: { $0.id == layout.id }) {
                layouts[index] = layout
                replaced += 1
            } else {
                layout.name = uniqueName(layout.name)
                layouts.append(layout)
                added += 1
            }
        }
        return (added, replaced)
    }

    /// Adds every entry of an imported file: the layouts as `merge(_:)` does, and the
    /// entries this build can't read kept verbatim, so exporting again hands a newer
    /// DLSKit everything it wrote. An unreadable entry replaces a saved entry with
    /// its id. `added` and `replaced` count layouts; `kept` counts the unreadable entries.
    @discardableResult
    public mutating func merge(_ imported: WorkspaceLayoutFile) -> (added: Int, replaced: Int, kept: Int) {
        let (added, replaced) = merge(imported.layouts)
        // A readable layout replaces a kept copy with its id, so no id is listed twice.
        let readableIDs = Set(imported.layouts.map { $0.id.uuidString.uppercased() })
        unreadable.removeAll { Self.entryID($0).map { readableIDs.contains($0.uppercased()) } ?? false }
        for data in imported.unreadable {
            if let id = Self.entryID(data) {
                if let index = unreadable.firstIndex(where: { Self.entryID($0) == id }) {
                    unreadable[index] = data
                    continue
                }
                if let index = layouts.firstIndex(where: { $0.id.uuidString.caseInsensitiveCompare(id) == .orderedSame }) {
                    layouts.remove(at: index)
                    unreadable.append(data)
                    continue
                }
            }
            if !unreadable.contains(data) { unreadable.append(data) }
        }
        return (added, replaced, imported.unreadable.count)
    }

    /// The `id` of an entry kept verbatim, when it has one.
    static func entryID(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["id"] as? String
    }

    /// `name` trimmed, or "Workspace" when empty, numbered when another layout
    /// already has it ("Formulation QC 2").
    public func uniqueName(_ name: String, excluding id: WorkspaceLayout.ID? = nil) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Workspace" : trimmed
        let taken = Set(layouts.filter { $0.id != id }.map { $0.name.lowercased() })
        guard taken.contains(base.lowercased()) else { return base }
        var number = 2
        while taken.contains("\(base) \(number)".lowercased()) { number += 1 }
        return "\(base) \(number)"
    }
}

public enum WorkspaceLayoutFileError: Error, LocalizedError, Equatable {
    case notAWorkspaceFile
    case newerVersion(Int)
    case damaged(String)

    public var errorDescription: String? {
        switch self {
        case .notAWorkspaceFile:
            "This file is not a DLSKit workspace file."
        case .newerVersion(let version):
            "These workspaces were saved by a newer DLSKit (workspace format \(version)). Update DLSKit to import them."
        case .damaged(let detail):
            "The workspace file is damaged and could not be read (\(detail))."
        }
    }
}
