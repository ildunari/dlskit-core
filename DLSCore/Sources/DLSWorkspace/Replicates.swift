import DLSAnalysis
import Foundation

/// Mean, SD, RSD, minimum and maximum of one value over several records, as the
/// Zetasizer statistics bar shows them (manual p. 4-3). SD is the sample SD (n − 1).
public struct SummaryStatistics: Sendable, Hashable {
    public var count: Int
    public var mean: Double
    public var standardDeviation: Double?
    public var minimum: Double
    public var maximum: Double

    /// SD as a percentage of the mean; nil for one value or a zero mean.
    public var relativeStandardDeviationPercent: Double? {
        guard let standardDeviation, mean != 0 else { return nil }
        return abs(standardDeviation / mean) * 100
    }

    /// nil when there are no finite values.
    public init?(_ values: [Double]) {
        let finite = values.filter(\.isFinite)
        guard let minimum = finite.min(), let maximum = finite.max() else { return nil }
        let mean = finite.reduce(0, +) / Double(finite.count)
        self.count = finite.count
        self.mean = mean
        self.minimum = minimum
        self.maximum = maximum
        if finite.count > 1 {
            let variance = finite.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(finite.count - 1)
            standardDeviation = variance.squareRoot()
        } else {
            standardDeviation = nil
        }
    }
}

/// The numbers a replicate summary covers, in display order.
public enum SummaryValue: String, Sendable, Hashable, CaseIterable, Identifiable {
    case zAverage, polydispersity, intercept, countRate, zetaPotential, conductivity, temperature

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .zAverage: "Z-average"
        case .polydispersity: "PdI"
        case .intercept: "Intercept"
        case .countRate: "Count rate"
        case .zetaPotential: "Zeta potential"
        case .conductivity: "Conductivity"
        case .temperature: "Temperature"
        }
    }

    public var unit: String {
        switch self {
        case .zAverage: "d.nm"
        case .polydispersity, .intercept: ""
        case .countRate: "kcps"
        case .zetaPotential: "mV"
        case .conductivity: "mS/cm"
        case .temperature: "°C"
        }
    }

    public func value(in m: DLSMeasurement) -> Double? {
        switch self {
        case .zAverage: m.size?.zAverageNanometers
        case .polydispersity: m.size?.polydispersityIndex
        case .intercept: m.size?.intercept
        case .countRate: m.size?.meanCountRateKilocountsPerSecond
        case .zetaPotential: m.zeta?.zetaPotentialMillivolts
        case .conductivity: m.zeta?.conductivityMilliSiemensPerCentimeter
        case .temperature: m.temperatureCelsius
        }
    }
}

/// Statistics over a set of measurements, one row per value that any member carries.
public struct ReplicateSummary: Sendable, Hashable {
    public struct Row: Sendable, Hashable, Identifiable {
        public var value: SummaryValue
        public var statistics: SummaryStatistics
        public var id: SummaryValue { value }
    }

    public var memberIDs: [DLSMeasurement.ID]
    public var rows: [Row]

    public init(_ measurements: [DLSMeasurement]) {
        memberIDs = measurements.map(\.id)
        rows = SummaryValue.allCases.compactMap { value in
            SummaryStatistics(measurements.compactMap { value.value(in: $0) }).map { Row(value: value, statistics: $0) }
        }
    }

    public subscript(_ value: SummaryValue) -> SummaryStatistics? {
        rows.first { $0.value == value }?.statistics
    }
}

public extension ReplicateSummary {
    /// Walks `reanalysis.originalID` safely (cycle-guarded) to find the root
    /// underlying measurement ID.
    static func rootMeasurementID(
        of measurement: DLSMeasurement,
        in byID: [DLSMeasurement.ID: DLSMeasurement]
    ) -> DLSMeasurement.ID {
        var current = measurement
        var seen: Set<DLSMeasurement.ID> = [measurement.id]
        while let original = current.reanalysis?.originalID, seen.insert(original).inserted {
            guard let next = byID[original] else { return original }
            current = next
        }
        return current.id
    }

