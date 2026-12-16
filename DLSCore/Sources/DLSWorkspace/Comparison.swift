import DLSAnalysis
import Foundation

// Builds the two arms of a controlled experiment comparison (DLSAnalysis
// `ExperimentComparison`) from workspace records. docs/comparison.md has the
// method and its limits.

/// What a comparison compares, and on which scale.
public enum ComparisonQuantity: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case zAverage, peakDiameter, polydispersity, countRate, zetaPotential

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .zAverage: "Z-average"
        case .peakDiameter: "Peak diameter"
        case .polydispersity: "PdI"
        case .countRate: "Count rate"
        case .zetaPotential: "Zeta potential"
        }
    }

    public var unit: String {
        switch self {
        case .zAverage, .peakDiameter: "d.nm"
        case .polydispersity: ""
        case .countRate: "kcps"
        case .zetaPotential: "mV"
        }
    }

    /// Ratio for positive quantities; an absolute difference for zeta (signed, can
    /// sit near zero) and PdI (already a relative width).
    public var scale: ComparisonScale {
        switch self {
        case .zAverage, .peakDiameter, .countRate: .ratio
        case .polydispersity, .zetaPotential: .difference
        }
    }

    /// The record's stored value. Peak diameter is the mean of the intensity peak
    /// with the largest area.
    public func value(in m: DLSMeasurement) -> Double? {
        switch self {
        case .zAverage: m.size?.zAverageNanometers
        case .peakDiameter:
            m.size?.intensityPeaks
                .filter { peak in
                    peak.meanNanometers.isFinite && peak.meanNanometers > 0
                        && (peak.areaPercent.map { $0.isFinite && $0 > 0 } ?? true)
                }
                .max { ($0.areaPercent ?? 0) < ($1.areaPercent ?? 0) }?.meanNanometers
        case .polydispersity: m.size?.polydispersityIndex
        case .countRate: m.size?.meanCountRateKilocountsPerSecond
        case .zetaPotential: m.zeta?.zetaPotentialMillivolts
        }
    }

    /// Digits for display, matching the statistics bar.
    public var digits: Int {
        switch self {
        case .polydispersity: 3
        case .zAverage, .peakDiameter, .countRate, .zetaPotential: 1
        }
    }

    public func formatted(_ value: Double) -> String {
        Format.number(value, digits: digits)
    }
}

/// The records chosen for one arm.
public struct ComparisonArmInput: Sendable, Hashable {
    public var name: String
    public var recordIDs: [DLSMeasurement.ID]

    public init(name: String, recordIDs: [DLSMeasurement.ID]) {
        self.name = name
        self.recordIDs = recordIDs
    }
}

/// A comparison over workspace records: the statistics, which records made each
/// preparation, what was left out, and conditions that differ between the arms.
public struct WorkspaceComparison: Sendable, Hashable {
    /// Shown with every result until preparations can be labelled explicitly.
    public static let unitAssumption = "Each replicate group (records whose sample names differ only in a trailing run number) is treated as one independent preparation; its runs are technical repeats."

    public struct Unit: Sendable, Hashable {
        public var name: String
        public var memberIDs: [DLSMeasurement.ID]
    }

    public struct Arm: Sendable, Hashable {
        public var name: String
        public var units: [Unit]
        /// Averages (made in DLSKit or saved by the instrument software) left out.
        public var excludedAverages: Int
        /// Re-analyses, including records edited in the Zetasizer software, left out.
        public var excludedReanalyses: Int
        /// Measured records without a value for the quantity.
        public var excludedMissingValue: Int

        public var excludedCount: Int { excludedAverages + excludedReanalyses + excludedMissingValue }
    }

    public var quantity: ComparisonQuantity
    public var armA: Arm
    public var armB: Arm
    public var result: ExperimentComparisonResult
    /// Condition mismatches between (or within) the arms. Shown with the result;
    /// the records are still compared, so the reader decides.
    public var warnings: [String]
}

public enum ComparisonError: Error, LocalizedError, Sendable, Equatable {
    case recordsInBothArms(Int)
    case noMeasuredRecords(arm: String)
    case pairedPreparationMissing(arm: String, names: [String])

    public var errorDescription: String? {
        switch self {
        case .recordsInBothArms(let count):
            "\(count) record\(count == 1 ? " is" : "s are") in both arms. Each record can belong to one arm only."
        case .noMeasuredRecords(let arm):
            "\(arm) has no measured records with this value. Averages and re-analyses don't count as preparations."
        case .pairedPreparationMissing(let arm, let names):
            "A paired comparison needs a value from every preparation, but \(names.joined(separator: ", ")) in \(arm) has none. Leaving it out would pair the remaining preparations with the wrong partners; remove its pair from both arms or compare unpaired."
        }
    }
}

