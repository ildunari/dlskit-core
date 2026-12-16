import DLSAnalysis
import Foundation

/// The sample and optics settings that size, Mie and zeta analysis read: the
/// material and dispersant properties, the temperature and the instrument optics.
///
/// The same type plays two roles. On a record (`DLSMeasurement.sampleProperties`)
/// it holds what the file stored. As a workspace override it holds what the user
/// typed, and a nil field means "use the file's value". Nothing here has a default:
/// a field neither the file nor the user filled stays nil, and each analyzer
/// decides whether it can go on without it.
public struct SampleProperties: Sendable, Hashable, Codable {
    public var materialName: String?
    public var materialRefractiveIndex: Double?
    /// The imaginary part of the material refractive index (0 for a clear material).
    public var materialAbsorption: Double?
    public var dispersantName: String?
    public var dispersantRefractiveIndex: Double?
    /// Dispersant viscosity in mPa·s, which is the same number as cP.
    public var viscosityMillipascalSeconds: Double?
    /// Relative permittivity εr of the dispersant. Only zeta conversion uses it.
    public var dielectricConstant: Double?
    public var temperatureCelsius: Double?
    public var wavelengthNanometers: Double?
    /// Detector angle: 173° backscatter or 90° side scatter on a Zetasizer.
    public var scatteringAngleDegrees: Double?
    /// The mobility-to-zeta model. nil means Smoluchowski, Malvern's aqueous default.
    public var zetaModel: ZetaPotentialModel?
    /// Ionic strength in mol/L, which Henry's function needs for the Debye length.
    public var ionicStrengthMolesPerLiter: Double?
    /// Particle radius in nm for Henry's function. nil uses half the Z-average.
    public var particleRadiusNanometers: Double?
    /// The size range the CONTIN fit spreads its distribution over, in nm. nil
    /// uses the fit's default, 0.3 to 10 000 nm.
    public var minimumDiameterNanometers: Double?
    public var maximumDiameterNanometers: Double?
    /// The lag range the cumulants fit uses, in µs, set by dragging the fit-range
    /// handles. nil leaves that end to the fit's automatic channel choice.
    public var fitStartLagMicroseconds: Double?
    public var fitEndLagMicroseconds: Double?
    /// The sample's pH: the instrument's reading (a titrator or the "pH" column of a
    /// Malvern export) on a record, or the value the user typed as an override.
    /// Titration plots zeta potential against it. Absent from older project files.
    public var pH: Double?
    /// The flow rate of a flow-mode (SEC-DLS) run, in mL/min, as the user entered it.
    /// It turns elution times into volumes. Absent from older project files.
    public var flowRateMillilitersPerMinute: Double?

    public init(
        materialName: String? = nil,
        materialRefractiveIndex: Double? = nil,
        materialAbsorption: Double? = nil,
        dispersantName: String? = nil,
        dispersantRefractiveIndex: Double? = nil,
        viscosityMillipascalSeconds: Double? = nil,
        dielectricConstant: Double? = nil,
        temperatureCelsius: Double? = nil,
        wavelengthNanometers: Double? = nil,
        scatteringAngleDegrees: Double? = nil,
        zetaModel: ZetaPotentialModel? = nil,
        ionicStrengthMolesPerLiter: Double? = nil,
        particleRadiusNanometers: Double? = nil,
        minimumDiameterNanometers: Double? = nil,
        maximumDiameterNanometers: Double? = nil,
        fitStartLagMicroseconds: Double? = nil,
        fitEndLagMicroseconds: Double? = nil,
        pH: Double? = nil,
        flowRateMillilitersPerMinute: Double? = nil
    ) {
        self.materialName = materialName
        self.materialRefractiveIndex = materialRefractiveIndex
        self.materialAbsorption = materialAbsorption
        self.dispersantName = dispersantName
        self.dispersantRefractiveIndex = dispersantRefractiveIndex
        self.viscosityMillipascalSeconds = viscosityMillipascalSeconds
        self.dielectricConstant = dielectricConstant
        self.temperatureCelsius = temperatureCelsius
        self.wavelengthNanometers = wavelengthNanometers
        self.scatteringAngleDegrees = scatteringAngleDegrees
        self.zetaModel = zetaModel
        self.ionicStrengthMolesPerLiter = ionicStrengthMolesPerLiter
        self.particleRadiusNanometers = particleRadiusNanometers
        self.minimumDiameterNanometers = minimumDiameterNanometers
        self.maximumDiameterNanometers = maximumDiameterNanometers
        self.fitStartLagMicroseconds = fitStartLagMicroseconds
        self.fitEndLagMicroseconds = fitEndLagMicroseconds
        self.pH = pH
        self.flowRateMillilitersPerMinute = flowRateMillilitersPerMinute
    }

