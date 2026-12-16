import ArgumentParser
import DLSWorkspace
import Foundation

/// One record as `dlskit info` lists it: the stored or re-analysed numbers, flat.
struct RecordSummary: Encodable {
    struct Peak: Encodable {
        var meanNm: Double
        var areaPercent: Double?
        var widthNm: Double?
    }

    var index: Int
    var id: String
    var name: String
    var sample: String
    var file: String
    var record: String
    var type: String
    /// measured, average or reanalysis.
    var origin: String
    /// How a re-analysis was made (an analyzer, or an edit in the Zetasizer software).
    var method: String?
    var measuredAtLocal: String?
    var temperatureC: Double?
    var zAverageNm: Double?
    var pdi: Double?
    var intercept: Double?
    var countRateKcps: Double?
    var peaks: [Peak]
    var zetaPotentialMv: Double?
    var mobility: Double?
    var conductivityMsCm: Double?
    var hasCorrelogram: Bool
    var distributions: [String]
    /// The worst quality finding: note, warning or problem; nil when clean.
    var quality: String?
    var qualityFlags: [String]
    var comment: String?

    init(_ m: DLSMeasurement, index: Int) {
        self.index = index
        id = m.id.uuidString
        name = m.displayName
        sample = m.sampleName
        file = m.source.fileName
        record = m.source.record
        type = m.kind.displayName
        origin = RecordText.origin(m)
        method = m.reanalysis?.method
        measuredAtLocal = m.measuredAtLocal
        temperatureC = m.temperatureCelsius
        zAverageNm = m.size?.zAverageNanometers
        pdi = m.size?.polydispersityIndex
        intercept = m.size?.intercept
        countRateKcps = m.size?.meanCountRateKilocountsPerSecond
        peaks = (m.size?.intensityPeaks ?? []).map { Peak(meanNm: $0.meanNanometers, areaPercent: $0.areaPercent, widthNm: $0.widthNanometers) }
        zetaPotentialMv = m.zeta?.zetaPotentialMillivolts
        mobility = m.zeta?.mobility
        conductivityMsCm = m.zeta?.conductivityMilliSiemensPerCentimeter
        hasCorrelogram = m.correlogram != nil
        distributions = DistributionWeighting.allCases.filter { m.distribution?.values($0)?.isEmpty == false }.map(\.rawValue)
        let findings = m.qualityFindings()
        quality = findings.map(\.severity).max().map(RecordText.severity)
        qualityFlags = findings.filter { $0.severity > .note }.map(\.title)
        comment = m.comment
    }
}

enum RecordText {
    static func origin(_ m: DLSMeasurement) -> String {
        m.origin.isAverage ? "average" : m.reanalysis != nil ? "reanalysis" : "measured"
    }

    static func severity(_ severity: QualitySeverity) -> String {
        switch severity {
        case .note: "note"
        case .warning: "warning"
        case .problem: "problem"
        }
    }

    /// REC3, or water.dts:REC3 when the records come from more than one file.
    static func label(_ m: DLSMeasurement, among all: [DLSMeasurement]) -> String {
        let files = Set(all.map(\.source.fileName))
        return files.count > 1 ? "\(m.source.fileName):\(m.source.record)" : m.source.record
    }
}