extension Workspace {
    /// The preparations comparisons use: measured records (no averages, no
    /// re-analyses) grouped by `ReplicateGrouping`, keeping single records as groups
    /// of one. Grouping uses the sidebar name, which starts as the stored sample name,
    /// so renaming records is how a person merges or splits preparations.
    public var comparisonUnits: [ReplicateGroup] {
        let measured = measurements.filter { !$0.origin.isAverage && $0.reanalysis == nil }
        return ReplicateGrouping.groups(measured.map { ($0.id, $0.displayName) })
    }

    /// Compares two arms of records. Averages and re-analyses in either arm are
    /// left out and counted; the rest are split into preparations by
    /// `comparisonUnits`. A preparation whose records fall in both arms, or
    /// conditions that differ, are reported in `warnings`.
    ///
    /// With `paired`, preparation i of A is paired with preparation i of B. Each
    /// arm's preparations are ordered by where their first record appears in
    /// `recordIDs`, so the caller sets the pairing by the order it lists records.
    public func comparison(
        _ a: ComparisonArmInput,
        _ b: ComparisonArmInput,
        quantity: ComparisonQuantity,
        paired: Bool = false,
        resamples: Int = 2000,
        seed: UInt64 = ExperimentComparisonOptions.defaultSeed,
        confidenceLevel: Double = 0.95,
        equivalenceMargin: Double? = nil
    ) throws -> WorkspaceComparison {
        let overlap = Set(a.recordIDs).intersection(b.recordIDs)
        guard overlap.isEmpty else { throw ComparisonError.recordsInBothArms(overlap.count) }

        let units = comparisonUnits
        var warnings: [String] = []
        let (armA, inputA, droppedA) = try arm(a, quantity: quantity, units: units)
        let (armB, inputB, droppedB) = try arm(b, quantity: quantity, units: units)
        if paired {
            if !droppedA.isEmpty { throw ComparisonError.pairedPreparationMissing(arm: a.name, names: droppedA) }
            if !droppedB.isEmpty { throw ComparisonError.pairedPreparationMissing(arm: b.name, names: droppedB) }
        }

        let split = Set(armA.units.map(\.name)).intersection(armB.units.map(\.name))
        for name in split.sorted() {
            warnings.append("\(name) has records in both arms, so one preparation is counted on both sides.")
        }
        warnings += conditionWarnings(armA, armB)

        let result = try ExperimentComparison.compare(
            inputA, inputB,
            options: ExperimentComparisonOptions(
                scale: quantity.scale,
                paired: paired,
                resamples: resamples,
                seed: seed,
                confidenceLevel: confidenceLevel,
                equivalenceMargin: equivalenceMargin
            )
        )
        return WorkspaceComparison(quantity: quantity, armA: armA, armB: armB, result: result, warnings: warnings)
    }

    private func arm(
        _ input: ComparisonArmInput,
        quantity: ComparisonQuantity,
        units: [ReplicateGroup]
    ) throws -> (WorkspaceComparison.Arm, ExperimentArm, dropped: [String]) {
        let records = measurements(input.recordIDs)
        let averages = records.filter(\.origin.isAverage).count
        let reanalyses = records.filter { !$0.origin.isAverage && $0.reanalysis != nil }.count
        let measured = records.filter { !$0.origin.isAverage && $0.reanalysis == nil }
        let withValue = measured.filter { quantity.value(in: $0).map(\.isFinite) == true }
        let chosen = Set(withValue.map(\.id))

        var position: [DLSMeasurement.ID: Int] = [:]
        for (index, id) in input.recordIDs.enumerated() where position[id] == nil { position[id] = index }
        // Preparations the caller selected that have no record with this value.
        let measuredIDs = Set(measured.map(\.id))
        let dropped = units
            .filter { group in group.memberIDs.contains(where: measuredIDs.contains) && !group.memberIDs.contains(where: chosen.contains) }
            .map(\.name)
        let present = units.compactMap { group -> WorkspaceComparison.Unit? in
            let members = group.memberIDs.filter { chosen.contains($0) }
            return members.isEmpty ? nil : .init(name: group.name, memberIDs: members)
        }
        // Stable: equal positions can't occur, since a record is in one group only.
        let armUnits = present.sorted {
            ($0.memberIDs.compactMap { position[$0] }.min() ?? 0) < ($1.memberIDs.compactMap { position[$0] }.min() ?? 0)
        }
        let experimentUnits = armUnits.map { unit in
            ExperimentUnit(label: unit.name, repeats: unit.memberIDs.compactMap { self[id: $0].flatMap(quantity.value(in:)) })
        }
        guard !armUnits.isEmpty else { throw ComparisonError.noMeasuredRecords(arm: input.name) }
        let arm = WorkspaceComparison.Arm(
            name: input.name,
            units: armUnits,
            excludedAverages: averages,
            excludedReanalyses: reanalyses,
            excludedMissingValue: measured.count - withValue.count
        )
        return (arm, ExperimentArm(name: input.name, units: experimentUnits), dropped)
    }

