import DLSAnalysis
import Foundation

// Zeta potential (and size, PdI, conductivity) against pH or an additive's
// concentration, and the isoelectric point where zeta crosses 0 mV (Figma 34,
// Titration · ZP vs pH; manual p. 4-18 to 4-19, 10-12). The crossing itself is
// DLSAnalysis/ZeroCrossing.swift. docs/titration.md.

/// What a titration plots along x.
public enum TitrationAxis: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    /// Each record's pH: the file's reading, or the value entered in the Sample tab.
    case pH
    /// Each record's confirmed concentration from the Concentration Series sheet.
    case concentration

    public var id: Self { self }

    public var title: String {
        switch self {
        case .pH: "pH"
        case .concentration: "Concentration"
        }
    }

    /// What the zeta zero crossing is called on this axis. Against pH it is the
    /// isoelectric point; against an additive it is where the charge reverses.
    public var crossingName: String {
        switch self {
        case .pH: "Isoelectric point"
        case .concentration: "Zero crossing"
        }
    }

    /// The short marker label: "IEP pH 4.3", "0 mV at 2.1 mM".
    public var crossingShortName: String {
        switch self {
        case .pH: "IEP"
        case .concentration: "0 mV"
        }
    }
}

/// The stored result a titration plots along y.
public enum TitrationQuantity: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case zetaPotential
    case zAverage
    case polydispersity
    case conductivity

    public var id: Self { self }

    public var title: String {
        switch self {
        case .zetaPotential: "Zeta potential"
        case .zAverage: "Z-Average"
        case .polydispersity: "PdI"
        case .conductivity: "Conductivity"
        }
    }

    public var label: String {
        switch self {
        case .zetaPotential: "Zeta potential (mV)"
        case .zAverage: "Z-Average (d.nm)"
        case .polydispersity: "PdI"
        case .conductivity: "Conductivity (mS/cm)"
        }
    }

    public var unit: String {
        switch self {
        case .zetaPotential: "mV"
        case .zAverage: "nm"
        case .polydispersity: ""
        case .conductivity: "mS/cm"
        }
    }

    public func value(_ measurement: DLSMeasurement) -> Double? {
        switch self {
        case .zetaPotential: measurement.zeta?.zetaPotentialMillivolts
        case .zAverage: measurement.size?.zAverageNanometers
        case .polydispersity: measurement.size?.polydispersityIndex
        case .conductivity: measurement.zeta?.conductivityMilliSiemensPerCentimeter
        }
    }
}

/// One record's place on a titration.
public struct TitrationPoint: Sendable, Hashable, Identifiable {
    public var id: DLSMeasurement.ID
    public var x: Double
    public var y: Double

    public init(id: DLSMeasurement.ID, x: Double, y: Double) {
        self.id = id
        self.x = x
        self.y = y
    }
}

