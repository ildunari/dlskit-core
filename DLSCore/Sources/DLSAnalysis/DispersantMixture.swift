import Foundation

/// A component the dispersant builder knows. Each one carries only data from a
/// cited table or correlation; where none is built in, the property it would
/// affect is reported as unavailable rather than guessed. docs/dispersants.md has
/// the sources and limits.
public enum DispersantComponent: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    case water
    case sucrose
    case glycerol
    case ethanol
    case sodiumChloride
    /// The salts of phosphate-buffered saline (1× PBS is 0.80 % NaCl, 0.02 % KCl,
    /// 0.144 % Na₂HPO₄ and 0.024 % KH₂PO₄ w/v), counted as NaCl by mass.
    case pbsSalts

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .water: "Water"
        case .sucrose: "Sucrose"
        case .glycerol: "Glycerol"
        case .ethanol: "Ethanol"
        case .sodiumChloride: "NaCl"
        case .pbsSalts: "PBS salts"
        }
    }

    /// One line on what is modelled for this component, for the component menu.
    public var summary: String {
        switch self {
        case .water: "CRC viscosity, Kell density, Malmberg–Maryott dielectric constant"
        case .sucrose: "Up to 60 %. Viscosity 0–40 °C (NBS), dielectric constant measured 20–30 °C"
        case .glycerol: "Viscosity (Cheng 2008) and density (Volk and Kähler 2018). No dielectric constant"
        case .ethanol: "Not modelled: water–ethanol mixtures are strongly non-ideal"
        case .sodiumChloride: "Up to 10 % for viscosity, 5 % for refractive index"
        case .pbsSalts: "Counted as NaCl by mass (NaCl is 81 % of the salts in 1× PBS)"
        }
    }

    var isSalt: Bool { self == .sodiumChloride || self == .pbsSalts }
}

/// One row of a dispersant: a component and its share of the whole solution by weight.
public struct DispersantIngredient: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    public var component: DispersantComponent
    /// Percent by weight of the whole solution (% w/w).
    public var percentByWeight: Double

    public init(id: UUID = UUID(), component: DispersantComponent, percentByWeight: Double) {
        self.id = id
        self.component = component
        self.percentByWeight = percentByWeight
    }
}

/// A computed property: a value, a value with a caveat, or a reason there is none.
public enum MixtureValue: Sendable, Hashable {
    case computed(Double)
    /// A number that rests on an approximation the note names.
    case estimate(Double, note: String)
    case unavailable(reason: String)

    public var value: Double? {
        switch self {
        case .computed(let value), .estimate(let value, _): value
        case .unavailable: nil
        }
    }

    /// The caveat or the reason, when there is one.
    public var note: String? {
        switch self {
        case .computed: nil
        case .estimate(_, let note): note
        case .unavailable(let reason): reason
        }
    }

    public var isEstimate: Bool {
        if case .estimate = self { true } else { false }
    }
}

/// A mixture's properties at one temperature.
public struct DispersantProperties: Sendable, Hashable {
    public var celsius: Double
    /// mPa·s, the same number as cP.
    public var viscosity: MixtureValue
    /// Refractive index at 589 nm (sodium D line), the wavelength the reference
    /// tables use. At 633 nm water's index is about 0.0013 lower.
    public var refractiveIndex: MixtureValue
    /// Static relative permittivity εr.
    public var dielectricConstant: MixtureValue
    /// g/cm³.
    public var density: MixtureValue
}

/// A dispersant made of components given in % w/w, and its viscosity, refractive
/// index and dielectric constant at a temperature.
///
/// The model treats water as the solvent and every other component as changing it:
///
/// - **Viscosity:** water's viscosity at T (CRC table, `WaterProperties`) times each
///   component's viscosity relative to water at its mass fraction in the whole
///   solution: sucrose from the NBS tables, glycerol from Cheng (2008), salts from the
///   CRC NaCl table. With one such component this is that binary system's data.
///   With two or more at 5 % or above the factors are multiplied as if independent,
///   and the result is labelled an estimate.
/// - **Density:** 1/ρ = w_water/ρ_water(T) + Σ wᵢvᵢ, with apparent specific volumes vᵢ.
/// - **Refractive index:** Lorentz–Lorenz with additive specific refractions,
///   (n² − 1)/(n² + 2) = ρ Σ wᵢrᵢ, at 589 nm. Temperature enters through the density.
/// - **Dielectric constant:** water's (Malmberg and Maryott 1956), lowered by sucrose
///   as Malmberg and Maryott (1950) measured. Salts are left out and the value is
///   labelled an estimate. Glycerol and ethanol have no built-in data, so any
///   mixture with them has no dielectric constant.
///
/// Refutas' viscosity blending index is not used: it is a petroleum blending rule
/// and is far off for aqueous mixtures (about 7.7 mPa·s for 50 % glycerol at 20 °C,
/// where 6.0 is measured).
public struct DispersantMixture: Sendable, Hashable, Codable {
    public var ingredients: [DispersantIngredient]

