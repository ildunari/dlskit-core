import DLSAnalysis
import Foundation

/// How far each Stokes–Einstein input might be off, as ± ranges around the value
/// the fit used. These are plausible ranges the user can edit, not measured
/// standard uncertainties, so the report treats them as a sensitivity sweep and
/// never as a confidence interval.
public struct SettingRanges: Sendable, Hashable, Codable {
    /// ± °C.
    public var temperatureCelsius: Double
    /// ± percent of the viscosity at the nominal temperature.
    public var viscosityPercent: Double
    /// ± refractive index units.
    public var dispersantRefractiveIndex: Double
    /// ± nm.
    public var wavelengthNanometers: Double
    /// ± degrees.
    public var scatteringAngleDegrees: Double

    public init(
        temperatureCelsius: Double = 0.5,
        viscosityPercent: Double = 5,
        dispersantRefractiveIndex: Double = 0.002,
        wavelengthNanometers: Double = 1,
        scatteringAngleDegrees: Double = 1
    ) {
        self.temperatureCelsius = temperatureCelsius
        self.viscosityPercent = viscosityPercent
        self.dispersantRefractiveIndex = dispersantRefractiveIndex
        self.wavelengthNanometers = wavelengthNanometers
        self.scatteringAngleDegrees = scatteringAngleDegrees
    }

    /// The starting ranges for a record. Pure water's viscosity is known to well
    /// under 1% from tables (Malvern's 0.8872 cP and the CRC 0.890 cP at 25 °C
    /// differ by 0.3%); a typed viscosity for any other dispersant gets 5%.
    /// ±0.5 °C allows for a cell that has not fully equilibrated; the instrument's
    /// own temperature control is tighter than that.
    public static func defaults(for inputs: CumulantsInputs) -> SettingRanges {
        SettingRanges(viscosityPercent: inputs.dispersantIsWater ? 1 : 5)
    }

    /// The settings the report sweeps, in display order.
    public static let settings: [SampleSetting] = [
        .temperature, .viscosity, .dispersantRefractiveIndex, .wavelength, .scatteringAngle,
    ]

    /// The ± range of `setting`, in `unit(for:)`. Zero for settings not swept.
    public subscript(setting: SampleSetting) -> Double {
        get {
            switch setting {
            case .temperature: temperatureCelsius
            case .viscosity: viscosityPercent
            case .dispersantRefractiveIndex: dispersantRefractiveIndex
            case .wavelength: wavelengthNanometers
            case .scatteringAngle: scatteringAngleDegrees
            default: 0
            }
        }
        set {
            switch setting {
            case .temperature: temperatureCelsius = newValue
            case .viscosity: viscosityPercent = newValue
            case .dispersantRefractiveIndex: dispersantRefractiveIndex = newValue
            case .wavelength: wavelengthNanometers = newValue
            case .scatteringAngle: scatteringAngleDegrees = newValue
            default: break
            }
        }
    }

    /// The unit a range is typed in: percent for viscosity, the setting's own unit
    /// otherwise.
    public static func unit(for setting: SampleSetting) -> String {
        setting == .viscosity ? "%" : setting.unit
    }
}

/// How the Z-average moves when one setting is moved to each end of its range.
public struct SettingSensitivity: Sendable, Hashable, Identifiable {
    public var setting: SampleSetting
    /// The value the fit used, in the setting's display unit (viscosity in mPa·s).
    public var nominal: Double
    /// The ± range, in `SettingRanges.unit(for:)`.
    public var range: Double
    /// The Z-average with the setting at `nominal − range` and `nominal + range`.
    public var lowZAverageNanometers: Double
    public var highZAverageNanometers: Double
    /// The larger of the two changes, as a percentage of the reference Z-average.
    public var shiftPercent: Double
    /// The first-order estimate of the same change (`StokesEinsteinSensitivity`),
    /// kept so the exact sweep can be checked against the equation.
    public var linearShiftPercent: Double
    /// What the row includes or leaves out, such as the viscosity coupling.
    public var note: String?

    public var id: SampleSetting { setting }
}