    /// Keeps only one record per root measurement (preferring the latest in
    /// `records`), preserving relative order.
    static func deduplicatingByRoot(
        _ records: [DLSMeasurement],
        context: [DLSMeasurement]
    ) -> [DLSMeasurement] {
        let byID = Dictionary(context.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var latestIndex: [DLSMeasurement.ID: Int] = [:]
        for (index, record) in records.enumerated() {
            latestIndex[rootMeasurementID(of: record, in: byID)] = index
        }
        return records.enumerated().compactMap { index, record in
            latestIndex[rootMeasurementID(of: record, in: byID)] == index ? record : nil
        }
    }

    /// The records statistics over `measurements` count. An average, or a
    /// re-analysis next to the record it came from, repeats a measurement already
    /// counted, so neither is mixed in: records from one source (measured, or
    /// re-analysed with one method) are counted as they are, and a mixed selection
    /// is counted over its measured records. Multiple copies sharing the same root
    /// measurement are deduplicated (keeping the latest) so one run never counts
    /// as n = 2. Used by the statistics bar and the text report, so both report
    /// the same n.
    static func countedMembers(_ measurements: [DLSMeasurement]) -> [DLSMeasurement] {
        let members = measurements.filter { !$0.origin.isAverage }
        let oneSource = Set(members.map { $0.reanalysis?.replicateKey }).count == 1
        let selected = oneSource ? members : members.filter { $0.reanalysis == nil }
        return deduplicatingByRoot(selected, context: measurements)
    }

    /// What `countedMembers` counted, for a caption: "measured records" or
    /// "Cumulants records".
    static func memberDescription(_ counted: [DLSMeasurement]) -> String {
        counted.first?.reanalysis.map { "\($0.method) records" } ?? "measured records"
    }
}

public extension ReplicateSummary.Row {
    /// "102.0 ± 2.8 d.nm": the mean, the SD when there is one, and the unit.
    var meanText: String { self.meanText(in: .standard) }

    /// "RSD 2.7%", nil for one value or a zero mean.
    var relativeDeviationText: String? {
        statistics.relativeStandardDeviationPercent.map { "RSD \(Format.number($0, digits: 1))%" }
    }

    /// "100.0 – 104.0": minimum to maximum.
    var rangeText: String { self.rangeText(in: .standard) }
}

/// Why an average record could not be made. Mirrors the manual's rules for
/// "Create Average Result" (p. 9-12).
public enum AverageError: Error, LocalizedError, Sendable, Equatable {
    case needsTwoRecords
    case mixedTypes
    case includesAnAverage
    case includesAReanalysis
    case duplicateMeasurement