    /// The temperatures the builder tabulates, °C.
    public static let standardTemperatures: [Double] = [20, 25, 37]

    /// How far the amounts may add up from 100 %.
    public static let totalTolerance = 0.05

    /// Two concentrated components at or above this mass fraction make the viscosity
    /// an estimate.
    static let concentratedFraction = 0.05

    public init(ingredients: [DispersantIngredient] = []) {
        self.ingredients = ingredients
    }

    /// Water, with sucrose and PBS salts as an example of the builder's use.
    public static let example = DispersantMixture(ingredients: [
        DispersantIngredient(component: .water, percentByWeight: 94.1),
        DispersantIngredient(component: .sucrose, percentByWeight: 5),
        DispersantIngredient(component: .pbsSalts, percentByWeight: 0.9),
    ])

    public var totalPercent: Double {
        ingredients.reduce(0) { $0 + $1.percentByWeight }
    }

    /// Why the composition can't be computed, in display order; empty when it can.
    public var problems: [String] {
        var problems: [String] = []
        if ingredients.isEmpty { problems.append("Add at least one component.") }
        if ingredients.contains(where: { !$0.percentByWeight.isFinite || $0.percentByWeight < 0 || $0.percentByWeight > 100 }) {
            problems.append("Amounts must be numbers from 0 to 100.")
        }
        var seen: Set<DispersantComponent> = []
        var repeated: [DispersantComponent] = []
        for ingredient in ingredients {
            let (inserted, _) = seen.insert(ingredient.component)
            if !inserted, !repeated.contains(ingredient.component) { repeated.append(ingredient.component) }
        }
        for component in repeated {
            problems.append("\(component.name) is listed more than once.")
        }
        let total = totalPercent
        if !ingredients.isEmpty, total.isFinite, abs(total - 100) > Self.totalTolerance {
            problems.append("The amounts add up to \(Self.format(total)) % w/w. They must add up to 100.")
        }
        return problems
    }

    /// Mass fractions by component, without zero rows.
    var massFractions: [DispersantComponent: Double] {
        var fractions: [DispersantComponent: Double] = [:]
        for ingredient in ingredients where ingredient.percentByWeight > 0 {
            fractions[ingredient.component, default: 0] += ingredient.percentByWeight / 100
        }
        return fractions
    }

    /// The components present, in `DispersantComponent` order.
    public var components: [DispersantComponent] {
        let fractions = massFractions
        return DispersantComponent.allCases.filter { fractions[$0] != nil }
    }

    // MARK: Properties

    public func properties(atCelsius celsius: Double) -> DispersantProperties {
        if let problem = problems.first {
            let missing = MixtureValue.unavailable(reason: problem)
            return DispersantProperties(celsius: celsius, viscosity: missing, refractiveIndex: missing, dielectricConstant: missing, density: missing)
        }
        let fractions = massFractions
        if fractions[.ethanol] != nil {
            let reason = "Water–ethanol mixtures are strongly non-ideal (the viscosity peaks near 40–50 % w/w and the volume shrinks by up to about 3.5 %), and no validated data are built in. Enter measured values."
            let missing = MixtureValue.unavailable(reason: reason)
            return DispersantProperties(celsius: celsius, viscosity: missing, refractiveIndex: missing, dielectricConstant: missing, density: missing)
        }
        let water = fractions[.water] ?? 0
        let salts = (fractions[.sodiumChloride] ?? 0) + (fractions[.pbsSalts] ?? 0)
        let sucrose = fractions[.sucrose] ?? 0
        if water <= 0, sucrose > 0 || salts > 0 {
            let missing = MixtureValue.unavailable(reason: "Sucrose and salts are modelled only as solutes in water.")
            return DispersantProperties(celsius: celsius, viscosity: missing, refractiveIndex: missing, dielectricConstant: missing, density: missing)
        }
        let mixtureDensity = density(fractions, celsius: celsius)
        return DispersantProperties(
            celsius: celsius,
            viscosity: viscosity(fractions, celsius: celsius),
            refractiveIndex: refractiveIndex(fractions, density: mixtureDensity),
            dielectricConstant: dielectricConstant(fractions, celsius: celsius),
            density: mixtureDensity
        )
    }