/// The fit's own statistical uncertainty, conditional on the settings and on the
/// fit's channel-noise model.
public struct FitNoiseUncertainty: Sendable, Hashable {
    public var zAverageStandardErrorNanometers: Double
    public var polydispersityStandardError: Double
    /// Percentile 95% intervals from the bootstrap, when it ran.
    public var zAverageInterval95: ClosedRange<Double>?
    public var polydispersityInterval95: ClosedRange<Double>?
    public var bootstrapSuccessful: Int
    public var bootstrapRequested: Int
    public var fittedChannels: ClosedRange<Int>
    /// Messages from the fit's quality flags.
    public var qualityMessages: [String]

    /// The farther end of the 95% interval from `reference`, as a percentage of it:
    /// the bootstrap's when it ran (which can be lopsided around the fit), else
    /// 1.96 covariance standard errors.
    func halfWidthPercent(of reference: Double) -> Double {
        if let interval = zAverageInterval95 {
            return max(abs(interval.upperBound - reference), abs(reference - interval.lowerBound)) / reference * 100
        }
        return 1.96 * zAverageStandardErrorNanometers / reference * 100
    }
}

/// One alternative cumulants fit of the same curve.
public struct AnalysisChoiceOutcome: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var zAverageNanometers: Double?
    public var polydispersityIndex: Double?
    /// Why this fit failed, when it did.
    public var failure: String?
}

/// One kind of uncertainty in the report's summary, as ± percent of the Z-average.
/// The kinds answer different questions, so the report lists them side by side
/// and never adds them into one total.
public struct UncertaintyComponent: Sendable, Hashable, Identifiable {
    public enum Kind: String, Sendable, Hashable, CaseIterable {
        case fitNoise, settings, analysisChoices, repeats
    }

    public var kind: Kind
    public var percent: Double
    /// What the number means, in a sentence.
    public var meaning: String

    public var id: Kind { kind }

    public var title: String {
        switch kind {
        case .fitNoise: "Fit noise"
        case .settings: "Sample settings"
        case .analysisChoices: "Fit choices"
        case .repeats: "Repeat measurements"
        }
    }
}

/// Where the Z-average a report is built around comes from.
public enum UncertaintyReference: String, Sendable, Hashable {
    /// A fresh cumulants fit of the stored correlogram with the current settings.
    case refit
    /// The record's stored Z-average; the curve can't be fitted.
    case stored
}

/// How much a record's Z-average could move, split by cause: the fit's noise,
/// the sample settings, the fit's own choices, and repeat measurements.
public struct SizeUncertaintyReport: Sendable, Equatable {
    public var reference: UncertaintyReference
    public var zAverageNanometers: Double
    public var polydispersityIndex: Double?
    public var inputs: CumulantsInputs
    public var ranges: SettingRanges
    public var fitNoise: FitNoiseUncertainty?
    public var settings: [SettingSensitivity]
    public var analysisChoices: [AnalysisChoiceOutcome]
    /// Z-averages of the record's repeat measurements, when it has two or more.
    public var repeats: SummaryStatistics?
    /// Parts of the report that could not be worked out, and why.
    public var notAssessed: [String]

    /// The summary, largest first.
    public var components: [UncertaintyComponent] {
        var list: [UncertaintyComponent] = []
        if let fitNoise {
            let basis = fitNoise.zAverageInterval95 != nil ? "The farther end of the 95% bootstrap interval" : "1.96 standard errors from the fit"
            let meaning = basis + ", assuming independent noise in each correlator channel. Real correlator noise is often correlated between neighboring channels, which makes this too narrow."
            list.append(UncertaintyComponent(kind: .fitNoise, percent: fitNoise.halfWidthPercent(of: zAverageNanometers), meaning: meaning))
        }
        if !settings.isEmpty {
            list.append(UncertaintyComponent(
                kind: .settings,
                percent: settingsEnvelopePercent,
                meaning: "The change if every setting were off by its full range in the direction that moves the size most. A worst case, not a confidence interval."
            ))
        }
        if let spread = analysisChoiceSpreadPercent {
            let count = analysisChoices.filter { $0.zAverageNanometers != nil }.count
            list.append(UncertaintyComponent(
                kind: .analysisChoices,
                percent: spread,
                meaning: "The largest change across \(count) alternative cumulants fits of the same curve."
            ))
        }
        if let repeats, let rsd = repeats.relativeStandardDeviationPercent {
            list.append(UncertaintyComponent(
                kind: .repeats,
                percent: rsd,
                meaning: "Relative SD of \(repeats.count) repeat measurements. With so few repeats the SD itself is uncertain by about ±\(Int((100 / (2 * Double(repeats.count - 1)).squareRoot()).rounded()))%."
            ))
        }
        return list.sorted { $0.percent > $1.percent }
    }