    public var errorDescription: String? {
        switch self {
        case .needsTwoRecords: "Select two or more records to average."
        case .mixedTypes: "Only records of the same type can be averaged."
        case .includesAnAverage: "An average can't include another average."
        case .includesAReanalysis: "An average can't mix measured records with re-analyses; average the measured records, or re-analyses made with one method and the same settings."
        case .duplicateMeasurement: "An average can't include two copies of the same measurement."
        }
    }
}

public enum ReplicateAveraging {
    /// An "Average" record over `members`: the arithmetic mean of every stored
    /// number and, when every member shares one diameter grid, of each distribution.
    /// This is plain averaging of stored results, not a re-analysis of the correlograms.
    /// Checks the manual's rules without building the average.
    public static func validate(_ members: [DLSMeasurement]) throws {
        guard members.count >= 2 else { throw AverageError.needsTwoRecords }
        guard !members.contains(where: \.origin.isAverage) else { throw AverageError.includesAnAverage }
        guard members.allSatisfy({ $0.kind == members[0].kind }) else { throw AverageError.mixedTypes }
        // A re-analysis repeats its original's measurement, so averaging the two
        // counts one run twice. Re-analyses made with one method may be averaged
        // together, as `Workspace.replicateGroups` groups them (for recipe results,
        // the same recipe step and settings too).
        let methods = Set(members.map { $0.reanalysis?.replicateKey })
        guard methods.count == 1 else { throw AverageError.includesAReanalysis }
        // Never average two copies of the same underlying measurement (e.g. two
        // re-analyses of the same original, or duplicate copies of one record).
        let byID = Dictionary(members.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let roots = Set(members.map { ReplicateSummary.rootMeasurementID(of: $0, in: byID) })
        guard roots.count == members.count else { throw AverageError.duplicateMeasurement }
    }

    public static func average(
        _ members: [DLSMeasurement],
        sampleName: String? = nil,
        comment: String? = nil
    ) throws -> DLSMeasurement {
        try validate(members)
        let kind = members[0].kind

        func mean(_ values: [Double?]) -> Double? {
            SummaryStatistics(values.compactMap { $0 })?.mean
        }

        let name = sampleName ?? ReplicateGrouping.parse(members[0].sampleName).stem
        let sizes = members.compactMap(\.size)
        // Count rates compare only within one instrument, cell and position, so the
        // average keeps those conditions only when every member shares them.
        let conditions = members.map { InstrumentSettings(cellType: $0.instrument?.cellType,
                                                          measurementPositionMillimeters: $0.instrument?.measurementPositionMillimeters,
                                                          instrumentSerial: $0.instrument?.instrumentSerial) }
        let sharedConditions = Set(conditions).count == 1 ? conditions[0] : nil
        var size = sizes.isEmpty ? nil : SizeResults(
            zAverageNanometers: mean(sizes.map(\.zAverageNanometers)),
            polydispersityIndex: mean(sizes.map(\.polydispersityIndex)),
            intercept: mean(sizes.map(\.intercept)),
            meanCountRateKilocountsPerSecond: mean(sizes.map(\.meanCountRateKilocountsPerSecond)),
            // Only when every member has one: a mean of some would not describe the set.
            derivedCountRateKilocountsPerSecond: sharedConditions != nil && sizes.count == members.count && sizes.allSatisfy { $0.derivedCountRateKilocountsPerSecond != nil }
                ? mean(sizes.map(\.derivedCountRateKilocountsPerSecond)) : nil
        )
        var warnings: [String] = []
        /// The members' shared dispersant value. Mixed or partly missing values are
        /// dropped with a warning, so a zeta recalculation asks for them instead of
        /// falling back to water.
        func shared(_ values: [Double?], _ name: String) -> Double? {
            let present = Set(values.compactMap { $0 })
            if present.count == 1, !values.contains(nil) { return present.first }
            if !present.isEmpty {
                warnings.append("The records have different or missing \(name) values, so the average has none.")
            }
            return nil
        }
        let zetas = members.compactMap(\.zeta)
        let zeta = zetas.isEmpty ? nil : ZetaResults(
            zetaPotentialMillivolts: mean(zetas.map(\.zetaPotentialMillivolts)),
            mobility: mean(zetas.map(\.mobility)),
            conductivityMilliSiemensPerCentimeter: mean(zetas.map(\.conductivityMilliSiemensPerCentimeter)),
            dispersantViscosityCentipoise: shared(members.map { $0.zeta?.dispersantViscosityCentipoise }, "dispersant viscosity"),
            dispersantDielectricConstant: shared(members.map { $0.zeta?.dispersantDielectricConstant }, "dielectric constant")
        )
        let distribution = averageDistribution(members.map(\.distribution), warnings: &warnings)
        // Peaks can't be averaged member by member (their count and order differ), so
        // they come from the averaged intensity curve, largest area first, as the
        // instrument reports them.
        if var averaged = size, let curve = distribution {
            averaged.intensityPeaks = SizeResults.peaks(of: curve, .intensity)
            averaged.volumePeaks = SizeResults.peaks(of: curve, .volume)
            averaged.numberPeaks = SizeResults.peaks(of: curve, .number)
            size = averaged
        }
        let files = Set(members.map(\.source.fileName)).sorted()
        return DLSMeasurement(
            displayName: "\(name) (average of \(members.count))",
            sampleName: name,
            kind: kind,
            source: MeasurementSource(fileName: files.joined(separator: ", "), record: "Average"),
            temperatureCelsius: mean(members.map(\.temperatureCelsius)),
            size: size,
            zeta: zeta,
            distribution: distribution,
            instrument: sharedConditions == InstrumentSettings() ? nil : sharedConditions,
            importWarnings: warnings,
            origin: .average(of: members.map(\.id)),
            comment: comment
        )
    }

    private static func averageDistribution(_ all: [SizeDistribution?], warnings: inout [String]) -> SizeDistribution? {
        let present = all.compactMap { $0 }
        guard let first = present.first else { return nil }
        guard present.count == all.count, present.allSatisfy({ $0.diametersNanometers == first.diametersNanometers }) else {
            warnings.append("The distributions use different size grids, so no average distribution was made.")
            return nil
        }
        func meanCurve(_ weighting: DistributionWeighting) -> [Double]? {
            let curves = present.compactMap { $0.values(weighting) }
            guard curves.count == present.count, curves.allSatisfy({ $0.count == first.diametersNanometers.count }) else {
                return nil
            }
            return first.diametersNanometers.indices.map { i in
                curves.reduce(0) { $0 + $1[i] } / Double(curves.count)
            }
        }
        return SizeDistribution(
            diametersNanometers: first.diametersNanometers,
            intensityPercent: meanCurve(.intensity),
            volumePercent: meanCurve(.volume),
            numberPercent: meanCurve(.number)
        )
    }
}

/// A set of records of one sample measured several times.
public struct ReplicateGroup: Sendable, Hashable, Identifiable {
    /// The lowercased stem, stable while the members keep their names.
    public var id: String
    public var name: String
    public var memberIDs: [DLSMeasurement.ID]