    private func viscosity(_ fractions: [DispersantComponent: Double], celsius: Double) -> MixtureValue {
        guard let waterViscosity = WaterProperties.viscosityMillipascalSeconds(celsius: celsius) else {
            let reason = fractions[.water] == nil && fractions[.glycerol] != nil
                ? "Cheng's glycerol correlation covers 0–100 °C."
                : "Water's viscosity is tabulated for 0–100 °C."
            return .unavailable(reason: reason)
        }
        var factor = 1.0
        if let sucrose = fractions[.sucrose] {
            guard SucroseSolution.massFractions.contains(sucrose) else {
                return .unavailable(reason: "Sucrose viscosity is tabulated up to 60 % w/w.")
            }
            guard let relative = SucroseSolution.relativeViscosity(massFraction: sucrose, celsius: celsius) else {
                return .unavailable(reason: "Sucrose viscosity is tabulated for 0–40 °C.")
            }
            factor *= relative
        }
        if let glycerol = fractions[.glycerol] {
            guard (0...1).contains(glycerol) else {
                return .unavailable(reason: "Glycerol amount must be between 0 and 100 % w/w.")
            }
            guard let relative = GlycerolSolution.relativeViscosity(massFraction: glycerol, celsius: celsius) else {
                return .unavailable(reason: "Cheng's glycerol correlation covers 0–100 °C.")
            }
            factor *= relative
        }
        let salts = (fractions[.sodiumChloride] ?? 0) + (fractions[.pbsSalts] ?? 0)
        if salts > 0 {
            guard let relative = SalineSolution.relativeViscosity(massFraction: salts) else {
                return .unavailable(reason: "Salt viscosity is tabulated up to 10 % w/w NaCl.")
            }
            factor *= relative
        }
        let value = waterViscosity * factor
        // NaCl and PBS salts are summed into one salt viscosity factor above, so check
        // their combined mass fraction as a single solute group rather than two factors.
        var concentratedNames: [String] = []
        if let sucrose = fractions[.sucrose], sucrose >= Self.concentratedFraction {
            concentratedNames.append(DispersantComponent.sucrose.name)
        }
        if let glycerol = fractions[.glycerol], glycerol >= Self.concentratedFraction {
            concentratedNames.append(DispersantComponent.glycerol.name)
        }
        if salts >= Self.concentratedFraction {
            let hasNaCl = (fractions[.sodiumChloride] ?? 0) > 0
            let hasPBS = (fractions[.pbsSalts] ?? 0) > 0
            if hasNaCl && hasPBS {
                concentratedNames.append("salts (NaCl + PBS salts)")
            } else if hasNaCl {
                concentratedNames.append(DispersantComponent.sodiumChloride.name)
            } else {
                concentratedNames.append(DispersantComponent.pbsSalts.name)
            }
        }
        if concentratedNames.count >= 2 {
            return .estimate(value, note: "\(Self.list(concentratedNames)) are each at 5 % or more; their effects on viscosity are multiplied as if independent.")
        }
        return .computed(value)
    }

    private func density(_ fractions: [DispersantComponent: Double], celsius: Double) -> MixtureValue {
        guard let waterDensity = WaterProperties.densityGramsPerCubicCentimeter(celsius: celsius) else {
            return .unavailable(reason: "Water's density is modelled for 0–100 °C.")
        }
        if let sucrose = fractions[.sucrose], !SucroseSolution.massFractions.contains(sucrose) {
            return .unavailable(reason: "Sucrose density and refractive index are modelled up to 60 % w/w.")
        }
        let salts = (fractions[.sodiumChloride] ?? 0) + (fractions[.pbsSalts] ?? 0)
        if salts > SalineSolution.maximumMassFraction {
            return .unavailable(reason: "Salt density and refractive index are modelled up to 5 % w/w.")
        }
        if fractions[.glycerol] != nil, !GlycerolSolution.validCelsius.contains(celsius) {
            return .unavailable(reason: "The glycerol density model covers 0–100 °C.")
        }
        var specificVolume = (fractions[.water] ?? 0) / waterDensity
        for (component, w) in fractions {
            switch component {
            case .water, .ethanol: break
            case .sucrose: specificVolume += w * SucroseSolution.apparentSpecificVolume(massFraction: w)
            case .glycerol: specificVolume += w * GlycerolSolution.apparentSpecificVolume(massFraction: w, celsius: celsius)
            case .sodiumChloride, .pbsSalts: specificVolume += w * SalineSolution.apparentSpecificVolume
            }
        }
        guard specificVolume > 0 else { return .unavailable(reason: "No components.") }
        return .computed(1 / specificVolume)
    }