    /// Plain conclusions from comparing the components.
    public var observations: [String] {
        var notes: [String] = []
        let byKind = Dictionary(uniqueKeysWithValues: components.map { ($0.kind, $0.percent) })
        // The fit's 95% half-width is about 2 SD, so compare SD to SD.
        if let repeats = byKind[.repeats], let fit = byKind[.fitNoise], repeats > fit / 1.96 * 2 {
            notes.append("The repeats scatter more than twice as much as the fit's noise predicts, so the fit's interval understates this sample's real variation. Use the repeats.")
        }
        if let largest = settings.max(by: { $0.shiftPercent < $1.shiftPercent }) {
            let name = largest.setting.longName.prefix(1).uppercased() + largest.setting.longName.dropFirst()
            let percent = largest.shiftPercent.formatted(.number.precision(.fractionLength(1)))
            notes.append("\(name) is the setting that moves the size most (up to \(percent)%).")
        }
        if polydispersityIndex != nil, !self.settings.isEmpty {
            notes.append("PdI does not depend on these settings; only the fit choices and the fit's noise move it.")
        }
        return notes
    }

    /// The sum of each setting's largest shift: to first order, the worst corner
    /// of the ranges.
    public var settingsEnvelopePercent: Double {
        settings.reduce(0) { $0 + $1.shiftPercent }
    }

    /// The largest Z-average change across the alternative fits, or nil when none ran.
    public var analysisChoiceSpreadPercent: Double? {
        let shifts = analysisChoices.compactMap(\.zAverageNanometers).map { abs($0 - zAverageNanometers) / zAverageNanometers * 100 }
        return shifts.max()
    }

    /// The largest Polydispersity change across the alternative fits.
    public var analysisChoicePolydispersitySpread: Double? {
        guard let polydispersityIndex else { return nil }
        return analysisChoices.compactMap(\.polydispersityIndex).map { abs($0 - polydispersityIndex) }.max()
    }
}

public enum SizeUncertaintyError: Error, Equatable, Sendable {
    /// Neither a fittable correlogram nor a stored Z-average.
    case noSize
}

extension SizeUncertaintyError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noSize: "The record has no Z-average and no correlogram to fit."
        }
    }
}

