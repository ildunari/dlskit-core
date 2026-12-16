import Foundation

/// How the sidebar groups measurements.
public enum SidebarGrouping: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// Replicates of one sample together ("DTAB 2.5 mgmL 1, 2, 3").
    case sample
    /// By the file each record came from.
    case file
    /// By measurement type: size, zeta and so on.
    case type
    /// One flat list in import order.
    case none

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sample: "Sample"
        case .file: "File"
        case .type: "Type"
        case .none: "None"
        }
    }
}

/// One sidebar section.
public struct MeasurementGroup: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var measurementIDs: [DLSMeasurement.ID]

    public init(id: String, title: String, measurementIDs: [DLSMeasurement.ID]) {
        self.id = id
        self.title = title
        self.measurementIDs = measurementIDs
    }
}

/// The measurements open in one window. A plain value so it can be tested on
/// Linux and wrapped by the app's observable store.
///
/// Analysis never overwrites a record: an average or a re-analysis is appended
/// as a new measurement, and the originals stay as imported.
public struct Workspace: Sendable, Hashable {
    public private(set) var measurements: [DLSMeasurement] = []
    /// Sample settings the user entered, per record. A nil field uses the file's
    /// value, so the records themselves stay as imported. Entries outlive a removed
    /// record so Undo brings its settings back.
    public private(set) var sampleSettings: [DLSMeasurement.ID: SampleProperties] = [:]
    /// Records the user left out of the batch review's statistics, with the reason.
    /// The records stay as they are; entries outlive a removed record so Undo
    /// brings the decision back.
    public private(set) var reviewExclusions: [DLSMeasurement.ID: ReviewExclusion] = [:]
    /// Concentrations entered or suggested for a concentration series, titration
    /// or Debye plot (docs/concentration-series.md). Saved with the project; like
    /// the sample settings, entries outlive a removed record so Undo brings them back.
    public var concentrations = ConcentrationSeries()
    /// The Debye plot's dn/dc, standard, solvent and shape model
    /// (docs/molecular-weight.md). Saved with the project.
    public var molecularWeightSettings = MolecularWeightSettings()

    public init(measurements: [DLSMeasurement] = []) {
        self.measurements = measurements
    }

    public var isEmpty: Bool { measurements.isEmpty }

    public subscript(id id: DLSMeasurement.ID) -> DLSMeasurement? {
        measurements.first { $0.id == id }
    }

    public func measurements(_ ids: some Sequence<DLSMeasurement.ID>) -> [DLSMeasurement] {
        let wanted = Set(ids)
        return measurements.filter { wanted.contains($0.id) }
    }

    // MARK: Editing

    /// Appends records. Returns their ids so the caller can select them.
    @discardableResult
    public mutating func add(_ new: [DLSMeasurement]) -> [DLSMeasurement.ID] {
        measurements += new
        return new.map(\.id)
    }

    /// Renames the sidebar entry. The stored sample name is kept.
    public mutating func rename(_ id: DLSMeasurement.ID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let index = measurements.firstIndex(where: { $0.id == id }) else { return }
        measurements[index].displayName = trimmed
    }

    /// Removes records from the workspace. The files on disk are not touched.
    /// Returns what was removed, in workspace order, so it can be undone.
    @discardableResult
    public mutating func remove(_ ids: Set<DLSMeasurement.ID>) -> [(index: Int, measurement: DLSMeasurement)] {
        let removed = measurements.enumerated()
            .filter { ids.contains($0.element.id) }
            .map { (index: $0.offset, measurement: $0.element) }
        measurements.removeAll { ids.contains($0.id) }
        return removed
    }

    /// Puts removed records back where they were.
    public mutating func restore(_ removed: [(index: Int, measurement: DLSMeasurement)]) {
        for entry in removed.sorted(by: { $0.index < $1.index }) {
            measurements.insert(entry.measurement, at: min(entry.index, measurements.count))
        }
    }