/// The records table: the Zetasizer records view's main columns.
enum RecordsTable {
    static func make(_ records: [DLSMeasurement], loaded: LoadedRecords, format: OutputFormat, title: String? = nil) -> TextTable {
        let rows = records.map { m -> [String] in
            let findings = m.qualityFindings().filter { $0.severity > .note }
            let qualityText = !findings.isEmpty
                ? findings.map(\.title).joined(separator: "; ")
                : (m.hasQualityChecks ? "ok" : "—")
            return [
                loaded.index(of: m.id).map(String.init) ?? "new",
                RecordText.label(m, among: loaded.all),
                m.kind.displayName,
                m.displayName,
                m.measuredAtLocal ?? "",
                Cell.value(m.temperatureCelsius, digits: 1, format: format),
                Cell.value(m.size?.zAverageNanometers, digits: 2, format: format),
                Cell.value(m.size?.polydispersityIndex, digits: 3, format: format),
                Cell.value(m.size?.intercept, digits: 3, format: format),
                Cell.value(m.size?.meanCountRateKilocountsPerSecond, digits: 1, format: format),
                Cell.value(m.zeta?.zetaPotentialMillivolts, digits: 2, format: format),
                qualityText,
            ]
        }
        return TextTable(
            title: title,
            header: ["#", "Record", "Type", "Sample", "Measured", "T (°C)", "Z-Ave (d.nm)", "PdI", "Intercept", "Count rate (kcps)", "ZP (mV)", "Quality"],
            numericColumns: [0, 5, 6, 7, 8, 9, 10],
            rows: rows
        )
    }
}

/// `--with-originals` and `--strict`, shared by the analysis commands.
struct AnalysisOutputOptions: ParsableArguments {
    @Flag(help: "Print every input record, unchanged, before the new ones, so the output is the whole workspace.")
    var withOriginals = false

    @Flag(help: "Fail when any selected record cannot be analysed, instead of skipping it with a warning.")
    var strict = false
}

/// Runs an analyzer the way the app does: each selected record is re-analysed with
/// `Workspace.addReanalysis`, which resolves its settings with
/// `SampleSettingsResolver` and appends a new record. The originals are never changed.
enum AnalysisRunner {
    struct Run {
        var workspace: Workspace
        var results: [DLSMeasurement]
    }

    static func run(
        _ analyzer: some MeasurementAnalyzer,
        loaded: LoadedRecords,
        override: SampleProperties,
        useWater: Bool,
        waterNeeds: SampleOverrides.WaterNeeds = .size,
        strict: Bool,
        in context: CLIContext
    ) throws -> Run {
        var workspace = Workspace(measurements: loaded.all)
        let ids = loaded.selected.map(\.id)
        var results: [DLSMeasurement] = []
        var failures: [(label: String, message: String)] = []
        for id in ids {
            guard let measurement = workspace[id: id] else { continue }
            do {
                try SampleOverrides.apply(override, useWater: useWater, waterNeeds: waterNeeds, to: id, in: &workspace)
                if let result = try workspace.addReanalysis(of: id, using: analyzer) { results.append(result) }
            } catch {
                failures.append((RecordText.label(measurement, among: loaded.all), ErrorMessages.describe(error)))
            }
        }
        guard !failures.isEmpty else { return Run(workspace: workspace, results: results) }
        // One line per reason, so a file of 74 averages does not print 74 warnings.
        var reasons: [String] = []
        var labels: [String: [String]] = [:]
        for failure in failures {
            if labels[failure.message] == nil { reasons.append(failure.message) }
            labels[failure.message, default: []].append(failure.label)
        }
        let lines = reasons.map { reason -> String in
            let list = labels[reason] ?? []
            let shown = list.prefix(8).joined(separator: "; ") + (list.count > 8 ? "; …" : "")
            return "\(list.count) record\(list.count == 1 ? "" : "s") (\(shown)): \(reason)"
        }
        if results.isEmpty || strict {
            if failures.count == 1 { throw CLIError("\(failures[0].label): \(failures[0].message)") }
            throw CLIError("\(analyzer.name) failed on " + lines.joined(separator: "\n"))
        }
        for line in lines { context.warn("\(analyzer.name) skipped \(line)") }
        return Run(workspace: workspace, results: results)
    }

    /// The records an analysis command prints.
    static func output(_ run: Run, loaded: LoadedRecords, options: AnalysisOutputOptions) -> [DLSMeasurement] {
        options.withOriginals ? loaded.all + run.results : run.results
    }
}