/// Builds `SizeUncertaintyReport`s.
public enum SizeUncertaintyAnalysis {
    /// A report for `measurement` with `settings` (the same `AnalysisSettings`
    /// a cumulants re-analysis would use).
    ///
    /// With a verified correlogram on a measured record, the report refits the
    /// curve with `analyzer`'s options, keeps the fit's covariance and bootstrap,
    /// and refits with five alternative choices. Otherwise it works from the
    /// stored Z-average and reports only the settings sweep and the repeats.
    ///
    /// - Parameters:
    ///   - ranges: The ± ranges to sweep; nil uses `SettingRanges.defaults(for:)`.
    ///   - repeatZAverages: Z-averages of the record's repeat measurements,
    ///     including its own. Fewer than two are ignored.
    public static func report(
        for measurement: DLSMeasurement,
        settings: AnalysisSettings,
        ranges: SettingRanges? = nil,
        repeatZAverages: [Double] = [],
        analyzer: CumulantsAnalyzer = CumulantsAnalyzer()
    ) throws -> SizeUncertaintyReport {
        let inputs = try CumulantsAnalyzer.inputs(for: measurement, settings: settings)
        let ranges = ranges ?? SettingRanges.defaults(for: inputs)
        var notAssessed: [String] = []

        let reference: UncertaintyReference
        let zAverage: Double
        var polydispersity: Double?
        var fitNoise: FitNoiseUncertainty?
        var choices: [AnalysisChoiceOutcome] = []

        var refit: (result: CumulantsAnalysisResult, delays: [Double], values: [Double], options: CumulantsOptions, storedBaseline: Double)?
        if let correlogram = fittableCorrelogram(of: measurement, reason: &notAssessed) {
            let delays = correlogram.lagMicroseconds.map { $0 * 1e-6 }
            do {
                let options = try analyzer.fitOptions(for: correlogram, settings: settings)
                let result = try analyzeCumulants(delaySeconds: delays, correlation: correlogram.values, sample: inputs.sample, options: options)
                // A fit that returns without converging is not a reference to measure
                // anything against; the alternatives are held to the same rule.
                if result.metrics.converged, result.zAverageNanometers.isFinite, result.zAverageNanometers > 0 {
                    refit = (result, delays, correlogram.values, options, 1 + (correlogram.baseline ?? 0))
                } else {
                    notAssessed.append("The cumulants fit did not converge.")
                }
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                notAssessed.append("The cumulants fit failed (\(message)).")
            }
        }
        if let (result, delays, values, options, storedBaseline) = refit {
            reference = .refit
            zAverage = result.zAverageNanometers
            polydispersity = result.polydispersityIndex
            fitNoise = fitNoiseUncertainty(result, minimumBootstrapSuccess: options.qualityPolicy.minimumBootstrapSuccessFraction)
            if fitNoise?.zAverageInterval95 == nil, options.bootstrapReplicates > 0 {
                let percent = Int((options.qualityPolicy.minimumBootstrapSuccessFraction * 100).rounded())
                notAssessed.append("Fewer than \(percent)% of the bootstrap refits succeeded, so there is no bootstrap interval; fit noise uses the covariance standard error.")
            }
            try Task.checkCancellation()
            choices = try alternativeFits(of: delays, values: values, sample: inputs.sample, base: options, fixedBaseline: storedBaseline)
        } else if let stored = measurement.size?.zAverageNanometers, stored.isFinite, stored > 0 {
            reference = .stored
            zAverage = stored
            polydispersity = measurement.size?.polydispersityIndex
            notAssessed.append("Fit noise and fit choices need the correlogram, so they are not assessed.")
        } else {
            throw SizeUncertaintyError.noSize
        }

        // Non-finite values are dropped first, so a group with one usable value
        // counts as having no repeats.
        let usableRepeats = repeatZAverages.filter { $0.isFinite && $0 > 0 }
        let repeats = usableRepeats.count >= 2 ? SummaryStatistics(usableRepeats) : nil
        if repeats == nil {
            notAssessed.append("Repeat scatter needs two or more measurements of this sample.")
        }

        return SizeUncertaintyReport(
            reference: reference,
            zAverageNanometers: zAverage,
            polydispersityIndex: polydispersity,
            inputs: inputs,
            ranges: ranges,
            fitNoise: fitNoise,
            settings: settingSweep(zAverage: zAverage, inputs: inputs, ranges: ranges, notAssessed: &notAssessed),
            analysisChoices: choices,
            repeats: repeats,
            notAssessed: notAssessed
        )
    }

    /// The record's correlogram when the cumulants analyzer would fit it; otherwise
    /// nil, with the reason appended.
    private static func fittableCorrelogram(of measurement: DLSMeasurement, reason: inout [String]) -> Correlogram? {
        guard let correlogram = measurement.correlogram, !correlogram.values.isEmpty else {
            reason.append("The record has no correlogram.")
            return nil
        }
        guard correlogram.isValidated else {
            reason.append("The correlogram's units are not verified, so it is not refitted.")
            return nil
        }
        guard !measurement.origin.isAverage else {
            reason.append("An average shows one source record's curve, so it is not refitted.")
            return nil
        }
        return correlogram
    }