public enum Titration {
    /// The records a titration counts, in the given order: averages are left out
    /// (they repeat their sources), and a record that another one in the list
    /// re-analyses is left out in favour of the re-analysis (a zeta recalculated
    /// with Henry's function replaces the instrument's value). Of several
    /// re-analyses of one measurement, the last one listed is kept, so each
    /// measurement counts once.
    public static func records(_ measurements: [DLSMeasurement]) -> [DLSMeasurement] {
        let candidates = measurements.filter { !$0.origin.isAverage }
        let byID = Dictionary(candidates.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func root(_ m: DLSMeasurement) -> DLSMeasurement.ID {
            var current = m
            var seen: Set<DLSMeasurement.ID> = [m.id]
            while let original = current.reanalysis?.originalID, seen.insert(original).inserted {
                // An original that isn't in the list still names the measurement, so
                // two re-analyses of it count once.
                guard let next = byID[original] else { return original }
                current = next
            }
            return current.id
        }
        func isAncestor(_ candidateID: DLSMeasurement.ID, of descendant: DLSMeasurement) -> Bool {
            var current = descendant
            var seen: Set<DLSMeasurement.ID> = [descendant.id]
            while let original = current.reanalysis?.originalID, seen.insert(original).inserted {
                if original == candidateID { return true }
                guard let next = byID[original] else { return false }
                current = next
            }
            return false
        }
        var keep: [DLSMeasurement.ID: DLSMeasurement] = [:]
        for m in candidates {
            let r = root(m)
            if let existing = keep[r] {
                // A re-analysis always beats its original regardless of input order,
                // and an ancestor never overwrites a descendant in a multi-hop chain.
                if existing.reanalysis != nil && m.reanalysis == nil { continue }
                if isAncestor(m.id, of: existing) { continue }
            }
            keep[r] = m
        }
        let kept = Set(keep.values.map(\.id))
        return candidates.filter { kept.contains($0.id) }
    }

    /// The points of `quantity` against `x`, sorted by x (ties keep the given
    /// order). A record without a finite value on either axis is left out.
    /// `measurements` should already be `records(_:)`.
    public static func points(
        _ measurements: [DLSMeasurement],
        quantity: TitrationQuantity,
        x: (DLSMeasurement) -> Double?
    ) -> [TitrationPoint] {
        let points = measurements.compactMap { m -> TitrationPoint? in
            guard let y = quantity.value(m), y.isFinite, let position = x(m), position.isFinite else { return nil }
            return TitrationPoint(id: m.id, x: position, y: y)
        }
        return points.enumerated().sorted { a, b in
            a.element.x == b.element.x ? a.offset < b.offset : a.element.x < b.element.x
        }.map(\.element)
    }

    /// Replicates averaged by x, and every zero crossing of the averaged curve
    /// (`ZeroCrossingAnalysis`).
    public static func analyze(_ points: [TitrationPoint], xTolerance: Double) -> ZeroCrossingResult {
        ZeroCrossingAnalysis.analyze(points.map { TitrationSample(x: $0.x, y: $0.y) }, xTolerance: xTolerance)
    }

    public static func analyze(_ points: [TitrationPoint], xTolerance: ZeroCrossingTolerance) -> ZeroCrossingResult {
        ZeroCrossingAnalysis.analyze(points.map { TitrationSample(x: $0.x, y: $0.y) }, xTolerance: xTolerance)
    }

    /// The averaged levels only, for a quantity that has no crossing to find.
    public static func levels(_ points: [TitrationPoint], xTolerance: Double) -> [TitrationLevel] {
        ZeroCrossingAnalysis.levels(points.map { TitrationSample(x: $0.x, y: $0.y) }, xTolerance: xTolerance)
    }

    public static func levels(_ points: [TitrationPoint], xTolerance: ZeroCrossingTolerance) -> [TitrationLevel] {
        ZeroCrossingAnalysis.levels(points.map { TitrationSample(x: $0.x, y: $0.y) }, xTolerance: xTolerance)
    }

    /// How close two x readings must be to count as replicates of one level. pH
    /// readings within `ZeroCrossingAnalysis.defaultPHTolerance`; concentrations
    /// within a per-level relative tolerance (one part in 10⁹ of each level's magnitude).
    public static func xTolerance(
        for axis: TitrationAxis,
        points: [TitrationPoint],
        pHTolerance: Double = ZeroCrossingAnalysis.defaultPHTolerance
    ) -> ZeroCrossingTolerance {
        switch axis {
        case .pH: return .absolute(pHTolerance)
        case .concentration: return .relative(1e-9)
        }
    }

    /// Each record's confirmed concentration, in the unit of the first confirmed
    /// entry among `measurements`. Entries in a unit that can't be converted to it
    /// (mg/mL against mM) are left out and counted in `incompatible`.
    public static func concentrations(
        _ series: ConcentrationSeries,
        for measurements: [DLSMeasurement],
        lookup: [DLSMeasurement] = []
    ) -> (unit: ConcentrationUnit, values: [DLSMeasurement.ID: Double], incompatible: Int)? {
        let byID = Dictionary((lookup + measurements).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // A re-analysis has the same sample as its original, so it walks up the
        // cycle-safe originalID chain to find the nearest ancestor's entry.
        func entry(_ m: DLSMeasurement) -> ConcentrationEntry? {
            if let own = series[m.id] { return own }
            var current = m
            var seen: Set<DLSMeasurement.ID> = [m.id]
            while let originalID = current.reanalysis?.originalID, seen.insert(originalID).inserted {
                if let inherited = series[originalID] { return inherited }
                guard let parent = byID[originalID] else { break }
                current = parent
            }
            return nil
        }
        let entries = measurements.compactMap { m in entry(m).map { (m.id, $0) } }.filter(\.1.isConfirmed)
        guard let unit = entries.first?.1.unit else { return nil }
        var values: [DLSMeasurement.ID: Double] = [:]
        var incompatible = 0
        for (id, entry) in entries {
            if let factor = entry.unit.factor(to: unit) {
                values[id] = entry.value * factor
            } else {
                incompatible += 1
            }
        }
        return (unit, values, incompatible)
    }
}

/// Reads a pH from a sample name such as "TiO2 titration pH 4.5", "DOPC_pH7",
/// "buffer pH=6,8". The letters "pH" (any case) must not be part of a longer word
/// ("phosphate" is skipped), and the number must be between 0 and 14. A name with
/// two different pH values gives nothing. Used only when the user asks for it.
public enum PHNameParser {
    public static func value(in name: String) -> Double? {
        let chars = Array(name)
        var found: Set<Double> = []
        var i = 0
        while i + 1 < chars.count {
            defer { i += 1 }
            guard chars[i].lowercased() == "p", chars[i + 1].lowercased() == "h" else { continue }
            if i > 0, chars[i - 1].isLetter { continue }
            var j = i + 2
            if j < chars.count, chars[j].isLetter { continue }
            while j < chars.count, " _=:-".contains(chars[j]) { j += 1 }
            // A dash straight after "pH" separates ("pH-7"); one after a space or
            // "=" is a minus sign ("pH -1"), and a negative pH is no reading.
            if j > i + 3, j < chars.count, chars[j - 1] == "-", chars[j].isASCII, chars[j].isNumber { continue }
            var text = ""
            var sawMark = false
            while j < chars.count {
                let c = chars[j]
                if c.isASCII, c.isNumber {
                    text.append(c)
                } else if (c == "." || c == ","), !sawMark, !text.isEmpty, j + 1 < chars.count, chars[j + 1].isASCII, chars[j + 1].isNumber {
                    text.append(".")
                    sawMark = true
                } else {
                    break
                }
                j += 1
            }
            guard !text.isEmpty else { continue }
            // "pH 7.4x" or "pH 12345" are not readings.
            if j < chars.count, chars[j].isLetter { continue }
            guard let value = Double(text), (0...14).contains(value) else { continue }
            found.insert(value)
        }
        return found.count == 1 ? found.first : nil
    }
}

// MARK: Display units

public extension DisplayUnits {
    /// How a titration quantity is shown (Settings > Units). Zeta potential has
    /// one unit; Z-average and conductivity follow their settings.
    func conversion(for quantity: TitrationQuantity) -> DisplayConversion {
        switch quantity {
        case .zetaPotential: zetaPotential
        case .zAverage: size
        case .polydispersity: ratio
        case .conductivity: conductivity
        }
    }

    /// The axis title with the shown unit: "Z-Average (d.µm)". `TitrationQuantity.label`
    /// under `standard`.
    func label(_ quantity: TitrationQuantity) -> String {
        let symbol = conversion(for: quantity).symbol
        return symbol.isEmpty ? quantity.title : "\(quantity.title) (\(symbol))"
    }
}