    /// Appends an average of `ids` (see `ReplicateAveraging.average`) and returns it.
    /// The average keeps the sample settings all its members share, edits included.
    @discardableResult
    public mutating func addAverage(of ids: [DLSMeasurement.ID], sampleName: String? = nil, comment: String? = nil) throws -> DLSMeasurement {
        let members = ids.compactMap { self[id: $0] }
        var average = try ReplicateAveraging.average(members, sampleName: sampleName, comment: comment)
        var shared = SampleProperties.shared(by: members.map { carriedProperties(of: $0) })
        // The measured temperature is averaged like any other result. A temperature
        // the user entered for every member is kept, since it replaces the measured one.
        shared.temperatureCelsius = SampleProperties.shared(by: members.map { sampleSettings(for: $0.id) }).temperatureCelsius
        average.sampleProperties = shared
        // The average stores the members' effective optics as its own. Volume and
        // number a member's instrument made with other optics would then pass as the
        // instrument's for those optics, so that weighting is left out and the
        // average gets it from Mie like its members do.
        for weighting in [DistributionWeighting.volume, .number]
        where members.contains(where: { volumeNumberSource(for: $0, weighting: weighting) != .instrument }) {
            switch weighting {
            case .volume:
                average.distribution?.volumePercent = nil
                average.size?.volumePeaks = []
            case .number:
                average.distribution?.numberPercent = nil
                average.size?.numberPeaks = []
            case .intensity:
                break
            }
        }
        measurements.append(average)
        return average
    }

    // MARK: Sample settings

    /// What the user entered for a record; empty when they changed nothing.
    public func sampleSettings(for id: DLSMeasurement.ID) -> SampleProperties {
        sampleSettings[id] ?? SampleProperties()
    }

    /// Replaces the user's settings for each of `ids`. Returns the previous
    /// settings so the change can be undone. With `keepingFitRanges`, each record
    /// keeps its own cumulants fit range: the range is chosen on one correlogram's
    /// channels, so copying settings to replicates or resetting them leaves it alone.
    @discardableResult
    public mutating func setSampleSettings(
        _ settings: SampleProperties,
        for ids: some Sequence<DLSMeasurement.ID>,
        keepingFitRanges: Bool = false
    ) -> [DLSMeasurement.ID: SampleProperties] {
        var previous: [DLSMeasurement.ID: SampleProperties] = [:]
        for id in ids {
            let current = sampleSettings(for: id)
            previous[id] = current
            var settings = settings
            if keepingFitRanges {
                settings.fitStartLagMicroseconds = current.fitStartLagMicroseconds
                settings.fitEndLagMicroseconds = current.fitEndLagMicroseconds
            }
            sampleSettings[id] = settings.isEmpty ? nil : settings
        }
        return previous
    }

    /// Puts back what `setSampleSettings` returned.
    public mutating func restoreSampleSettings(_ previous: [DLSMeasurement.ID: SampleProperties]) {
        for (id, settings) in previous {
            sampleSettings[id] = settings.isEmpty ? nil : settings
        }
    }

    /// The user's settings over the file's values: what the analyzers use.
    public func effectiveProperties(of measurement: DLSMeasurement) -> SampleProperties {
        SampleSettingsResolver.effective(measurement, override: sampleSettings(for: measurement.id))
    }

    /// What a re-analysis of `measurement` stores as its own properties: the user's
    /// settings over the file's values, without water's reference values, which
    /// the result's resolver adds again at whatever temperature it ends up with.
    public func carriedProperties(of measurement: DLSMeasurement) -> SampleProperties {
        sampleSettings(for: measurement.id).overlaid(on: measurement.storedProperties)
    }

    public func analysisSettings(for measurement: DLSMeasurement) -> AnalysisSettings {
        SampleSettingsResolver.analysisSettings(effectiveProperties(of: measurement))
    }

    public func volumeNumberSource(for measurement: DLSMeasurement, weighting: DistributionWeighting? = nil) -> VolumeNumberSource {
        SampleSettingsResolver.volumeNumberSource(measurement, override: sampleSettings(for: measurement.id), weighting: weighting)
    }

    /// Re-analyzes a record with its settings and appends the result. The result
    /// carries the settings it was computed with as its own stored values, so
    /// opening it later shows and reuses them. The original is unchanged.
    /// Returns nil when `id` is not in the workspace.
    @discardableResult
    public mutating func addReanalysis(of id: DLSMeasurement.ID, using analyzer: some MeasurementAnalyzer) throws -> DLSMeasurement? {
        guard let measurement = self[id: id] else { return nil }
        let result = try Self.reanalysis(
            of: measurement,
            properties: effectiveProperties(of: measurement),
            carrying: carriedProperties(of: measurement),
            entered: sampleSettings(for: measurement.id),
            using: analyzer
        )
        measurements.append(result)
        return result
    }