    /// Temperature more than 0.5 °C apart, another dispersant, another record
    /// type, other optics, or another zeta conversion between the arms.
    private func conditionWarnings(_ a: WorkspaceComparison.Arm, _ b: WorkspaceComparison.Arm) -> [String] {
        let recordsA = measurements(a.units.flatMap(\.memberIDs))
        let recordsB = measurements(b.units.flatMap(\.memberIDs))
        let propsA = recordsA.map { effectiveProperties(of: $0) }
        let propsB = recordsB.map { effectiveProperties(of: $0) }
        var warnings: [String] = []

        func meanTemperature(_ props: [SampleProperties]) -> Double? {
            let values = props.compactMap(\.temperatureCelsius)
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        if let tA = meanTemperature(propsA), let tB = meanTemperature(propsB), abs(tA - tB) > 0.5 {
            warnings.append("Temperature differs: \(a.name) \(Format.number(tA, digits: 1)) °C, \(b.name) \(Format.number(tB, digits: 1)) °C (more than 0.5 °C apart).")
        }
        for (arm, props) in [(a, propsA), (b, propsB)] {
            let values = props.compactMap(\.temperatureCelsius)
            if let low = values.min(), let high = values.max(), high - low > 0.5 {
                warnings.append("Temperature varies within \(arm.name): \(Format.number(low, digits: 1))–\(Format.number(high, digits: 1)) °C.")
            }
        }

        func names(_ props: [SampleProperties]) -> Set<String> {
            Set(props.map { $0.dispersantName?.trimmingCharacters(in: .whitespaces).lowercased() ?? "" })
        }
        func display(_ props: [SampleProperties]) -> String {
            let shown = Set(props.map { $0.dispersantName?.trimmingCharacters(in: .whitespaces) ?? "" })
                .map { $0.isEmpty ? "not stored" : $0 }
                .sorted()
            return shown.joined(separator: ", ")
        }
        if names(propsA) != names(propsB) {
            warnings.append("Dispersant differs: \(a.name) \(display(propsA)); \(b.name) \(display(propsB)).")
        }
        for (arm, props) in [(a, propsA), (b, propsB)] where names(props).count > 1 {
            warnings.append("\(arm.name) mixes dispersants: \(display(props)).")
        }

        let kindsA = Set(recordsA.map(\.kind)), kindsB = Set(recordsB.map(\.kind))
        if kindsA != kindsB || kindsA.count > 1 {
            warnings.append("The arms mix record types: \(a.name) \(kindsA.map(\.displayName).sorted().joined(separator: ", ")); \(b.name) \(kindsB.map(\.displayName).sorted().joined(separator: ", ")).")
        }

        func optics(_ props: [SampleProperties]) -> Set<String> {
            Set(props.map { p in
                [p.scatteringAngleDegrees, p.wavelengthNanometers].map { $0.map { Format.number($0, digits: 1) } ?? "?" }.joined(separator: "/")
            })
        }
        if optics(propsA) != optics(propsB) {
            warnings.append("Detector angle or wavelength differs between \(a.name) and \(b.name).")
        }
        for (arm, props) in [(a, propsA), (b, propsB)] where optics(props).count > 1 {
            warnings.append("\(arm.name) mixes detector angles or wavelengths.")
        }

        func conversions(_ records: [DLSMeasurement]) -> Set<String> {
            Set(records.filter { $0.zeta != nil }.map { $0.zeta?.conversion.map { "\($0.model)" } ?? "instrument" })
        }
        if conversions(recordsA) != conversions(recordsB) {
            warnings.append("Zeta potential was converted from mobility with different models in \(a.name) and \(b.name).")
        }
        for (arm, records) in [(a, recordsA), (b, recordsB)] where conversions(records).count > 1 {
            warnings.append("\(arm.name) mixes zeta conversion models.")
        }
        return warnings
    }
}