    public var isEmpty: Bool { self == SampleProperties() }

    /// Each field of `self`, or of `base` where `self` has none.
    public func overlaid(on base: SampleProperties) -> SampleProperties {
        SampleProperties(
            materialName: materialName ?? base.materialName,
            materialRefractiveIndex: materialRefractiveIndex ?? base.materialRefractiveIndex,
            materialAbsorption: materialAbsorption ?? base.materialAbsorption,
            dispersantName: dispersantName ?? base.dispersantName,
            dispersantRefractiveIndex: dispersantRefractiveIndex ?? base.dispersantRefractiveIndex,
            viscosityMillipascalSeconds: viscosityMillipascalSeconds ?? base.viscosityMillipascalSeconds,
            dielectricConstant: dielectricConstant ?? base.dielectricConstant,
            temperatureCelsius: temperatureCelsius ?? base.temperatureCelsius,
            wavelengthNanometers: wavelengthNanometers ?? base.wavelengthNanometers,
            scatteringAngleDegrees: scatteringAngleDegrees ?? base.scatteringAngleDegrees,
            zetaModel: zetaModel ?? base.zetaModel,
            ionicStrengthMolesPerLiter: ionicStrengthMolesPerLiter ?? base.ionicStrengthMolesPerLiter,
            particleRadiusNanometers: particleRadiusNanometers ?? base.particleRadiusNanometers,
            minimumDiameterNanometers: minimumDiameterNanometers ?? base.minimumDiameterNanometers,
            maximumDiameterNanometers: maximumDiameterNanometers ?? base.maximumDiameterNanometers,
            fitStartLagMicroseconds: fitStartLagMicroseconds ?? base.fitStartLagMicroseconds,
            fitEndLagMicroseconds: fitEndLagMicroseconds ?? base.fitEndLagMicroseconds,
            pH: pH ?? base.pH,
            flowRateMillilitersPerMinute: flowRateMillilitersPerMinute ?? base.flowRateMillilitersPerMinute
        )
    }

    /// The fields every one of `all` has with the same value; mixed or partly
    /// missing fields are nil. Used for averages, so an average never carries a
    /// refractive index that only some of its members had.
    public static func shared(by all: [SampleProperties]) -> SampleProperties {
        guard let first = all.first else { return SampleProperties() }
        func common<T: Equatable>(_ field: KeyPath<SampleProperties, T?>) -> T? {
            guard let value = first[keyPath: field] else { return nil }
            return all.allSatisfy { $0[keyPath: field] == value } ? value : nil
        }
        return SampleProperties(
            materialName: common(\.materialName),
            materialRefractiveIndex: common(\.materialRefractiveIndex),
            materialAbsorption: common(\.materialAbsorption),
            dispersantName: common(\.dispersantName),
            dispersantRefractiveIndex: common(\.dispersantRefractiveIndex),
            viscosityMillipascalSeconds: common(\.viscosityMillipascalSeconds),
            dielectricConstant: common(\.dielectricConstant),
            temperatureCelsius: common(\.temperatureCelsius),
            wavelengthNanometers: common(\.wavelengthNanometers),
            scatteringAngleDegrees: common(\.scatteringAngleDegrees),
            zetaModel: common(\.zetaModel),
            ionicStrengthMolesPerLiter: common(\.ionicStrengthMolesPerLiter),
            particleRadiusNanometers: common(\.particleRadiusNanometers),
            minimumDiameterNanometers: common(\.minimumDiameterNanometers),
            maximumDiameterNanometers: common(\.maximumDiameterNanometers),
            pH: common(\.pH),
            flowRateMillilitersPerMinute: common(\.flowRateMillilitersPerMinute)
            // No fit range: it is chosen on one record's correlogram, and an
            // average is never fitted.
        )
    }