    /// The record `addReanalysis` appends, without appending it, so the app can run
    /// a slow analyzer off the main actor and add the result afterwards.
    ///
    /// `carrying` is what the result stores as its own sample properties
    /// (`carriedProperties(of:)`); it defaults to `properties`. Pass the values
    /// without water's reference layer, so water's viscosity at this temperature
    /// is not frozen onto the result and a later temperature edit updates it.
    public static func reanalysis(
        of measurement: DLSMeasurement,
        properties: SampleProperties,
        carrying: SampleProperties? = nil,
        entered: SampleProperties = SampleProperties(),
        using analyzer: some MeasurementAnalyzer
    ) throws -> DLSMeasurement {
        let analysisSettings = SampleSettingsResolver.analysisSettings(properties)
        var result = try analyzer.reanalyze(measurement, settings: analysisSettings)
        var carried = carrying ?? properties
        // Cumulants and zeta write the temperature they used onto the record itself;
        // for analyzers that don't (Mie), an entered temperature is written there too,
        // so a later re-analysis of the result uses it.
        if let entered = properties.temperatureCelsius, result.temperatureCelsius == measurement.temperatureCelsius {
            result.temperatureCelsius = entered
        }
        carried.temperatureCelsius = nil
        // The cumulants fit range belongs to the record it was chosen on; a result
        // starts on the automatic range.
        carried.fitStartLagMicroseconds = nil
        carried.fitEndLagMicroseconds = nil
        // A zeta result writes the viscosity and dielectric constant it used onto
        // itself. Where those came only from water's reference values (nothing
        // entered or stored), drop them, so the result's resolver supplies water at
        // whatever temperature the result later gets.
        if var zeta = result.zeta, carrying != nil {
            if carried.viscosityMillipascalSeconds == nil, measurement.zeta?.dispersantViscosityCentipoise == nil {
                zeta.dispersantViscosityCentipoise = nil
            }
            if carried.dielectricConstant == nil, measurement.zeta?.dispersantDielectricConstant == nil {
                zeta.dispersantDielectricConstant = nil
            }
            result.zeta = zeta
        }
        result.sampleProperties = carried
        // Stamp provenance using the user-entered overrides so natural file jitter
        // across replicates does not split groups, while incompatible overrides never pool.
        result.reanalysis = Reanalysis(
            originalID: measurement.id,
            method: analyzer.name,
            settingsFingerprint: analyzer.relevantFingerprint(for: entered, settings: analysisSettings),
            algorithmVersion: analyzer.algorithmVersion,
            softwareVersion: DLSWorkspaceVersion.current,
            modelKey: analyzer.modelKey(for: analysisSettings)
        )
        return result
    }

    // MARK: Batch review

    public func reviewExclusion(for id: DLSMeasurement.ID) -> ReviewExclusion? {
        reviewExclusions[id]
    }

    /// Leaves records out of the batch review's statistics (`nil` counts them
    /// again). Returns the previous decisions so the change can be undone.
    @discardableResult
    public mutating func setReviewExclusion(
        _ exclusion: ReviewExclusion?,
        for ids: some Sequence<DLSMeasurement.ID>
    ) -> [DLSMeasurement.ID: ReviewExclusion?] {
        var previous: [DLSMeasurement.ID: ReviewExclusion?] = [:]
        for id in ids {
            previous[id] = reviewExclusions[id]
            reviewExclusions[id] = exclusion
        }
        return previous
    }

    /// Puts back what `setReviewExclusion` returned.
    public mutating func restoreReviewExclusions(_ previous: [DLSMeasurement.ID: ReviewExclusion?]) {
        for (id, exclusion) in previous {
            reviewExclusions[id] = exclusion
        }
    }

    // MARK: Finding