    public init(id: String, name: String, memberIDs: [DLSMeasurement.ID]) {
        self.id = id
        self.name = name
        self.memberIDs = memberIDs
    }
}

/// Finds replicate groups from sample names. Adapted from SpectrumKit
/// `SpectrumCore/ReplicateGrouping.swift`, with one change for Zetasizer data:
/// records with the very same sample name are replicates too, because the
/// instrument repeats a measurement under one name.
public enum ReplicateGrouping {
    /// Groups names that are identical or differ only in a trailing replicate number:
    /// "DTAB 2.5 mgmL 1", "… 2" and "… 3" share the stem "DTAB 2.5 mgmL".
    ///
    /// A bare trailing number can also be a concentration or a time ("BSA 10",
    /// "BSA 20", "BSA 40"), so unmarked numbers group only when they look like a
    /// replicate count: spread no wider than twice the group size. A marked
    /// number ("rep2", "run 3", "#4", "(2)") always groups. Names
    /// that do not group stay as groups of one. Groups keep the order in which
    /// their first member appears, and members keep their order.
    public static func groups(_ items: [(id: DLSMeasurement.ID, name: String)]) -> [ReplicateGroup] {
        var order: [String] = []
        var members: [String: [(id: DLSMeasurement.ID, parsed: ParsedName)]] = [:]
        for item in items {
            let parsed = parse(item.name)
            let key = parsed.stem.lowercased()
            if members[key] == nil { order.append(key) }
            members[key, default: []].append((item.id, parsed))
        }
        var groups: [ReplicateGroup] = []
        for key in order {
            let list = members[key] ?? []
            let numbers = list.compactMap(\.parsed.number)
            let sameName = Set(list.map { $0.parsed.baseName.lowercased() }).count == 1
            let marked = list.allSatisfy(\.parsed.isMarked)
            // Repeated numbers are allowed: a Zetasizer series often measures the same
            // sample again later ("… 1, 2, 3", then "… 1" once more). The numbers must
            // start at 0 or 1 or run without gaps, so "BSA 10, BSA 12" stays apart.
            // One member without a number ("Foo" next to "Foo 1", "Foo 2") is the first run.
            let distinct = Set(numbers).sorted()
            let consecutiveOrStartsLow: Bool
            if let first = distinct.first, let last = distinct.last {
                if distinct.count == 1 {
                    // 1 unnumbered + 1 numbered (e.g. "Foo" + "Foo 1") merges only
                    // when the number is 1; "BSA" + "BSA 50" stays apart.
                    consecutiveOrStartsLow = first == 1
                } else {
                    consecutiveOrStartsLow = first <= 1 || (last - first == distinct.count - 1)
                }
            } else {
                consecutiveOrStartsLow = false
            }
            let countsLikeReplicates = !numbers.isEmpty
                && numbers.count >= list.count - 1
                && consecutiveOrStartsLow
                && (distinct.last! - distinct.first! <= 2 * (list.count - 1))
            let allNumbered = numbers.count == list.count
            if list.count > 1, sameName || (allNumbered && marked) || countsLikeReplicates {
                groups.append(ReplicateGroup(id: key, name: list[0].parsed.stem, memberIDs: list.map(\.id)))
            } else {
                groups += list.map {
                    ReplicateGroup(id: "\($0.parsed.baseName.lowercased())|\($0.id)", name: $0.parsed.baseName, memberIDs: [$0.id])
                }
            }
        }
        return groups
    }

    /// A name split into its stem and trailing replicate number.
    public struct ParsedName: Sendable, Hashable {
        public var baseName: String
        /// `baseName` without the replicate number; equal to it when there is none.
        public var stem: String
        public var number: Int?
        /// The number came with "rep", "replicate", "run", "r", "#" or parentheses.
        public var isMarked: Bool
    }

    /// Splits off a trailing replicate number: one to three digits at the end after
    /// a space, `_`, `-` or `.`, optionally led by "rep", "replicate", "run", "r" or
    /// "#", or in parentheses. Digits glued to the name ("PEG2000") stay part of it.
    /// Sample names are not file names, so no extension is removed.
    public static func parse(_ name: String) -> ParsedName {
        let base = name.trimmingCharacters(in: .whitespaces)
        let unmarked = #/[\s_\-.]+(\d{1,3})$/#
        let marked = #/(?i)(?:(?:^|[\s_\-.]+)(?:rep(?:licate)?|run)|[\s_\-.]+(?:r|#)|[\s_\-.]*#)[\s_\-.]*(\d{1,3})$|\s*\(\s*(\d{1,3})\s*\)$/#
        let plain = ParsedName(baseName: base, stem: base, number: nil, isMarked: false)
        if let match = base.firstMatch(of: marked), match.range.lowerBound != base.startIndex,
           let digits = match.output.1 ?? match.output.2, let number = Int(digits) {
            let stem = base[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces)
            return stem.isEmpty ? plain : ParsedName(baseName: base, stem: stem, number: number, isMarked: true)
        }
        if let match = base.firstMatch(of: unmarked), match.range.lowerBound != base.startIndex,
           let number = Int(match.output.1) {
            let stem = base[..<match.range.lowerBound].trimmingCharacters(in: .whitespaces)
            return stem.isEmpty ? plain : ParsedName(baseName: base, stem: stem, number: number, isMarked: false)
        }
        return plain
    }
}
