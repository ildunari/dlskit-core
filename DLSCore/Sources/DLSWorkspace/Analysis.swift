import DLSAnalysis
import Foundation

/// Settings a re-analysis needs. Placeholders until the science code lands:
/// the cumulants, distribution (NNLS/CONTIN) and Mie code fill these in.
public struct AnalysisSettings: Sendable, Hashable, Codable {
    public var temperatureCelsius: Double?
    public var viscosityMillipascalSeconds: Double?
    public var dispersantRefractiveIndex: Double?
    public var materialRefractiveIndex: Double?
    public var materialAbsorption: Double?
    public var wavelengthNanometers: Double
    public var scatteringAngleDegrees: Double
    /// Mobility-to-zeta conversion inputs. Temperature and viscosity are shared above.
    public var zeta: ZetaSettings
    /// The CONTIN size range in nm. nil keeps the analyzer's own default.
    public var minimumDiameterNanometers: Double?
    public var maximumDiameterNanometers: Double?
    /// The dispersant's name, which decides whether an analyzer may fall back to
    /// water's values. nil leaves it to the record's stored name.
    public var dispersantName: String?
    /// The cumulants fit's lag range in µs (`SampleProperties.fitStartLagMicroseconds`).
    /// nil leaves that end to the automatic channel choice.
    public var fitStartLagMicroseconds: Double?
    public var fitEndLagMicroseconds: Double?

    public init(
        temperatureCelsius: Double? = nil,
        viscosityMillipascalSeconds: Double? = nil,
        dispersantRefractiveIndex: Double? = nil,
        materialRefractiveIndex: Double? = nil,
        materialAbsorption: Double? = nil,
        wavelengthNanometers: Double = 633,
        scatteringAngleDegrees: Double = 173,
        zeta: ZetaSettings = ZetaSettings(),
        minimumDiameterNanometers: Double? = nil,
        maximumDiameterNanometers: Double? = nil,
        dispersantName: String? = nil,
        fitStartLagMicroseconds: Double? = nil,
        fitEndLagMicroseconds: Double? = nil
    ) {
        self.temperatureCelsius = temperatureCelsius
        self.viscosityMillipascalSeconds = viscosityMillipascalSeconds
        self.dispersantRefractiveIndex = dispersantRefractiveIndex
        self.materialRefractiveIndex = materialRefractiveIndex
        self.materialAbsorption = materialAbsorption
        self.wavelengthNanometers = wavelengthNanometers
        self.scatteringAngleDegrees = scatteringAngleDegrees
        self.zeta = zeta
        self.minimumDiameterNanometers = minimumDiameterNanometers
        self.maximumDiameterNanometers = maximumDiameterNanometers
        self.dispersantName = dispersantName
        self.fitStartLagMicroseconds = fitStartLagMicroseconds
        self.fitEndLagMicroseconds = fitEndLagMicroseconds
    }

    /// Whether the user set either end of the cumulants fit range.
    public var hasFitRange: Bool { fitStartLagMicroseconds != nil || fitEndLagMicroseconds != nil }
}

/// Re-analyzes a measurement and returns a new record. The workspace appends the
/// result next to the original and never replaces it.
///
/// The workspace UI codes against this protocol. Real analyzers (cumulants,
/// NNLS/CONTIN, Mie conversion) are written separately and plug in here.
public protocol MeasurementAnalyzer: Sendable {
    var name: String { get }
    /// Revision identifier for this analyzer's science/solver (stamped on derived records).
    var algorithmVersion: String { get }
    /// Optional model discriminator when `name` alone does not distinguish models
    /// (e.g. Zeta Smoluchowski / Hückel / Henry).
    func modelKey(for settings: AnalysisSettings) -> String?
    /// Version-prefixed fingerprint ("v2:<hex>") of the user-entered inputs that
    /// this analyzer actually reads, excluding per-record metadata (fit ranges,
    /// pH, flow rate) and file-measured jitter across replicates.
    func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String
    func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement
}