    /// Only the inputs of Mie conversion; the rest are nil.
    public var mieOptics: SampleProperties {
        SampleProperties(
            materialRefractiveIndex: materialRefractiveIndex,
            materialAbsorption: materialAbsorption,
            dispersantRefractiveIndex: dispersantRefractiveIndex,
            wavelengthNanometers: wavelengthNanometers,
            scatteringAngleDegrees: scatteringAngleDegrees
        )
    }

    /// Whether the optical inputs of Mie conversion are the same in both. The .dts
    /// reader stores indices as float32, so 1.59 reads back as 1.5900000334; a value
    /// retyped from the prompt still counts as the same.
    func hasSameMieOptics(as other: SampleProperties) -> Bool {
        func same(_ a: Double?, _ b: Double?) -> Bool {
            switch (a, b) {
            case (nil, nil): true
            case let (a?, b?): abs(a - b) <= 1e-6 * max(1, abs(a), abs(b))
            default: false
            }
        }
        return same(materialRefractiveIndex, other.materialRefractiveIndex)
            && same(materialAbsorption, other.materialAbsorption)
            && same(dispersantRefractiveIndex, other.dispersantRefractiveIndex)
            && same(wavelengthNanometers, other.wavelengthNanometers)
            && same(scatteringAngleDegrees, other.scatteringAngleDegrees)
    }
}

/// One editable setting: its name, unit and the values it accepts.
public enum SampleSetting: String, Sendable, Hashable, CaseIterable, Identifiable {
    case materialRefractiveIndex, materialAbsorption
    case dispersantRefractiveIndex, viscosity, dielectricConstant
    case temperature, wavelength, scatteringAngle
    case ionicStrength, particleRadius
    case minimumDiameter, maximumDiameter
    case pH

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .materialRefractiveIndex: "Refractive index"
        case .materialAbsorption: "Absorption"
        case .dispersantRefractiveIndex: "Refractive index"
        case .viscosity: "Viscosity"
        case .dielectricConstant: "Dielectric constant"
        case .temperature: "Temperature"
        case .wavelength: "Wavelength"
        case .scatteringAngle: "Detector angle"
        case .ionicStrength: "Ionic strength"
        case .particleRadius: "Particle radius"
        case .minimumDiameter: "Smallest size"
        case .maximumDiameter: "Largest size"
        case .pH: "pH"
        }
    }

    /// The name in a sentence, where "refractive index" alone would be ambiguous.
    public var longName: String {
        switch self {
        case .materialRefractiveIndex: "material refractive index"
        case .materialAbsorption: "material absorption"
        case .dispersantRefractiveIndex: "dispersant refractive index"
        case .pH: "pH"
        default: title.lowercased()
        }
    }

    public var unit: String {
        switch self {
        case .materialRefractiveIndex, .materialAbsorption, .dispersantRefractiveIndex, .dielectricConstant, .pH: ""
        case .viscosity: "mPa·s"
        case .temperature: "°C"
        case .wavelength: "nm"
        case .scatteringAngle: "°"
        case .ionicStrength: "mM"
        case .particleRadius, .minimumDiameter, .maximumDiameter: "nm"
        }
    }

    /// The number shown and typed is `stored × displayScale` (ionic strength is
    /// stored in mol/L and typed in mM).
    public var displayScale: Double {
        self == .ionicStrength ? 1000 : 1
    }

    public var keyPath: WritableKeyPath<SampleProperties, Double?> {
        switch self {
        case .materialRefractiveIndex: \.materialRefractiveIndex
        case .materialAbsorption: \.materialAbsorption
        case .dispersantRefractiveIndex: \.dispersantRefractiveIndex
        case .viscosity: \.viscosityMillipascalSeconds
        case .dielectricConstant: \.dielectricConstant
        case .temperature: \.temperatureCelsius
        case .wavelength: \.wavelengthNanometers
        case .scatteringAngle: \.scatteringAngleDegrees
        case .ionicStrength: \.ionicStrengthMolesPerLiter
        case .particleRadius: \.particleRadiusNanometers
        case .minimumDiameter: \.minimumDiameterNanometers
        case .maximumDiameter: \.maximumDiameterNanometers
        case .pH: \.pH
        }
    }

    /// Why `value` (in stored units) can't be used, or nil when it can.
    public func problem(with value: Double) -> String? {
        guard value.isFinite else { return "Enter a finite number." }
        switch self {
        case .materialRefractiveIndex, .dispersantRefractiveIndex:
            return value > 0 ? nil : "The refractive index must be above 0."
        case .materialAbsorption:
            return value >= 0 ? nil : "The absorption can't be negative."
        case .viscosity:
            return value > 0 ? nil : "The viscosity must be above 0."
        case .dielectricConstant:
            return value > 0 ? nil : "The dielectric constant must be above 0."
        case .temperature:
            return value > -273.15 ? nil : "The temperature must be above absolute zero."
        case .wavelength:
            return value > 0 ? nil : "The wavelength must be above 0."
        case .scatteringAngle:
            return value > 0 && value < 180 ? nil : "The detector angle must be between 0° and 180°."
        case .ionicStrength:
            return value >= 0 ? nil : "The ionic strength can't be negative."
        case .particleRadius:
            return value > 0 ? nil : "The particle radius must be above 0."
        case .minimumDiameter, .maximumDiameter:
            return value > 0 ? nil : "The size must be above 0 nm."
        case .pH:
            return (0...14).contains(value) ? nil : "Enter a pH between 0 and 14."
        }
    }
}

