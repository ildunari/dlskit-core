import DLSAnalysis
import Foundation

/// Mobility-to-zeta inputs that are not shared with size analysis. Temperature
/// and viscosity come from `AnalysisSettings`.
public struct ZetaSettings: Sendable, Hashable, Codable {
    /// Smoluchowski is Malvern's default for aqueous samples.
    public var model: ZetaPotentialModel
    /// Relative permittivity εr of the dispersant at the measurement temperature.
    /// nil uses the value stored with the record.
    public var dielectricConstant: Double?
    /// Ionic strength in mol/L. Henry models need it for the Debye length.
    public var ionicStrengthMolesPerLiter: Double?
    /// Particle radius in nm (half the diameter). Henry models need it. nil uses
    /// half the record's Z-average when it has one.
    public var particleRadiusNanometers: Double?

    public init(
        model: ZetaPotentialModel = .smoluchowski,
        dielectricConstant: Double? = nil,
        ionicStrengthMolesPerLiter: Double? = nil,
        particleRadiusNanometers: Double? = nil
    ) {
        self.model = model
        self.dielectricConstant = dielectricConstant
        self.ionicStrengthMolesPerLiter = ionicStrengthMolesPerLiter
        self.particleRadiusNanometers = particleRadiusNanometers
    }
}

public enum ZetaAnalysisError: Error, Sendable, Equatable, LocalizedError {
    case noMobility
    case missingViscosity(temperatureCelsius: Double)
    case missingDielectricConstant(temperatureCelsius: Double)
    case missingIonicStrength
    case missingParticleRadius
    case invalidInput(ZetaPotentialError)

    public var errorDescription: String? {
        switch self {
        case .noMobility:
            "This record has no stored electrophoretic mobility, so zeta potential can't be recalculated."
        case .missingViscosity(let t):
            "Enter the dispersant viscosity at \(Self.format(t)) °C. DLSKit only assumes water's values at 25 °C."
        case .missingDielectricConstant(let t):
            "Enter the dispersant dielectric constant at \(Self.format(t)) °C. DLSKit only assumes water's values at 25 °C."
        case .missingIonicStrength:
            "Henry's function needs the ionic strength to work out the Debye length."
        case .missingParticleRadius:
            "Henry's function needs a particle radius. Enter one, or use a record with a Z-average."
        case .invalidInput(let error):
            Self.describe(error)
        }
    }

    private static func describe(_ error: ZetaPotentialError) -> String {
        switch error {
        case .invalidTemperature: "The temperature must be above absolute zero."
        case .invalidViscosity: "The viscosity must be a positive number."
        case .invalidRelativePermittivity: "The dielectric constant must be a positive number."
        case .invalidIonicStrength, .invalidIonConcentration: "The ionic strength can't be negative."
        case .invalidDebyeLength: "The Debye length must be a positive number."
        case .invalidParticleRadius, .missingParticleRadius: "The particle radius must be a positive number."
        case .missingDebyeLength: "Henry's function needs the ionic strength to work out the Debye length."
        case .nonFiniteMobility: "The stored mobility is not a finite number."
        default: "These inputs give a zeta potential that can't be calculated (\(error))."
        }
    }

    private static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}

/// Converts a record's stored mobility to zeta potential with Smoluchowski,
/// Hückel or Henry's function (see docs/zeta-potential.md).
///
/// Dispersant properties come from the settings first, then from the record.
/// Malvern's water values (0.8872 cP, εr 78.5) are used only when neither has
/// them, the temperature is 25 °C and the record is not an average; otherwise a
/// missing value is an error, because water's viscosity changes about 2 % per °C.
public struct ZetaAnalyzer: MeasurementAnalyzer {
    public init() {}

    public var name: String { "Zeta" }

    public var algorithmVersion: String { "zeta-1" }

    public func modelKey(for settings: AnalysisSettings) -> String? {
        settings.zeta.model.displayName
    }

    public func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String {
        struct Inputs: Encodable {
            var zetaModel: String
            var ionicStrength: Double?
            var particleRadius: Double?
            var dispersantName: String?
            var temperatureCelsius: Double?
            var viscosity: Double?
            var dielectricConstant: Double?
        }
        let model = entered.zetaModel ?? settings.zeta.model
        let payload = Inputs(
            zetaModel: model.rawValue,
            ionicStrength: entered.ionicStrengthMolesPerLiter,
            particleRadius: entered.particleRadiusNanometers,
            dispersantName: entered.dispersantName,
            temperatureCelsius: entered.temperatureCelsius,
            viscosity: entered.viscosityMillipascalSeconds,
            dielectricConstant: entered.dielectricConstant
        )
        return "v2:\(AnalysisRecipe.hash(payload))"
    }

    /// The computed zeta potential and what went into it, without making a record.
    public struct Result: Sendable, Hashable {
        public var zetaPotentialMillivolts: Double
        public var conversion: ZetaConversion
        /// Inputs DLSKit assumed rather than read, in plain words.
        public var assumptions: [String]
    }