public extension MeasurementAnalyzer {
    var algorithmVersion: String { "1" }
    func modelKey(for settings: AnalysisSettings) -> String? { nil }

    func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String {
        var relevant = SampleProperties()
        relevant.dispersantName = entered.dispersantName
        relevant.dispersantRefractiveIndex = entered.dispersantRefractiveIndex
        relevant.viscosityMillipascalSeconds = entered.viscosityMillipascalSeconds
        relevant.temperatureCelsius = entered.temperatureCelsius
        relevant.wavelengthNanometers = entered.wavelengthNanometers
        relevant.scatteringAngleDegrees = entered.scatteringAngleDegrees
        return "v2:\(AnalysisRecipe.hash(relevant))"
    }
}

/// The stand-in analyzer: copies the stored results into a new record marked as
/// a re-analysis, without computing anything. It lets the workspace flow (append,
/// select, compare, export) be built and tested before the science code exists.
public struct StoredResultsAnalyzer: MeasurementAnalyzer {
    public init() {}

    public var name: String { "Stored results" }

    public func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement {
        var copy = measurement
        copy.id = UUID()
        copy.displayName = "\(measurement.displayName) (\(name))"
        copy.comment = "Placeholder re-analysis: values are the stored results."
        return copy
    }
}

public enum CumulantsAnalyzerError: Error, Equatable, Sendable {
    case noCorrelogram
    /// The lag unit or g1/g2 convention of this curve is not confirmed.
    case unverifiedCorrelogram
    /// An average's curve belongs to one source record, so a fit would not describe the average.
    case average
    /// No viscosity in the settings, and water's can't stand in: the dispersant is
    /// not water, or the temperature is outside 0–100 °C.
    case missingViscosity
    /// No dispersant refractive index, and the dispersant is not water.
    case missingRefractiveIndex
    /// The chosen fit range holds fewer channels than the fit needs.
    case fitRangeTooNarrow(channels: Int, needed: Int)
}

extension CumulantsAnalyzerError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .noCorrelogram: "The record has no correlogram to fit."
        case .unverifiedCorrelogram: "The correlogram's lag unit and g2 − 1 convention are not verified yet, so it is not fitted."
        case .average: "An average shows one source record's curve, so it is not fitted."
        case .missingViscosity: "The cumulants fit needs the dispersant viscosity: enter it in Sample Settings."
        case .missingRefractiveIndex: "The cumulants fit needs the dispersant refractive index: enter it in Sample Settings."
        case .fitRangeTooNarrow(let channels, let needed):
            "The fit range holds \(channels) channels; the cumulants fit needs at least \(needed). Widen it or reset it."
        }
    }
}

/// Re-fits Z-average, PdI and intercept from the stored correlogram with
/// `analyzeCumulants` and returns them as a new record. The intercept is √β, on
/// the same scale as the instrument's stored "Intercept".
///
/// Missing inputs fall back to water: temperature from the record, else 25 °C;
/// viscosity of water at that temperature (`SampleSettingsResolver.water(at:)`,
/// Malvern's 0.8872 cP at 25 °C) and refractive index 1.330, unless the settings
/// or the file name another dispersant, which makes a missing value an error. The record's comment says which values were assumed.
public struct CumulantsAnalyzer: MeasurementAnalyzer {
    public var options: CumulantsOptions

    public init(options: CumulantsOptions = CumulantsOptions()) {
        self.options = options
    }

    /// Names the order and a fit other than the default nonlinear one, so a stored
    /// result records which equations made its Z-average and PdI.
    public var name: String {
        let order = options.order == .third ? "Cumulants, 3rd order" : "Cumulants"
        return options.method == .logarithmic ? "\(order), log-linear" : order
    }

    public var algorithmVersion: String { "cumulants-1" }