extension DLSMeasurement {
    /// What the file stored for this record, gathered from the places importers
    /// put it: the sample properties, the measured temperature, and the dispersant
    /// values on a zeta result.
    public var storedProperties: SampleProperties {
        var stored = sampleProperties
        stored.temperatureCelsius = stored.temperatureCelsius ?? temperatureCelsius
        stored.viscosityMillipascalSeconds = stored.viscosityMillipascalSeconds ?? zeta?.dispersantViscosityCentipoise
        stored.dielectricConstant = stored.dielectricConstant ?? zeta?.dispersantDielectricConstant
        if let conversion = zeta?.conversion {
            // A zeta record DLSKit made reopens with the model and Henry inputs it was made with.
            stored.zetaModel = stored.zetaModel ?? conversion.model
            stored.ionicStrengthMolesPerLiter = stored.ionicStrengthMolesPerLiter ?? conversion.ionicStrengthMolesPerLiter
            stored.particleRadiusNanometers = stored.particleRadiusNanometers ?? conversion.particleRadiusNanometers
        }
        return stored
    }
}

/// Where a size view's volume and number distributions come from.
public enum VolumeNumberSource: Sendable, Hashable {
    /// The instrument's own volume and number, computed with the stored optics.
    case instrument
    /// DLSKit converts the intensity distribution with Mie theory using these optics,
    /// because the record has no volume or number, or the user changed the optics.
    case mie(SampleProperties)
    /// Neither is possible. `missing` names the inputs Mie still needs; it is empty
    /// when the record has no intensity distribution to convert.
    case unavailable(missing: [SampleSetting])
}

/// Turns a record and its settings into what the analyzers take.
public enum SampleSettingsResolver {
    /// The values the analyzers use: the user's overrides, over the file's values,
    /// over water's reference values when the dispersant is water (`waterReference`).
    public static func effective(_ measurement: DLSMeasurement, override: SampleProperties) -> SampleProperties {
        let entered = override.overlaid(on: measurement.storedProperties)
        guard let water = waterReference(measurement, override: override) else { return entered }
        return entered.overlaid(on: water)
    }

