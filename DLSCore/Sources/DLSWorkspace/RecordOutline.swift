import DLSAnalysis
import Foundation

/// Which records sit under which in the records table's outline (Figma 31, Parent
/// and child records; manual p. 4-2 to 4-3, "outlined" view).
///
/// Only links the records already carry are used; nothing is guessed from names:
///
/// - **Sequence.** A `.dts` sequence record (a temperature trend, say) holds its
///   members' record labels in `sequenceMembers`. Each member from the same file
///   goes under it. When one file was imported twice, a member goes under the
///   nearest sequence record before it, so each copy keeps its own members.
/// - **Derived.** A re-analysis, a recipe result, an Edit Result record or a
///   Zetasizer "Edited" copy names its original in `reanalysis.originalID`; it goes
///   under that original. This link wins over a sequence, so a re-analysis of a
///   sequence member sits under the member, one level deeper.
///
/// Averages stay at the top: one record can feed several averages, so they do not
/// fit a tree. Their Result Origin column already says what they are.
///
/// Every record appears exactly once. A link that would make a loop is ignored,
/// and a record whose parent is not in the list is a top-level row.
public struct RecordOutline: Sendable, Hashable {
    public enum Link: Sendable, Hashable {
        case sequence
        case derived
    }

    /// A child's parent and how they are linked.
    public struct ParentLink: Sendable, Hashable {
        public var id: DLSMeasurement.ID
        public var link: Link
    }

    /// Top-level records, in the order given.
    public private(set) var roots: [DLSMeasurement.ID] = []
    /// Each parent's children, in the order given.
    public private(set) var children: [DLSMeasurement.ID: [DLSMeasurement.ID]] = [:]
    /// Each child's parent and how they are linked.
    public private(set) var parents: [DLSMeasurement.ID: ParentLink] = [:]

    public init(_ measurements: [DLSMeasurement]) {
        let ids = Set(measurements.map(\.id))
        var parents: [DLSMeasurement.ID: ParentLink] = [:]

        // Sequence members: the latest sequence record so far that lists them.
        var sequenceFor: [String: DLSMeasurement.ID] = [:]
        func key(_ file: String, _ record: String) -> String { file + "\u{0}" + record }
        for m in measurements {
            if let members = m.sequenceMembers {
                for member in members { sequenceFor[key(m.source.fileName, member)] = m.id }
                continue
            }
            if let parent = sequenceFor[key(m.source.fileName, m.source.record)], parent != m.id {
                parents[m.id] = ParentLink(id: parent, link: .sequence)
            }
        }

        // Derived records under their originals; this replaces a sequence link.
        func isAncestor(_ candidate: DLSMeasurement.ID, of id: DLSMeasurement.ID) -> Bool {
            var current: DLSMeasurement.ID? = candidate
            var seen: Set<DLSMeasurement.ID> = []
            while let node = current, seen.insert(node).inserted {
                if node == id { return true }
                current = parents[node]?.id
            }
            return false
        }
        for m in measurements {
            guard let original = m.reanalysis?.originalID, original != m.id, ids.contains(original) else { continue }
            // Linking m under `original` must not put m above itself.
            guard !isAncestor(original, of: m.id) else { continue }
            parents[m.id] = ParentLink(id: original, link: .derived)
        }

        var children: [DLSMeasurement.ID: [DLSMeasurement.ID]] = [:]
        var roots: [DLSMeasurement.ID] = []
        for m in measurements {
            if let parent = parents[m.id] {
                children[parent.id, default: []].append(m.id)
            } else {
                roots.append(m.id)
            }
        }
        self.roots = roots
        self.children = children
        self.parents = parents
    }

    /// Whether any record sits under another, so the outline adds something.
    public var hasChildren: Bool { !children.isEmpty }

    public func children(of id: DLSMeasurement.ID) -> [DLSMeasurement.ID] {
        children[id] ?? []
    }

    public func parent(of id: DLSMeasurement.ID) -> DLSMeasurement.ID? {
        parents[id]?.id
    }

    /// The members of a sequence record that are in the list, in workspace order.
    /// Derived records under it (rare) are not members.
    public func sequenceMembers(of id: DLSMeasurement.ID) -> [DLSMeasurement.ID] {
        children(of: id).filter { parents[$0]?.link == .sequence }
    }
}

/// What a sequence's parent row and the inspector's Sequence group show (Figma 31):
/// where the temperature starts, ends and steps, the Z-average at each end, the
/// worst quality among the members, and the aggregation onset.
public struct SequenceSummary: Sendable, Hashable {
    public var memberCount: Int
    /// The first and last member's temperature, in member order (°C).
    public var startTemperature: Double?
    public var endTemperature: Double?
    /// The temperature change between neighbouring members when it is the same
    /// all along (within 0.05 °C); nil when the steps differ or are unknown.
    public var temperatureStep: Double?
    /// The first and last member's Z-average (nm), in member order.
    public var firstZAverage: Double?
    public var lastZAverage: Double?
    /// The most serious finding among the members; nil when every member is clean.
    public var worstSeverity: QualitySeverity?
    /// Where the Z-average against temperature first rises clearly (`TrendOnset`),
    /// in °C. nil when there are too few points or no rise.
    public var onsetTemperature: Double?

    public init(members: [DLSMeasurement]) {
        memberCount = members.count
        // Positions are kept: a member without a temperature leaves its steps unknown,
        // so [25, nil, 35] has no step rather than a 10 °C one.
        let positional = members.map { $0.temperatureCelsius.flatMap { $0.isFinite ? $0 : nil } }
        let temperatures = positional.compactMap { $0 }
        startTemperature = temperatures.first
        endTemperature = temperatures.last
        let steps = zip(positional, positional.dropFirst()).map { a, b in a.flatMap { a in b.map { $0 - a } } }
        if let first = steps.first ?? nil, steps.allSatisfy({ $0.map { abs($0 - first) <= 0.05 } ?? false }) {
            let known = steps.compactMap { $0 }
            temperatureStep = known.reduce(0, +) / Double(known.count)
        } else {
            temperatureStep = nil
        }
        let sizes = members.compactMap { $0.size?.zAverageNanometers.flatMap { $0.isFinite ? $0 : nil } }
        firstZAverage = sizes.first
        lastZAverage = sizes.last
        worstSeverity = members.compactMap(\.worstQualitySeverity).max()
        let points = Trend.points(members, x: .temperature, y: .zAverage)
        onsetTemperature = try? TrendOnset.find(in: points).get().x
    }
}
