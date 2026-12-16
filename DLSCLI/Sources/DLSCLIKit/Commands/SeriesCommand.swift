import ArgumentParser
import DLSAnalysis
import DLSWorkspace
import Foundation

enum SeriesYArgument: String, ExpressibleByArgument, CaseIterable {
    case countrate
    case D

    var response: SeriesResponse {
        switch self {
        case .countrate: .countRate
        case .D: .diffusion
        }
    }
}

/// `dlskit series`: a concentration series, with the dilute D(c) fit and a
/// transition breakpoint (ConcentrationSeries.swift, ConcentrationAnalysis.swift).
struct SeriesCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "series",
        abstract: "Fit a concentration series: D(c) = D0(1 + kD c) over a dilute range, and a two-segment transition against log c.",
        discussion: """
        Concentrations come from --concentration LABEL=VALUE, or from the sample \
        names ("DTAB_0.01M_NaCl_2.5_mgmL 1" → 2.5 mg/mL). A value read from a name is \
        only a suggestion: it is listed as "from name" and left out of the fits until \
        --confirm-names accepts every suggestion. Mass and molar units are never \
        converted into each other. With several records, leading name tokens they all \
        share ("DDM_2_") are set aside before reading, so "DDM_2_10^-8_mgmL" reads as \
        10^-8 mg/mL there.

        Each concentration's independent measured records give mean ± SD of D (from \
        the Z-average, the record's temperature and viscosity), Z-average, derived \
        (attenuation-corrected) count rate and PdI; averages and re-analyses are left out. \
        When records lack a stored viscosity (such as text exports), pass --viscosity, \
        --temperature, --dispersant or --use-water so D(c) = D0(1 + kD c) can be fitted. \
        D(c) is fitted by weighted \
        least squares over --range (default: every concentration). The transition fit \
        is a continuous two-segment line of --y against log10(c), with the breakpoint \
        profiled between the 2nd and the (n − 2)th concentration. It reports a \
        "transition concentration", not proof of micellization, and says "no clear \
        transition" when two segments barely beat one line or the interval is wide.

          dlskit series SDS_0.015M_NaCl.dts -f table
          dlskit series SDS_0.015M_NaCl.dts --confirm-names --y D --range 0.8:1.0 -f table
          dlskit series export.txt --confirm-names --use-water -f csv
          dlskit series runs/ --concentration REC1=0.5 --concentration REC2=1 --unit mM
        """
    )

    @OptionGroup var input: InputOptions
    @Flag(name: .customLong("confirm-names"), help: "Accept every concentration suggested from a sample name.")
    var confirmNames = false
    @Option(name: .customLong("concentration"), help: ArgumentHelp(
        "A record's concentration, LABEL=VALUE in --unit (repeatable). LABEL is as for --record. Overrides a name.",
        valueName: "label=value"
    ))
    var concentrations: [String] = []
    @Option(help: ArgumentHelp("Concentration unit: mg/mL, mM, M or % (w/v). Default: the unit most entries use.", valueName: "unit"))
    var unit: String?
    @Option(name: .customLong("y"), help: "What the transition fit uses: countrate (derived, attenuation-corrected count rate) or D (diffusion coefficient).")
    var y: SeriesYArgument = .countrate
    @Option(name: .customLong("range"), help: ArgumentHelp("Dilute range LOW:HIGH for the D(c) fit, in the series unit.", valueName: "low:high"))
    var range: String?
    @OptionGroup(title: "Sample settings") var dispersant: DispersantOptions
    @OptionGroup var output: OutputOptions

    static func range(_ text: String) -> ClosedRange<Double>? {
        let parts = text.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let a = Double(parts[0]), let b = Double(parts[1]), a.isFinite, b.isFinite, a >= 0, b >= 0, a != b else { return nil }
        return min(a, b)...max(a, b)
    }

    func validate() throws {
        if let unit, ConcentrationUnit(text: unit) == nil {
            throw ValidationError("--unit \(unit): use mg/mL, mM, M or %.")
        }
        if let range, Self.range(range) == nil {
            throw ValidationError("--range \(range): write two concentrations as LOW:HIGH, such as 0.5:2.")
        }
        for item in concentrations {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2,
                  !parts[0].trimmingCharacters(in: .whitespaces).isEmpty,
                  let value = Double(parts[1].trimmingCharacters(in: .whitespaces)),
                  value.isFinite, value >= 0 else {
                throw ValidationError("--concentration \(item): write LABEL=VALUE, such as REC3=2.5.")
            }
        }
    }

    // MARK: JSON

    struct Entry: Encodable {
        var index: Int
        var file: String
        var record: String
        var name: String
        var concentration: Double?
        var unit: String?
        /// "confirmed", "from name", or nil when there is none.
        var status: String?
        var matchedText: String?
        var note: String?
    }

    struct Statistic: Encodable {
        var mean: Double
        var standardDeviation: Double?
        var count: Int
        init?(_ s: SummaryStatistics?) {
            guard let s else { return nil }
            mean = s.mean; standardDeviation = s.standardDeviation; count = s.count
        }
    }

    struct Level: Encodable {
        var concentration: Double
        var records: [String]
        var diffusionUm2PerS: Statistic?
        var zAverageNm: Statistic?
        /// Derived (attenuation-corrected) count rate.
        var derivedCountRateKcps: Statistic?
        /// Stored mean count rate, at each record's own attenuator.
        var meanCountRateKcps: Statistic?
        var pdi: Statistic?
        var temperatureC: Statistic?
    }

    struct Exclusion: Encodable {
        var index: Int
        var record: String
        var reason: String
    }

    struct Residual: Encodable {
        var concentration: Double
        var observed: Double
        var fitted: Double
        var residual: Double
    }

    struct Dilute: Encodable {
        var quantity: String
        var quantityUnit: String
        var concentrationRange: [Double]
        var intercept: Double
        var interceptStandardError: Double?
        var slope: Double
        var slopeStandardError: Double?
        /// kD (or k for a Z-average fit), in `relativeSlopeUnit`.
        var relativeSlope: Double
        var relativeSlopeStandardError: Double?
        var relativeSlopeUnit: String
        var weighted: Bool
        var degreesOfFreedom: Int
        var infiniteDilutionDiameterNm: Double?
        var infiniteDilutionDiameterStandardError: Double?
        var referenceTemperatureC: Double?
        var referenceViscosityMPaS: Double?
        var residuals: [Residual]
        var notes: [String]
    }

    struct Transition: Encodable {
        var quantity: String
        var quantityUnit: String
        var transitionConcentration: Double
        var interval: [Double]
        var confidenceLevel: Double
        var intervalReachesLowerEnd: Bool
        var intervalReachesUpperEnd: Bool
        var searchRange: [Double]
        var slopeBelowPerDecade: Double
        var slopeAbovePerDecade: Double
        var oneSegmentSSE: Double
        var twoSegmentSSE: Double
        var fStatistic: Double
        var nominalPValue: Double
        var deltaAIC: Double
        var observations: Int
        var concentrations: Int
        var clearTransition: Bool
        var verdict: String
    }

    struct Report: Encodable {
        var unit: String
        var y: String
        var entries: [Entry]
        var levels: [Level]
        var excluded: [Exclusion]
        var dilute: Dilute?
        var diluteError: String?
        var transition: Transition?
        var transitionError: String?
        var notes: [String]
    }

    // MARK: Run

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        let chosenUnit = unit.flatMap(ConcentrationUnit.init(text:))
        var series = ConcentrationSeries()
        series.suggestFromNames(loaded.selected)
        for item in concentrations {
            let parts = item.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            let matches = loaded.selected.filter { InputOptions.matches($0, label: parts[0]) }
            guard !matches.isEmpty else { throw CLIError("No selected record matches --concentration \(item).") }
            for m in matches {
                series.setConcentration(Double(parts[1])!, unit: chosenUnit ?? .milligramsPerMilliliter, for: m.id)
            }
        }
        if confirmNames { series.confirmAll() }
        let waiting = series.suggestedEntries.count
        if waiting > 0 {
            context.warn("\(waiting) concentration\(waiting == 1 ? "" : "s") suggested from sample names and not used; check them and pass --confirm-names to fit them.")
        }

        var options = ConcentrationSeriesOptions(unit: chosenUnit, response: y.response)
        options.diluteRange = range.flatMap(Self.range)
        var workspace = Workspace(measurements: loaded.all)
        var override = SampleProperties()
        dispersant.apply(to: &override)
        if !override.isEmpty || dispersant.useWater {
            for id in loaded.selected.map(\.id) {
                guard let measurement = workspace[id: id] else { continue }
                do {
                    try SampleOverrides.apply(override, useWater: dispersant.useWater, waterNeeds: .diffusion, to: id, in: &workspace)
                } catch {
                    context.warn("\(RecordText.label(measurement, among: loaded.all)): \(ErrorMessages.describe(error))")
                }
            }
        }
        let result = ConcentrationSeriesAnalysis.analyze(series, in: workspace, recordIDs: loaded.selected.map(\.id), options: options)
        if let error = result.transitionError, result.transition == nil, !result.levels.isEmpty {
            context.warn("transition fit: \(error)")
        }

        let report = makeReport(result, series: series, loaded: loaded)
        if output.format == .csv || output.format == .tsv {
            try output.emit(report, tables: [tidyTable(report, loaded: loaded)], in: context)
        } else {
            try output.emit(report, tables: tables(report, result: result, loaded: loaded), in: context)
        }
    }

    private func label(_ id: DLSMeasurement.ID, _ loaded: LoadedRecords) -> String {
        loaded.all.first { $0.id == id }.map { RecordText.label($0, among: loaded.all) } ?? id.uuidString
    }

    private func makeReport(_ result: ConcentrationSeriesResult, series: ConcentrationSeries, loaded: LoadedRecords) -> Report {
        let entries = loaded.selected.map { m -> Entry in
            let e = series[m.id]
            return Entry(
                index: loaded.index(of: m.id) ?? 0, file: m.source.fileName, record: m.source.record, name: m.displayName,
                concentration: e?.value, unit: e?.unit.symbol,
                status: e.map { $0.isConfirmed ? "confirmed" : "from name" },
                matchedText: e?.matchedText, note: e?.note
            )
        }
        let levels = result.levels.map { level in
            Level(
                concentration: level.concentration,
                records: level.recordIDs.map { label($0, loaded) },
                diffusionUm2PerS: Statistic(level.diffusion),
                zAverageNm: Statistic(level.zAverage),
                derivedCountRateKcps: Statistic(level.countRate),
                meanCountRateKcps: Statistic(level.meanCountRate),
                pdi: Statistic(level.polydispersity),
                temperatureC: Statistic(level.temperature)
            )
        }
        let dilute = result.dilute.map { fit in
            Dilute(
                quantity: result.diluteQuantity.rawValue, quantityUnit: result.diluteQuantity.unit,
                concentrationRange: [fit.concentrationRange.lowerBound, fit.concentrationRange.upperBound],
                intercept: fit.intercept, interceptStandardError: fit.interceptStandardError,
                slope: fit.slope, slopeStandardError: fit.slopeStandardError,
                relativeSlope: fit.relativeSlope, relativeSlopeStandardError: fit.relativeSlopeStandardError,
                relativeSlopeUnit: result.unit.inverseSymbol,
                weighted: fit.isWeighted, degreesOfFreedom: fit.degreesOfFreedom,
                infiniteDilutionDiameterNm: result.infiniteDilutionDiameterNanometers,
                infiniteDilutionDiameterStandardError: result.infiniteDilutionDiameterStandardError,
                referenceTemperatureC: result.referenceTemperatureCelsius,
                referenceViscosityMPaS: result.referenceViscosityMillipascalSeconds,
                residuals: fit.residuals.map { Residual(concentration: $0.concentration, observed: $0.observed, fitted: $0.fitted, residual: $0.residual) },
                notes: fit.notes
            )
        }
        let transition = result.transition.map { t in
            Transition(
                quantity: result.transitionQuantity.rawValue, quantityUnit: result.transitionQuantity.unit,
                transitionConcentration: t.breakpointConcentration,
                interval: [t.intervalConcentration.lowerBound, t.intervalConcentration.upperBound],
                confidenceLevel: t.confidenceLevel,
                intervalReachesLowerEnd: t.intervalReachesLowerEnd, intervalReachesUpperEnd: t.intervalReachesUpperEnd,
                searchRange: [pow(10, t.searchRangeLog10.lowerBound), pow(10, t.searchRangeLog10.upperBound)],
                slopeBelowPerDecade: t.slopeBelow, slopeAbovePerDecade: t.slopeAbove,
                oneSegmentSSE: t.oneSegmentSumOfSquares, twoSegmentSSE: t.twoSegmentSumOfSquares,
                fStatistic: t.fStatistic, nominalPValue: t.nominalPValue, deltaAIC: t.deltaAIC,
                observations: t.observationCount, concentrations: t.concentrationCount,
                clearTransition: t.isClearTransition, verdict: t.verdict
            )
        }
        return Report(
            unit: result.unit.symbol,
            y: y.rawValue,
            entries: entries,
            levels: levels,
            excluded: result.excluded.map { Exclusion(index: loaded.index(of: $0.recordID) ?? 0, record: label($0.recordID, loaded), reason: $0.reason) },
            dilute: dilute,
            diluteError: result.diluteError,
            transition: transition,
            transitionError: result.transitionError,
            notes: result.notes
        )
    }

    private func tables(_ report: Report, result: ConcentrationSeriesResult, loaded: LoadedRecords) -> [TextTable] {
        let f = output.format
        func number(_ value: Double?, _ digits: Int) -> String { Cell.value(value, digits: digits, format: f) }
        func meanSD(_ s: Statistic?, _ digits: Int) -> [String] { [number(s?.mean, digits), number(s?.standardDeviation, digits)] }
        func concentration(_ value: Double) -> String { f == .table ? String(format: "%.4g", value) : String(value) }
        let entries = TextTable(
            title: "Concentrations",
            header: ["#", "Record", "Sample", "Concentration", "Unit", "Status", "Note"],
            numericColumns: [0, 3],
            // `entries` follows `loaded.selected`, one per record.
            rows: zip(loaded.selected, report.entries).map { m, e in
                [String(e.index), RecordText.label(m, among: loaded.all),
                 e.name, e.concentration.map(concentration) ?? "", e.unit ?? "", e.status ?? "none", e.note ?? ""]
            }
        )
        let levels = TextTable(
            title: "Levels (\(report.unit))",
            header: ["c", "n", "D (µm²/s)", "SD", "Z-Ave (d.nm)", "SD", "Derived rate (kcps)", "SD", "PdI", "SD", "T (°C)"],
            numericColumns: Set(0...10),
            rows: report.levels.map { level in
                [concentration(level.concentration), String(level.records.count)]
                    + meanSD(level.diffusionUm2PerS, 3) + meanSD(level.zAverageNm, 2) + meanSD(level.derivedCountRateKcps, 1)
                    + meanSD(level.pdi, 3) + [number(level.temperatureC?.mean, 1)]
            }
        )
        var fitRows: [[String]] = []
        if let d = report.dilute {
            let isD = d.quantity == SeriesQuantity.diffusion.rawValue
            fitRows.append(["Dilute fit", "range", "\(concentration(d.concentrationRange[0]))–\(concentration(d.concentrationRange[1])) \(report.unit)"])
            fitRows.append(["Dilute fit", isD ? "D0 (µm²/s)" : "d0 (d.nm)", plusMinus(d.intercept, d.interceptStandardError, 4)])
            fitRows.append(["Dilute fit", isD ? "kD (\(d.relativeSlopeUnit))" : "k (\(d.relativeSlopeUnit))", plusMinus(d.relativeSlope, d.relativeSlopeStandardError, 4)])
            fitRows.append(["Dilute fit", "d at infinite dilution (nm)", plusMinus(d.infiniteDilutionDiameterNm, d.infiniteDilutionDiameterStandardError, 4)])
            fitRows.append(["Dilute fit", "weighted", d.weighted ? "yes (n/SD²)" : "no"])
        } else if let error = report.diluteError {
            fitRows.append(["Dilute fit", "not fitted", error])
        }
        if let t = report.transition {
            fitRows.append(["Transition (\(t.quantity))", "transition concentration (\(report.unit))", concentration(t.transitionConcentration)])
            fitRows.append(["Transition (\(t.quantity))", "\(Int((t.confidenceLevel * 100).rounded()))% interval",
                            "\(t.intervalReachesLowerEnd ? "≤ " : "")\(concentration(t.interval[0])) – \(t.intervalReachesUpperEnd ? "≥ " : "")\(concentration(t.interval[1]))"])
            fitRows.append(["Transition (\(t.quantity))", "F (2, \(t.observations - 4)), nominal p", "\(String(format: "%.3g", t.fStatistic)), \(String(format: "%.3g", t.nominalPValue))"])
            fitRows.append(["Transition (\(t.quantity))", "verdict", t.verdict])
        } else if let error = report.transitionError {
            fitRows.append(["Transition", "not fitted", error])
        }
        for note in report.notes { fitRows.append(["Note", "", note]) }
        let fits = TextTable(title: "Fits", header: ["Fit", "Value", "Result"], rows: fitRows)
        return [entries, levels, fits]
    }

    /// Single-schema tidy CSV/TSV with a `section` column so spreadsheet and data-frame
    /// parsers read one consistent header at full precision without mangling negative numbers.
    private func tidyTable(_ report: Report, loaded: LoadedRecords) -> TextTable {
        func num(_ value: Double?) -> String {
            guard let value, value.isFinite else { return "" }
            return String(value)
        }
        var rows: [[String]] = []
        // Section 1: per-record concentration entries
        for (m, e) in zip(loaded.selected, report.entries) {
            rows.append([
                "entry",
                RecordText.label(m, among: loaded.all),
                e.name,
                num(e.concentration),
                e.unit ?? "",
                "",
                "",
                "",
                "",
                "",
                e.status ?? "none",
                e.note ?? "",
            ])
        }
        // Section 2: per-concentration level statistics
        for level in report.levels {
            let records = level.records.joined(separator: "; ")
            let c = num(level.concentration)
            let metrics: [(key: String, label: String, unit: String, stat: Statistic?)] = [
                ("diffusion", "D", "µm²/s", level.diffusionUm2PerS),
                ("z_average", "Z-Ave", "d.nm", level.zAverageNm),
                ("derived_count_rate", "Derived rate", "kcps", level.derivedCountRateKcps),
                ("mean_count_rate", "Mean rate", "kcps", level.meanCountRateKcps),
                ("pdi", "PdI", "", level.pdi),
                ("temperature", "T", "°C", level.temperatureC),
            ]
            for metric in metrics {
                guard let stat = metric.stat else { continue }
                rows.append([
                    "level",
                    metric.key,
                    metric.label,
                    c,
                    metric.unit,
                    String(stat.count),
                    num(stat.mean),
                    num(stat.standardDeviation),
                    "",
                    "",
                    "",
                    records,
                ])
            }
        }
        // Section 3: dilute fit
        if let d = report.dilute {
            let isD = d.quantity == SeriesQuantity.diffusion.rawValue
            rows.append(["dilute", "range", "Dilute range", "", report.unit, String(d.degreesOfFreedom), "", "", num(d.concentrationRange[0]), num(d.concentrationRange[1]), d.weighted ? "weighted" : "unweighted", d.weighted ? "n/SD²" : ""])
            rows.append(["dilute", isD ? "D0" : "d0", isD ? "Intercept D0" : "Intercept d0", "", d.quantityUnit, String(d.degreesOfFreedom), num(d.intercept), num(d.interceptStandardError), "", "", "", ""])
            rows.append(["dilute", "slope", "Slope", "", "\(d.quantityUnit)/(\(report.unit))", String(d.degreesOfFreedom), num(d.slope), num(d.slopeStandardError), "", "", "", ""])
            rows.append(["dilute", isD ? "kD" : "k", isD ? "Interaction parameter kD" : "Relative slope k", "", d.relativeSlopeUnit, String(d.degreesOfFreedom), num(d.relativeSlope), num(d.relativeSlopeStandardError), "", "", "", ""])
            if let dInf = d.infiniteDilutionDiameterNm {
                rows.append(["dilute", "d_inf", "Diameter at infinite dilution", "", "nm", "", num(dInf), num(d.infiniteDilutionDiameterStandardError), "", "", "", ""])
            }
        } else if let error = report.diluteError {
            rows.append(["dilute", "error", "Dilute fit", "", "", "", "", "", "", "", "not fitted", error])
        }
        // Section 4: transition fit
        if let t = report.transition {
            var bounds: [String] = []
            if t.intervalReachesLowerEnd { bounds.append("lower bound reaches search limit") }
            if t.intervalReachesUpperEnd { bounds.append("upper bound reaches search limit") }
            let detail = ([t.verdict] + bounds).joined(separator: "; ")
            rows.append(["transition", "transition_concentration", "Transition (\(t.quantity))", "", report.unit, String(t.observations), num(t.transitionConcentration), "", num(t.interval[0]), num(t.interval[1]), t.clearTransition ? "clear" : "no clear transition", detail])
            rows.append(["transition", "slope_below", "Slope below transition", "", "\(t.quantityUnit)/decade", String(t.observations), num(t.slopeBelowPerDecade), "", "", "", "", ""])
            rows.append(["transition", "slope_above", "Slope above transition", "", "\(t.quantityUnit)/decade", String(t.observations), num(t.slopeAbovePerDecade), "", "", "", "", ""])
            rows.append(["transition", "f_statistic", "F statistic", "", "", String(t.observations - 4), num(t.fStatistic), "", "", "", "", ""])
            rows.append(["transition", "nominal_p", "Nominal p-value", "", "", String(t.observations - 4), num(t.nominalPValue), "", "", "", "", ""])
            rows.append(["transition", "delta_aic", "Delta AIC", "", "", String(t.observations), num(t.deltaAIC), "", "", "", "", ""])
        } else if let error = report.transitionError {
            rows.append(["transition", "error", "Transition fit", "", "", "", "", "", "", "", "not fitted", error])
        }
        // Section 5: notes
        for note in report.notes {
            rows.append(["note", "note", "", "", "", "", "", "", "", "", "", note])
        }
        return TextTable(
            header: ["section", "key", "label", "concentration", "unit", "n", "value", "error", "lower", "upper", "status", "detail"],
            numericColumns: [3, 5, 6, 7, 8, 9],
            rows: rows
        )
    }

    private func plusMinus(_ value: Double?, _ error: Double?, _ digits: Int) -> String {
        guard let value, value.isFinite else { return "" }
        let v = String(format: "%.\(digits)g", value)
        guard let error, error.isFinite else { return v }
        return "\(v) ± \(String(format: "%.2g", error))"
    }
}