    /// Water's viscosity and dielectric constant at the record's temperature
    /// (`water(at:)`), when the dispersant is named water and the temperature is
    /// known and in 0–100 °C. These fill only fields neither the file nor the user
    /// filled.
    public static func waterReference(_ measurement: DLSMeasurement, override: SampleProperties) -> SampleProperties? {
        let entered = override.overlaid(on: measurement.storedProperties)
        guard isWater(entered.dispersantName), let temperature = entered.temperatureCelsius else { return nil }
        return water(at: temperature)
    }

    /// Whether `celsius` counts as 25 °C, where water's values are Malvern's preset.
    public static func isPresetTemperature(_ celsius: Double) -> Bool {
        abs(celsius - 25) <= 0.05
    }

    /// Water's viscosity and dielectric constant at `celsius`, or nil outside
    /// 0–100 °C. At 25 °C these are Malvern's preset (0.8872 cP, 78.5), the numbers
    /// the instrument and the analyzers' own fallbacks use, so a refit repeats the
    /// instrument's result; elsewhere the reference tables (`WaterProperties`).
    public static func water(at celsius: Double) -> SampleProperties? {
        if isPresetTemperature(celsius) {
            return SampleProperties(viscosityMillipascalSeconds: 0.8872, dielectricConstant: 78.5)
        }
        guard let viscosity = WaterProperties.viscosityMillipascalSeconds(celsius: celsius),
              let dielectric = WaterProperties.dielectricConstant(celsius: celsius) else { return nil }
        return SampleProperties(viscosityMillipascalSeconds: viscosity, dielectricConstant: dielectric)
    }

    /// What "Use Water at T °C" enters: `water(at:)` plus water's refractive index.
    public static func waterEntry(at celsius: Double) -> SampleProperties? {
        guard var values = water(at: celsius) else { return nil }
        values.dispersantRefractiveIndex = WaterProperties.refractiveIndex
        return values
    }

    /// Names that mean pure water. Anything else that mentions water ("Water +
    /// 1% Tween 20", "Water/ethanol 50:50") can have a different viscosity, so it
    /// gets no automatic values; "Use Water at T °C" is still one click away.
    static let pureWaterNames: Set<String> = [
        "water", "h2o", "water (h2o)", "water h2o", "pure water", "distilled water", "deionized water",
        "deionised water", "di water", "milli-q water", "milliq water", "mq water", "ultrapure water",
    ]

    static func isWater(_ name: String?) -> Bool {
        guard let name else { return false }
        let normalized = name.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return pureWaterNames.contains(normalized)
    }

    /// `AnalysisSettings` for the analyzers. A wavelength or angle neither the file
    /// nor the user gave takes the Zetasizer Nano values, 633 nm and 173°, and
    /// `assumptions` says so; every other missing value stays nil, so each analyzer
    /// refuses or notes its own fallback as it already does.
    public static func analysisSettings(_ properties: SampleProperties) -> AnalysisSettings {
        AnalysisSettings(
            temperatureCelsius: properties.temperatureCelsius,
            viscosityMillipascalSeconds: properties.viscosityMillipascalSeconds,
            dispersantRefractiveIndex: properties.dispersantRefractiveIndex,
            materialRefractiveIndex: properties.materialRefractiveIndex,
            materialAbsorption: properties.materialAbsorption,
            wavelengthNanometers: properties.wavelengthNanometers ?? 633,
            scatteringAngleDegrees: properties.scatteringAngleDegrees ?? 173,
            zeta: ZetaSettings(
                model: properties.zetaModel ?? .smoluchowski,
                dielectricConstant: properties.dielectricConstant,
                ionicStrengthMolesPerLiter: properties.ionicStrengthMolesPerLiter,
                particleRadiusNanometers: properties.particleRadiusNanometers
            ),
            minimumDiameterNanometers: properties.minimumDiameterNanometers,
            maximumDiameterNanometers: properties.maximumDiameterNanometers,
            dispersantName: properties.dispersantName,
            fitStartLagMicroseconds: properties.fitStartLagMicroseconds,
            fitEndLagMicroseconds: properties.fitEndLagMicroseconds
        )
    }