    /// `minimumBootstrapSuccess` is the fit's own quality-policy fraction, so the
    /// interval is withheld exactly when the fit flags its bootstrap as unstable.
    static func fitNoiseUncertainty(_ result: CumulantsAnalysisResult, minimumBootstrapSuccess: Double) -> FitNoiseUncertainty {
        func interval(_ name: String) -> ClosedRange<Double>? {
            // The same bar as the cumulants quality policy's bootstrapUnstable flag:
            // an interval from a small fraction of successful refits is not shown.
            guard let bootstrap = result.bootstrap, bootstrap.successfulReplicates >= 2,
                  Double(bootstrap.successfulReplicates) >= minimumBootstrapSuccess * Double(bootstrap.requestedReplicates),
                  let estimate = bootstrap.estimates.first(where: { $0.name == name }),
                  estimate.lower95.isFinite, estimate.upper95.isFinite, estimate.lower95 <= estimate.upper95 else { return nil }
            return estimate.lower95...estimate.upper95
        }
        let channels = (result.fittedIndices.first ?? 0)...(result.fittedIndices.last ?? 0)
        return FitNoiseUncertainty(
            zAverageStandardErrorNanometers: result.covariance.zAverageStandardError,
            polydispersityStandardError: result.covariance.polydispersityStandardError,
            zAverageInterval95: interval("zAverageNanometers"),
            polydispersityInterval95: interval("polydispersityIndex"),
            bootstrapSuccessful: result.bootstrap?.successfulReplicates ?? 0,
            bootstrapRequested: result.bootstrap?.requestedReplicates ?? 0,
            fittedChannels: channels,
            qualityMessages: result.qualityFlags.map(\.message)
        )
    }

    /// The same curve refitted with each alternative choice, without bootstrap.
    /// Checks for cancellation between fits, so a report the app no longer needs stops early.
    /// `fixedBaseline` is the record's stored baseline (1 + δ), the comparison for a
    /// reference whose baseline is not fixed.
    static func alternativeFits(of delays: [Double], values: [Double], sample: CumulantsSample, base: CumulantsOptions, fixedBaseline: Double) throws -> [AnalysisChoiceOutcome] {
        var base = base
        base.bootstrapReplicates = 0
        var variants: [(id: String, title: String, options: CumulantsOptions)] = []
        // The other cumulants order: third for the usual second-order reference,
        // second when a caller's reference is already third order.
        var otherOrder = base
        otherOrder.order = base.order == .third ? .second : .third
        variants.append(otherOrder.order == .third ? ("third", "Third-order fit", otherOrder) : ("second", "Second-order fit", otherOrder))
        // The usual 10% end and the two either side of it, minus the reference's own
        // (a reference on a manual channel range has none of these).
        for fraction in [0.05, 0.1, 0.2] where base.fitIndices != nil || abs(fraction - base.cutoffFraction) > 1e-9 {
            var cut = base
            cut.cutoffFraction = fraction
            // A manual channel range would override the cutoff and repeat the reference.
            cut.fitIndices = nil
            variants.append(("cutoff\(Int(fraction * 100))", "Range ends at \(Int(fraction * 100))% of intercept", cut))
        }
        // The baseline from the curve's own measured tail rather than the fixed
        // value. Not a free baseline fitted on the selected range: that range ends
        // at 10% of the intercept, so the baseline is barely constrained there and
        // the fit wanders (124 nm against 108 nm on the cheminfo runs), which says
        // more about the model than about the sample.
        // A reference whose baseline is not fixed is compared with the stored one.
        var otherBaseline = base
        if case .fixed = base.baseline {
            otherBaseline.baseline = .estimateTail
            variants.append(("baseline", "Baseline from the measured tail", otherBaseline))
        } else {
            otherBaseline.baseline = .fixed(fixedBaseline)
            variants.append(("baselineFixed", "Baseline fixed at the stored value", otherBaseline))
        }
        // The other fitting method, as for the order. Log-linear fitting cannot jointly
        // fit the baseline, so when the reference uses `.fit`, use the tail baseline.
        var otherMethod = base
        otherMethod.method = base.method == .nonlinear ? .logarithmic : .nonlinear
        if otherMethod.method == .logarithmic {
            if case .fit = otherMethod.baseline {
                otherMethod.baseline = .estimateTail
                variants.append(("logarithmic", "Log-linear fit (tail baseline)", otherMethod))
            } else {
                variants.append(("logarithmic", "Log-linear fit", otherMethod))
            }
        } else {
            variants.append(("nonlinear", "Nonlinear fit", otherMethod))
        }
        return try variants.map { variant in
            try Task.checkCancellation()
            do {
                let result = try analyzeCumulants(delaySeconds: delays, correlation: values, sample: sample, options: variant.options)
                guard result.zAverageNanometers.isFinite, result.zAverageNanometers > 0, result.metrics.converged else {
                    return AnalysisChoiceOutcome(id: variant.id, title: variant.title, failure: "The fit did not converge.")
                }
                return AnalysisChoiceOutcome(
                    id: variant.id,
                    title: variant.title,
                    zAverageNanometers: result.zAverageNanometers,
                    polydispersityIndex: result.polydispersityIndex
                )
            } catch {
                let message = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                return AnalysisChoiceOutcome(id: variant.id, title: variant.title, failure: message)
            }
        }
    }