    public func convert(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> Result {
        guard let mobility = measurement.zeta?.mobility else { throw ZetaAnalysisError.noMobility }
        var assumptions: [String] = []

        let temperature: Double
        if let t = settings.temperatureCelsius ?? measurement.temperatureCelsius {
            temperature = t
        } else {
            temperature = 25
            assumptions.append("No temperature stored; assumed 25 °C.")
        }
        // An average may have dropped mixed dispersant values, so it never gets the
        // water fallback: the user enters the value instead.
        // A record whose file names another dispersant (ethanol, a buffer with
        // additives) never gets water's values: ethanol's would give a zeta about
        // four times larger.
        let dispersant = settings.dispersantName ?? measurement.sampleProperties.dispersantName
        let mayAssumeWater = abs(temperature - 25) <= 0.05 && !measurement.origin.isAverage
            && (dispersant == nil || SampleSettingsResolver.isWater(dispersant))
        let water = ZetaDispersant.waterAt25Celsius

        let viscosity: Double
        if let v = settings.viscosityMillipascalSeconds ?? measurement.zeta?.dispersantViscosityCentipoise {
            viscosity = v
        } else if mayAssumeWater {
            viscosity = water.viscosityCentipoise
            assumptions.append("No viscosity stored; used water at 25 °C (0.8872 cP).")
        } else {
            throw ZetaAnalysisError.missingViscosity(temperatureCelsius: temperature)
        }

        let dielectric: Double
        if let e = settings.zeta.dielectricConstant ?? measurement.zeta?.dispersantDielectricConstant {
            dielectric = e
        } else if mayAssumeWater {
            dielectric = water.relativePermittivity
            assumptions.append("No dielectric constant stored; used water at 25 °C (78.5).")
        } else {
            throw ZetaAnalysisError.missingDielectricConstant(temperatureCelsius: temperature)
        }

        let model = settings.zeta.model
        var radius: Double?
        var debye: DebyeLength?
        if model.needsKappaA {
            guard let strength = settings.zeta.ionicStrengthMolesPerLiter else {
                throw ZetaAnalysisError.missingIonicStrength
            }
            if let r = settings.zeta.particleRadiusNanometers {
                radius = r
            } else if let z = measurement.size?.zAverageNanometers {
                radius = z / 2
                assumptions.append("Particle radius taken as half the Z-average (hydrodynamic radius).")
            } else {
                throw ZetaAnalysisError.missingParticleRadius
            }
            debye = try wrap {
                try DebyeLength(
                    ionicStrengthMolesPerLiter: strength,
                    temperatureCelsius: temperature,
                    relativePermittivity: dielectric
                )
            }
        }

        let solvent = ZetaDispersant(
            temperatureCelsius: temperature,
            viscosityCentipoise: viscosity,
            relativePermittivity: dielectric
        )
        let converter = try wrap {
            try ZetaPotential(
                dispersant: solvent,
                model: model,
                particleRadiusNanometers: radius,
                debyeLength: debye
            )
        }
        let zeta = try wrap { try converter.zetaMillivolts(fromMobility: mobility) }
        return Result(
            zetaPotentialMillivolts: zeta,
            conversion: ZetaConversion(
                model: model,
                henryFactor: converter.henryFactor,
                kappaA: converter.kappaA,
                debyeLengthNanometers: debye?.nanometers,
                ionicStrengthMolesPerLiter: debye?.ionicStrengthMolesPerLiter,
                particleRadiusNanometers: radius,
                temperatureCelsius: temperature,
                viscosityCentipoise: viscosity,
                dielectricConstant: dielectric
            ),
            assumptions: assumptions
        )
    }

    public func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement {
        let result = try convert(measurement, settings: settings)
        var copy = measurement
        copy.id = UUID()
        copy.displayName = "\(measurement.displayName) (\(result.conversion.model.displayName))"
        var zeta = measurement.zeta ?? ZetaResults()
        zeta.zetaPotentialMillivolts = result.zetaPotentialMillivolts
        zeta.conversion = result.conversion
        // The instrument's deviation, peaks and distribution axis were computed with
        // its own model and dispersant values, so they don't describe the new
        // potential. The phase plot is raw measurement data and stays.
        zeta.zetaDeviationMillivolts = nil
        zeta.peaks = nil
        zeta.distribution = nil
        // The derived record keeps the dispersant values it was computed with, so
        // recalculating it again starts from the same inputs. Values the analyzer
        // assumed (water at 25 °C) stay out: stored, they would read as file values
        // and survive a later temperature edit. `Workspace.reanalysis` also drops
        // values that came only from water's reference layer.
        if settings.viscosityMillipascalSeconds != nil {
            zeta.dispersantViscosityCentipoise = result.conversion.viscosityCentipoise
        }
        if settings.zeta.dielectricConstant != nil {
            zeta.dispersantDielectricConstant = result.conversion.dielectricConstant
        }
        copy.zeta = zeta
        // The temperature the conversion used, so recalculating this record repeats it.
        if settings.temperatureCelsius != nil || measurement.temperatureCelsius != nil {
            copy.temperatureCelsius = result.conversion.temperatureCelsius
        }
        let f = result.conversion.henryFactor.formatted(.number.precision(.fractionLength(4)))
        copy.comment = (["Zeta recalculated from mobility with \(result.conversion.model.displayName), f(κa) = \(f)."]
            + result.assumptions).joined(separator: " ")
        return copy
    }

    private func wrap<T>(_ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let error as ZetaPotentialError {
            throw ZetaAnalysisError.invalidInput(error)
        }
    }
}