    /// Plain notes for the optics defaults `analysisSettings` filled in.
    public static func assumptions(_ properties: SampleProperties) -> [String] {
        var notes: [String] = []
        if properties.wavelengthNanometers == nil { notes.append("No wavelength stored; using 633 nm.") }
        if properties.scatteringAngleDegrees == nil { notes.append("No detector angle stored; using 173°.") }
        return notes
    }

    /// The CONTIN size-fit inputs `properties` lacks, in display order. The fit
    /// refuses rather than assume a solvent, since viscosity and refractive index
    /// scale every size it reports.
    public static func missingContinInputs(_ properties: SampleProperties) -> [SampleSetting] {
        var missing: [SampleSetting] = []
        if properties.temperatureCelsius == nil { missing.append(.temperature) }
        if properties.viscosityMillipascalSeconds == nil { missing.append(.viscosity) }
        if properties.dispersantRefractiveIndex == nil { missing.append(.dispersantRefractiveIndex) }
        return missing
    }

    /// Why the entered size range can't be used, or nil when it can. Each end
    /// falls back to the fit's default when it isn't entered.
    public static func sizeRangeProblem(_ properties: SampleProperties) -> String? {
        let defaults = SizeInversionOptions()
        let low = properties.minimumDiameterNanometers ?? defaults.minimumDiameterNanometers
        let high = properties.maximumDiameterNanometers ?? defaults.maximumDiameterNanometers
        guard low >= high else { return nil }
        // Name the default the entered end ran into, not a field the user left empty.
        switch (properties.minimumDiameterNanometers, properties.maximumDiameterNanometers) {
        case (nil, _?): return "The largest size must be above the default smallest size, \(defaults.minimumDiameterNanometers) nm."
        case (_?, nil): return "The smallest size must be below the default largest size, \(Int(defaults.maximumDiameterNanometers)) nm."
        default: return "The smallest size must be below the largest."
        }
    }

    /// The Mie inputs `properties` lacks, in display order.
    public static func missingMieInputs(_ properties: SampleProperties) -> [SampleSetting] {
        var missing: [SampleSetting] = []
        if properties.materialRefractiveIndex == nil { missing.append(.materialRefractiveIndex) }
        if properties.materialAbsorption == nil { missing.append(.materialAbsorption) }
        if properties.dispersantRefractiveIndex == nil { missing.append(.dispersantRefractiveIndex) }
        return missing
    }

    /// The instrument's volume or number (`weighting`) when the record has it and the
    /// optics are the ones the instrument used; otherwise Mie from the intensity
    /// distribution when every input is there. A nil `weighting` asks about both:
    /// the instrument's only when the record has both.
    public static func volumeNumberSource(
        _ measurement: DLSMeasurement,
        override: SampleProperties,
        weighting: DistributionWeighting? = nil
    ) -> VolumeNumberSource {
        let effective = effective(measurement, override: override)
        let distribution = measurement.distribution
        func stored(_ w: DistributionWeighting) -> Bool { distribution?.values(w)?.isEmpty == false }
        let hasStored: Bool = switch weighting {
        case .volume?: stored(.volume)
        case .number?: stored(.number)
        case .intensity?: stored(.intensity)
        case nil: stored(.volume) && stored(.number)
        }
        if hasStored, effective.hasSameMieOptics(as: measurement.storedProperties) {
            return .instrument
        }
        guard let intensity = distribution?.intensityPercent, intensity.contains(where: { $0 > 0 }) else {
            return .unavailable(missing: [])
        }
        let missing = missingMieInputs(effective)
        // Changed optics make the instrument's volume and number wrong for this
        // sample, so they are not shown as a stand-in while an input is missing.
        guard missing.isEmpty else { return .unavailable(missing: missing) }
        return .mie(effective)
    }
}