    /// Records whose names, file, record label or type contain every word of `query`.
    public func filtered(by query: String) -> [DLSMeasurement] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return measurements }
        return measurements.filter { m in
            let haystack = [m.displayName, m.sampleName, m.source.fileName, m.source.record, m.kind.displayName, m.comment ?? ""]
            return words.allSatisfy { word in haystack.contains { $0.localizedCaseInsensitiveContains(word) } }
        }
    }

    /// The sidebar sections for a grouping and search. Empty groups are dropped.
    public func groups(by grouping: SidebarGrouping, matching query: String = "") -> [MeasurementGroup] {
        let visible = filtered(by: query)
        switch grouping {
        case .none:
            return visible.isEmpty ? [] : [MeasurementGroup(id: "all", title: "Measurements", measurementIDs: visible.map(\.id))]
        case .file:
            return ordered(visible, key: { $0.source.fileName }, title: { $0 })
        case .type:
            return ordered(visible, key: { $0.kind.displayName }, title: { $0 })
        case .sample:
            // Averages sit with the replicates they came from; their name has no
            // replicate number, so grouping them by name would split the set.
            let averages = visible.filter(\.origin.isAverage)
            let replicates = ReplicateGrouping.groups(visible.filter { !$0.origin.isAverage }.map { ($0.id, $0.sampleName) })
            var groups = replicates.map { MeasurementGroup(id: "sample|\($0.id)", title: $0.name, measurementIDs: $0.memberIDs) }
            for average in averages {
                let key = "sample|\(ReplicateGrouping.parse(average.sampleName).stem.lowercased())"
                if let index = groups.firstIndex(where: { $0.id == key }) {
                    groups[index].measurementIDs.append(average.id)
                } else {
                    groups.append(MeasurementGroup(id: "sample|average|\(average.id)", title: average.sampleName, measurementIDs: [average.id]))
                }
            }
            return groups
        }
    }

    /// Replicate groups (two or more records) over the whole workspace, averages left out.
    ///
    /// A re-analysis analyzes a measurement that is already counted, so it never
    /// joins the measured records' group. Re-analyses made the same way form their
    /// own group ("S · Cumulants"), so their statistics stay available.
    public var replicateGroups: [ReplicateGroup] {
        let candidates = measurements.filter { !$0.origin.isAverage }
        // nil keys the measured records; each re-analysis method (and recipe) has its own key.
        var keys: [String?] = []
        var titles: [String: String] = [:]
        for m in candidates where !keys.contains(m.reanalysis?.replicateKey) {
            keys.append(m.reanalysis?.replicateKey)
            if let reanalysis = m.reanalysis {
                // Two runs of one recipe with different Sample Settings share a title;
                // number the later ones so the groups can be told apart.
                var title = reanalysis.replicateTitle
                var copy = 2
                while titles.values.contains(title) {
                    title = "\(reanalysis.replicateTitle) (\(copy))"
                    copy += 1
                }
                titles[reanalysis.replicateKey] = title
            }
        }
        // Measured records first, then each kind of re-analysis in order of appearance.
        if let index = keys.firstIndex(of: nil), index > 0 {
            keys.insert(keys.remove(at: index), at: 0)
        }
        return keys.flatMap { key in
            let members = ReplicateSummary.deduplicatingByRoot(
                candidates.filter { $0.reanalysis?.replicateKey == key },
                context: measurements
            )
            let groups = ReplicateGrouping.groups(members.map { ($0.id, $0.sampleName) }).filter { $0.memberIDs.count > 1 }
            guard let key else { return groups }
            let title = titles[key] ?? key
            return groups.map {
                ReplicateGroup(id: "\($0.id)|\(key.lowercased())", name: "\($0.name) · \(title)", memberIDs: $0.memberIDs)
            }
        }
    }

    private func ordered(
        _ list: [DLSMeasurement],
        key: (DLSMeasurement) -> String,
        title: (String) -> String
    ) -> [MeasurementGroup] {
        var order: [String] = []
        var members: [String: [DLSMeasurement.ID]] = [:]
        for m in list {
            let k = key(m)
            if members[k] == nil { order.append(k) }
            members[k, default: []].append(m.id)
        }
        return order.map { MeasurementGroup(id: "key|\($0)", title: title($0), measurementIDs: members[$0] ?? []) }
    }
}
