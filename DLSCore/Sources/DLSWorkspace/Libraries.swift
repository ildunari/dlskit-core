import Foundation

/// A dispersant in the Libraries screen (iOS Figma 16): the values Sample Settings
/// needs for size and zeta analysis.
///
/// Built-in liquids carry handbook values at one temperature, `referenceCelsius`.
/// Viscosity changes by roughly 2% per kelvin for most of them, so applying one at
/// another temperature is flagged (`appliesExactly(at:)`). Water is the exception:
/// it is computed at the record's own temperature with `SampleSettingsResolver`.
public struct DispersantPreset: Sendable, Codable, Equatable, Identifiable {
    public var id: UUID
    public var name: String
    /// Viscosity in mPa·s (cP) at `referenceCelsius`.
    public var viscosityMillipascalSeconds: Double
    public var refractiveIndex: Double
    /// Relative permittivity εr, which zeta conversion needs. nil when unknown.
    public var dielectricConstant: Double?
    public var referenceCelsius: Double
    /// Added by the user rather than shipped with the app.
    public var isCustom: Bool

    public init(
        name: String,
        viscosityMillipascalSeconds: Double,
        refractiveIndex: Double,
        dielectricConstant: Double?,
        referenceCelsius: Double = 25,
        isCustom: Bool = true,
        id: UUID = UUID()
    ) {
        self.id = id
        self.name = name
        self.viscosityMillipascalSeconds = viscosityMillipascalSeconds
        self.refractiveIndex = refractiveIndex
        self.dielectricConstant = dielectricConstant
        self.referenceCelsius = referenceCelsius
        self.isCustom = isCustom
    }

    /// The built-in Water, whose values follow the record's temperature. A custom
    /// entry named Water keeps the values the user typed.
    public var isWater: Bool { !isCustom && SampleSettingsResolver.isWater(name) }

    /// The values to enter for a record at `celsius`. Water's come from
    /// `SampleSettingsResolver.waterEntry(at:)`; nil outside 0–100 °C.
    public func values(at celsius: Double?) -> SampleProperties? {
        if isWater {
            guard let celsius, var water = SampleSettingsResolver.waterEntry(at: celsius) else { return nil }
            water.dispersantName = name
            return water
        }
        return SampleProperties(
            dispersantName: name,
            dispersantRefractiveIndex: refractiveIndex,
            viscosityMillipascalSeconds: viscosityMillipascalSeconds,
            dielectricConstant: dielectricConstant
        )
    }

    /// Whether the stored viscosity is right at `celsius`: within half a kelvin of
    /// the reference temperature, or water at any temperature it covers.
    public func appliesExactly(at celsius: Double?) -> Bool {
        if isWater { return celsius.map { (0...100).contains($0) } ?? false }
        guard let celsius else { return false }
        return abs(celsius - referenceCelsius) <= 0.5
    }

    /// Built-ins keep fixed ids, so a saved choice survives app updates.
    private static func builtIn(_ number: Int, _ name: String, _ viscosity: Double, _ index: Double, _ dielectric: Double?) -> DispersantPreset {
        DispersantPreset(name: name, viscosityMillipascalSeconds: viscosity, refractiveIndex: index,
                         dielectricConstant: dielectric, isCustom: false,
                         id: UUID(uuidString: String(format: "5F2B7E61-0D3A-4C55-9C9E-6A1D2B3C4E%02X", number))!)
    }

    /// Liquids shipped with the app. Viscosity at 25 °C and relative permittivity
    /// near 20 °C from the CRC Handbook of Chemistry and Physics; refractive index
    /// is n_D (589 nm) at 20 °C, which sits within about 0.003 of the value at
    /// 633 nm. Water's numbers here are only shown; applying it uses
    /// `SampleSettingsResolver.waterEntry(at:)` at the record's temperature.
    public static let builtIns: [DispersantPreset] = [
        builtIn(1, "Water", 0.8872, 1.330, 78.5),
        builtIn(2, "Methanol", 0.544, 1.329, 33.0),
        builtIn(3, "Ethanol", 1.074, 1.361, 25.3),
        builtIn(4, "2-Propanol", 2.038, 1.378, 20.2),
        builtIn(5, "Acetone", 0.306, 1.359, 21.0),
        builtIn(6, "Acetonitrile", 0.369, 1.344, 36.6),
        builtIn(7, "Dimethyl sulfoxide", 1.987, 1.479, 47.2),
        builtIn(8, "N,N-Dimethylformamide", 0.794, 1.431, 38.3),
        builtIn(9, "Tetrahydrofuran", 0.456, 1.405, 7.5),
        builtIn(10, "Toluene", 0.560, 1.496, 2.38),
        builtIn(11, "Chloroform", 0.537, 1.446, 4.81),
        builtIn(12, "Hexane", 0.300, 1.375, 1.89),
    ]
}

/// A particle material in the Libraries screen: the complex refractive index the
/// Mie conversion needs, for a 633 nm laser.
public struct MaterialPreset: Sendable, Codable, Hashable, Identifiable {
    public var id: UUID
    public var name: String
    public var refractiveIndex: Double
    /// The imaginary part of the refractive index (0 for a clear material).
    public var absorption: Double
    public var isCustom: Bool

    public init(name: String, refractiveIndex: Double, absorption: Double, isCustom: Bool = true, id: UUID = UUID()) {
        self.id = id
        self.name = name
        self.refractiveIndex = refractiveIndex
        self.absorption = absorption
        self.isCustom = isCustom
    }

    public var values: SampleProperties {
        SampleProperties(materialName: name, materialRefractiveIndex: refractiveIndex, materialAbsorption: absorption)
    }

    /// Nominal values at 633 nm. Real particles vary (crosslinking, porosity,
    /// coatings), so these are starting points to check, not measurements.
    public static let builtIns: [MaterialPreset] = [
        MaterialPreset(name: "Polystyrene latex", refractiveIndex: 1.590, absorption: 0.010, isCustom: false,
                       id: UUID(uuidString: "5F2B7E61-0D3A-4C55-9C9E-6A1D2B3C4D01")!),
        MaterialPreset(name: "Silica", refractiveIndex: 1.457, absorption: 0, isCustom: false,
                       id: UUID(uuidString: "5F2B7E61-0D3A-4C55-9C9E-6A1D2B3C4D02")!),
        MaterialPreset(name: "Protein", refractiveIndex: 1.450, absorption: 0.001, isCustom: false,
                       id: UUID(uuidString: "5F2B7E61-0D3A-4C55-9C9E-6A1D2B3C4D03")!),
        MaterialPreset(name: "Gold", refractiveIndex: 0.200, absorption: 3.320, isCustom: false,
                       id: UUID(uuidString: "5F2B7E61-0D3A-4C55-9C9E-6A1D2B3C4D04")!),
    ]

    /// The Edit Result sheet's Material menu: Malvern's defaults for the two
    /// materials DLS users meet most. Anything else is typed there: a guessed
    /// index would change every volume and number value.
    public static let library: [MaterialPreset] = builtIns.filter { ["Polystyrene latex", "Protein"].contains($0.name) }
}