    public func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String {
        struct Inputs: Encodable {
            var order: String
            var method: String
            var dispersantName: String?
            var temperatureCelsius: Double?
            var viscosity: Double?
            var dispersantRI: Double?
            var wavelength: Double?
            var angle: Double?
        }
        let payload = Inputs(
            order: options.order == .third ? "3" : "2",
            method: options.method == .logarithmic ? "log" : "nonlinear",
            dispersantName: entered.dispersantName,
            temperatureCelsius: entered.temperatureCelsius,
            viscosity: entered.viscosityMillipascalSeconds,
            dispersantRI: entered.dispersantRefractiveIndex,
            wavelength: entered.wavelengthNanometers,
            angle: entered.scatteringAngleDegrees
        )
        return "v2:\(AnalysisRecipe.hash(payload))"
    }

    /// What a cumulants fit of `measurement` used and found, without making a record.
    /// The quality checks run this too, with `options` minus the bootstrap.
    public struct Fit: Sendable {
        public var result: CumulantsAnalysisResult
        /// The temperature the fit used.
        public var temperatureCelsius: Double
        /// Values that came from water because nothing else gave them.
        public var assumed: [String]
    }

    public func fit(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> Fit {
        guard let correlogram = measurement.correlogram, !correlogram.values.isEmpty else {
            throw CumulantsAnalyzerError.noCorrelogram
        }
        guard correlogram.isValidated else { throw CumulantsAnalyzerError.unverifiedCorrelogram }
        guard !measurement.origin.isAverage else { throw CumulantsAnalyzerError.average }

        let inputs = try Self.inputs(for: measurement, settings: settings)
        let options = try fitOptions(for: correlogram, settings: settings)
        let result = try analyzeCumulants(
            delaySeconds: correlogram.lagMicroseconds.map { $0 * 1e-6 },
            correlation: correlogram.values,
            sample: inputs.sample,
            options: options
        )
        return Fit(result: result, temperatureCelsius: inputs.sample.temperatureCelsius, assumed: inputs.assumed)
    }

    public func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement {
        let fit = try fit(measurement, settings: settings)
        let result = fit.result
        let temperature = fit.temperatureCelsius
        let assumed = fit.assumed

        var copy = measurement
        copy.id = UUID()
        copy.displayName = "\(measurement.displayName) (\(name))"
        copy.distribution = nil
        // The temperature the fit actually used, so exports and later re-analyses
        // agree with it. An assumed 25 °C stays out, so it never reads as measured.
        if settings.temperatureCelsius != nil || measurement.temperatureCelsius != nil {
            copy.temperatureCelsius = temperature
        }
        copy.size = SizeResults(
            zAverageNanometers: result.zAverageNanometers,
            polydispersityIndex: result.polydispersityIndex,
            // Malvern's "Intercept" column, which the importers store here, is √β
            // (its "Measured Intercept" is β), so the re-analysis stores √β too.
            intercept: result.intercept.squareRoot(),
            meanCountRateKilocountsPerSecond: measurement.size?.meanCountRateKilocountsPerSecond,
            derivedCountRateKilocountsPerSecond: measurement.size?.derivedCountRateKilocountsPerSecond
        )
        var notes = ["Cumulants re-analysis of channels \(result.fittedIndices.first ?? 0)–\(result.fittedIndices.last ?? 0)."]
        if !assumed.isEmpty { notes.append("Assumed " + assumed.joined(separator: ", ") + ".") }
        notes += result.qualityFlags.map(\.message)
        copy.comment = notes.joined(separator: " ")
        return copy
    }
}

/// The Stokes–Einstein inputs a cumulants fit of one record uses, and which of
/// them were assumed rather than given.
public struct CumulantsInputs: Sendable, Equatable {
    public var sample: CumulantsSample
    /// Plain names of the assumed values ("25 °C", "water viscosity"), for notes.
    public var assumed: [String]
    public var temperatureIsAssumed: Bool
    public var viscosityIsAssumedWater: Bool
    /// The dispersant is pure water: named so, or unnamed with water's values
    /// assumed. Only then is water's change of viscosity with temperature known.
    public var dispersantIsWater: Bool
}

extension CumulantsAnalyzer {
    /// The inputs `reanalyze` fits with. Missing values fall back to water as
    /// described on `CumulantsAnalyzer`; a missing value of another dispersant throws.
    public static func inputs(for measurement: DLSMeasurement, settings: AnalysisSettings) throws -> CumulantsInputs {
        var assumed: [String] = []
        let temperature: Double
        let temperatureIsAssumed: Bool
        if let value = settings.temperatureCelsius ?? measurement.temperatureCelsius {
            temperature = value
            temperatureIsAssumed = false
        } else {
            temperature = 25
            temperatureIsAssumed = true
            assumed.append("25 °C")
        }
        // Water stands in for a missing viscosity or index only when nothing says
        // the dispersant is something else.
        let stored = measurement.storedProperties
        let dispersant = settings.dispersantName ?? stored.dispersantName
        let mayAssumeWater = dispersant == nil || SampleSettingsResolver.isWater(dispersant)
        let viscosityMillipascalSeconds: Double
        var viscosityIsAssumedWater = false
        // Settings first, then what the file stored, then water.
        if let value = settings.viscosityMillipascalSeconds ?? stored.viscosityMillipascalSeconds {
            viscosityMillipascalSeconds = value
        } else {
            guard mayAssumeWater,
                  let water = SampleSettingsResolver.water(at: temperature)?.viscosityMillipascalSeconds else {
                throw CumulantsAnalyzerError.missingViscosity
            }
            viscosityMillipascalSeconds = water
            viscosityIsAssumedWater = true
            assumed.append("water viscosity")
        }
        let refractiveIndex: Double
        if let value = settings.dispersantRefractiveIndex ?? stored.dispersantRefractiveIndex {
            refractiveIndex = value
        } else {
            guard mayAssumeWater else { throw CumulantsAnalyzerError.missingRefractiveIndex }
            refractiveIndex = 1.330
            assumed.append("refractive index 1.330")
        }
        let sample = CumulantsSample(
            temperatureCelsius: temperature,
            viscosityPascalSeconds: viscosityMillipascalSeconds * 1e-3,
            dispersantRefractiveIndex: refractiveIndex,
            wavelengthMeters: settings.wavelengthNanometers * 1e-9,
            scatteringAngleDegrees: settings.scatteringAngleDegrees
        )
        return CumulantsInputs(
            sample: sample,
            assumed: assumed,
            temperatureIsAssumed: temperatureIsAssumed,
            viscosityIsAssumedWater: viscosityIsAssumedWater,
            dispersantIsWater: SampleSettingsResolver.isWater(dispersant) || (dispersant == nil && viscosityIsAssumedWater)
        )
    }

    /// `options` adjusted to a stored correlogram: records hold g2 − 1, and a .dts
    /// curve keeps the residual baseline δ the instrument measured, so the default
    /// baseline of exactly 1 in g2 moves to 1 + δ.
    public func fitOptions(for correlogram: Correlogram) -> CumulantsOptions {
        var options = options
        options.representation = .g2MinusOne
        if options.baseline == .fixed(1), let delta = correlogram.baseline {
            options.baseline = .fixed(1 + delta)
        }
        return options
    }

    /// `fitOptions(for:)` with the record's fit range: a range the user dragged
    /// replaces the automatic channel choice.
    public func fitOptions(for correlogram: Correlogram, settings: AnalysisSettings) throws -> CumulantsOptions {
        var options = fitOptions(for: correlogram)
        if settings.hasFitRange, options.fitIndices == nil {
            let indices = correlogram.channelIndices(
                fromLag: settings.fitStartLagMicroseconds,
                toLag: settings.fitEndLagMicroseconds
            )
            guard indices.count >= options.minimumChannels else {
                throw CumulantsAnalyzerError.fitRangeTooNarrow(channels: indices.count, needed: options.minimumChannels)
            }
            options.fitIndices = indices
        }
        return options
    }
}