    /// One row per swept setting. The decay rate the fit measured does not depend
    /// on these settings, so each end is the reference Z-average times the exact
    /// Stokes–Einstein ratio; no refit is needed.
    /// A range that would take a setting to a non-physical value (zero viscosity, a
    /// negative index) is listed in `notAssessed` rather than silently dropped.
    static func settingSweep(zAverage: Double, inputs: CumulantsInputs, ranges: SettingRanges, notAssessed: inout [String]) -> [SettingSensitivity] {
        let nominal = inputs.sample
        let linear = StokesEinsteinSensitivity(sample: nominal)
        let base = hydrodynamicDiameterNanometers(gammaPerSecond: 1, sample: nominal)
        func diameter(_ sample: CumulantsSample) -> Double {
            zAverage * hydrodynamicDiameterNanometers(gammaPerSecond: 1, sample: sample) / base
        }

        var rows: [SettingSensitivity] = []
        for setting in SettingRanges.settings {
            let range = ranges[setting]
            // Zero switches a setting off. A negative or non-numeric range is a typing
            // mistake, and is listed rather than silently dropped.
            guard range != 0 else { continue }
            guard range.isFinite, range > 0 else {
                notAssessed.append("The \(setting.longName) range must be a positive number, so that setting is not assessed.")
                continue
            }
            var note: String?
            var low = nominal
            var high = nominal
            let nominalValue: Double
            let linearShift: Double
            switch setting {
            case .temperature:
                nominalValue = nominal.temperatureCelsius
                low.temperatureCelsius -= range
                high.temperatureCelsius += range
                // A real temperature error changes the liquid's viscosity too. For
                // water the change is known; it scales whatever viscosity was used.
                // Near 0 or 100 °C a ±range can leave the table. The table is used up
                // to its edge and only the part beyond is extrapolated with the
                // edge's slope, rather than dropping water's viscosity change, which
                // is most of the effect.
                let table = WaterProperties.validCelsius
                let tableTemperature = min(max(nominalValue, table.lowerBound + 0.5), table.upperBound - 0.5)
                if inputs.dispersantIsWater,
                   let slope = WaterProperties.viscosityTemperatureCoefficient(celsius: tableTemperature),
                   let lowEdgeSlope = WaterProperties.viscosityTemperatureCoefficient(celsius: table.lowerBound + 0.5),
                   let highEdgeSlope = WaterProperties.viscosityTemperatureCoefficient(celsius: table.upperBound - 0.5) {
                    func logViscosity(_ celsius: Double) -> Double? {
                        let edge = min(max(celsius, table.lowerBound), table.upperBound)
                        guard let inside = WaterProperties.viscosityMillipascalSeconds(celsius: edge) else { return nil }
                        let edgeSlope = celsius < table.lowerBound ? lowEdgeSlope : highEdgeSlope
                        return log(inside) + edgeSlope * (celsius - edge)
                    }
                    func ratio(_ celsius: Double) -> Double {
                        guard let now = logViscosity(nominalValue), let then = logViscosity(celsius) else {
                            return exp(slope * (celsius - nominalValue))
                        }
                        return exp(then - now)
                    }
                    low.viscosityPascalSeconds *= ratio(low.temperatureCelsius)
                    high.viscosityPascalSeconds *= ratio(high.temperatureCelsius)
                    linearShift = (linear.perKelvin - slope) * range
                    let percentPerKelvin = abs(slope * 100).formatted(.number.precision(.fractionLength(1)))
                    note = "Includes water's viscosity change with temperature (\(percentPerKelvin)% per °C), which is most of the effect."
                    if !WaterProperties.validCelsius.contains(low.temperatureCelsius) || !WaterProperties.validCelsius.contains(high.temperatureCelsius) {
                        note! += " The range runs past water's 0–100 °C table, so the part beyond it uses the slope at the table's edge."
                    }
                } else {
                    linearShift = linear.perKelvin * range
                    note = "Viscosity held fixed: this dispersant's change of viscosity with temperature is not known, so the real effect is likely larger."
                }
                if inputs.temperatureIsAssumed { note = "The temperature was assumed (25 °C). " + (note ?? "") }
            case .viscosity:
                nominalValue = nominal.viscosityPascalSeconds * 1e3
                low.viscosityPascalSeconds *= 1 - range / 100
                high.viscosityPascalSeconds *= 1 + range / 100
                linearShift = abs(linear.viscosityElasticity) * range / 100
                if inputs.viscosityIsAssumedWater { note = "Water's viscosity was assumed." }
            case .dispersantRefractiveIndex:
                nominalValue = nominal.dispersantRefractiveIndex
                low.dispersantRefractiveIndex -= range
                high.dispersantRefractiveIndex += range
                linearShift = linear.refractiveIndexElasticity * range / nominalValue
            case .wavelength:
                nominalValue = nominal.wavelengthMeters * 1e9
                low.wavelengthMeters -= range * 1e-9
                high.wavelengthMeters += range * 1e-9
                linearShift = abs(linear.wavelengthElasticity) * range / nominalValue
            case .scatteringAngle:
                nominalValue = nominal.scatteringAngleDegrees
                low.scatteringAngleDegrees -= range
                high.scatteringAngleDegrees += range
                linearShift = abs(linear.perRadian) * range * .pi / 180
            default:
                continue
            }
            guard isPhysical(low), isPhysical(high) else {
                let unit = SettingRanges.unit(for: setting)
                let amount = range.formatted(.number.precision(.significantDigits(1...4))) + (unit.isEmpty ? "" : (unit == "%" ? "%" : " " + unit))
                notAssessed.append("The \(setting.longName) range (±\(amount)) reaches a value that can't be physical, so that setting is not assessed. Use a smaller range.")
                continue
            }
            let lowSize = diameter(low)
            let highSize = diameter(high)
            let shift = max(abs(lowSize - zAverage), abs(highSize - zAverage)) / zAverage * 100
            rows.append(SettingSensitivity(
                setting: setting,
                nominal: nominalValue,
                range: range,
                lowZAverageNanometers: lowSize,
                highZAverageNanometers: highSize,
                shiftPercent: shift,
                linearShiftPercent: abs(linearShift) * 100,
                note: note
            ))
        }
        return rows
    }

    private static func isPhysical(_ sample: CumulantsSample) -> Bool {
        sample.temperatureCelsius > -273.15 && sample.viscosityPascalSeconds > 0
            && sample.dispersantRefractiveIndex > 0 && sample.wavelengthMeters > 0
            && sample.scatteringAngleDegrees > 0 && sample.scatteringAngleDegrees <= 180
    }
}