    private func refractiveIndex(_ fractions: [DispersantComponent: Double], density: MixtureValue) -> MixtureValue {
        guard let rho = density.value else {
            return .unavailable(reason: density.note ?? "The density is unknown.")
        }
        var refraction = 0.0
        for (component, w) in fractions {
            switch component {
            case .water: refraction += w * Self.waterSpecificRefraction
            case .sucrose: refraction += w * SucroseSolution.specificRefraction(massFraction: w)
            case .glycerol: refraction += w * GlycerolSolution.specificRefraction
            case .sodiumChloride, .pbsSalts: refraction += w * SalineSolution.specificRefraction
            case .ethanol: break
            }
        }
        let lorentz = rho * refraction
        guard lorentz > 0, lorentz < 1 else { return .unavailable(reason: "The Lorentz–Lorenz sum is out of range.") }
        return .computed(((1 + 2 * lorentz) / (1 - lorentz)).squareRoot())
    }

    /// Water's specific refraction at 589 nm, cm³/g, from n_D = 1.33299 and Kell's
    /// density at 20 °C. It reproduces water's n_D within 0.0001 from 20 to 40 °C.
    static let waterSpecificRefraction: Double = {
        let n = WaterProperties.refractiveIndexD20
        let rho = WaterProperties.densityGramsPerCubicCentimeter(celsius: 20) ?? 0.998206
        return (n * n - 1) / ((n * n + 2) * rho)
    }()

    private func dielectricConstant(_ fractions: [DispersantComponent: Double], celsius: Double) -> MixtureValue {
        if fractions[.glycerol] != nil {
            return .unavailable(reason: "No validated dielectric data for water–glycerol are built in. Enter a measured value.")
        }
        guard let water = WaterProperties.dielectricConstant(celsius: celsius) else {
            return .unavailable(reason: "Water's dielectric constant is modelled for 0–100 °C.")
        }
        var value = water
        var notes: [String] = []
        if let sucrose = fractions[.sucrose] {
            guard SucroseSolution.massFractions.contains(sucrose) else {
                return .unavailable(reason: "The sucrose dielectric data stop at 60 % w/w.")
            }
            value -= SucroseSolution.dielectricDecrement(percent: sucrose * 100, celsius: celsius)
            if !SucroseSolution.measuredDielectricCelsius.contains(celsius) {
                notes.append("The sucrose correction is extrapolated from measurements at 20–30 °C.")
            }
        }
        let salts = (fractions[.sodiumChloride] ?? 0) + (fractions[.pbsSalts] ?? 0)
        if salts > 0 {
            notes.append("The salts' own lowering of the dielectric constant (about 1–2 % at 150 mM) is not included.")
        }
        return notes.isEmpty ? .computed(value) : .estimate(value, note: notes.joined(separator: " "))
    }

    // MARK: Method notes

    /// The methods and sources behind the values, for the components present.
    public var methodNotes: [String] {
        let present = Set(components)
        var viscosity = ["water (CRC Handbook)"]
        if present.contains(.sucrose) { viscosity.append("sucrose (NBS Circular 440 Supplement, 1958)") }
        if present.contains(.glycerol) { viscosity.append("glycerol (Cheng 2008)") }
        if present.contains(.sodiumChloride) || present.contains(.pbsSalts) { viscosity.append("salts as NaCl (CRC Handbook, 20 °C)") }
        var notes = ["Viscosity: \(viscosity.joined(separator: " × "))."]
        notes.append("Refractive index: Lorentz–Lorenz with additive specific refractions, at 589 nm.")
        var dielectric = "Dielectric constant: water (Malmberg and Maryott 1956)"
        if present.contains(.sucrose) { dielectric += ", sucrose correction (Malmberg and Maryott 1950)" }
        notes.append(dielectric + ".")
        return notes
    }

    /// "A and B", "A, B and C".
    static func list(_ names: [String]) -> String {
        guard names.count > 1, let last = names.last else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// A number with up to two decimals, for messages.
    public static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)))
    }
}
