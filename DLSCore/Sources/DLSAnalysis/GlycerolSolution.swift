import Foundation

/// Water–glycerol mixtures: Cheng's viscosity correlation, Volk and Kähler's density
/// model and Hoyt's refractive index table. Method and limits: docs/dispersants.md.
enum GlycerolSolution {
    /// Cheng's correlation and Volk and Kähler's density model cover 0–100 °C.
    static let validCelsius: ClosedRange<Double> = 0...100

    /// η/η_water of a glycerol–water mixture with glycerol mass fraction `w`.
    ///
    /// Cheng (2008), Ind. Eng. Chem. Res. 47, 3285–3288:
    /// η = η_w^α η_g^(1−α), α = 1 − C + abC(1 − C)/(aC + b(1 − C)),
    /// a = 0.705 − 0.0017T, b = (4.9 + 0.036T)a^2.5, with Cheng's own pure-water and
    /// pure-glycerol viscosities. The ratio to Cheng's water is returned, so the
    /// mixture model multiplies it by the CRC water table like every other component.
    static func relativeViscosity(massFraction c: Double, celsius t: Double) -> Double? {
        guard (0...1).contains(c), validCelsius.contains(t) else { return nil }
        let water = chengWaterViscosity(celsius: t)
        let glycerol = chengGlycerolViscosity(celsius: t)
        let a = 0.705 - 0.0017 * t
        let b = (4.9 + 0.036 * t) * pow(a, 2.5)
        let denominator = a * c + b * (1 - c)
        let alpha = 1 - c + (denominator > 0 ? a * b * c * (1 - c) / denominator : 0)
        let mixture = pow(water, alpha) * pow(glycerol, 1 - alpha)
        return mixture / water
    }

    /// Cheng (2008), mPa·s.
    static func chengWaterViscosity(celsius t: Double) -> Double {
        1.790 * exp((-1230 - t) * t / (36100 + 360 * t))
    }

    /// Cheng (2008), mPa·s: 1412 mPa·s at 20 °C.
    static func chengGlycerolViscosity(celsius t: Double) -> Double {
        12100 * exp((-1233 + t) * t / (9900 + 70 * t))
    }

    /// Density of the mixture in g/cm³. Volk and Kähler (2018), Exp. Fluids 59, 75:
    /// the ideal volume-additive density times a contraction factor
    /// κ = 1 + A sin(π C^1.31)^0.81, A = 1.78×10⁻⁶T² − 1.82×10⁻⁴T + 1.41×10⁻²,
    /// with ρ_g = 1273 − 0.612T and ρ_w = 1000(1 − |(T − 3.98)/615|^1.71) kg/m³.
    static func density(massFraction c: Double, celsius t: Double) -> Double {
        let water = 1000 * (1 - pow(abs((t - 3.98) / 615), 1.71))
        let glycerol = 1273 - 0.612 * t
        guard c > 0 else { return water / 1000 }
        let ideal = 1 / ((1 - c) / water + c / glycerol)
        let a = 1.78e-6 * t * t - 1.82e-4 * t + 1.41e-2
        let kappa = 1 + a * pow(sin(Double.pi * pow(c, 1.31)), 0.81)
        return kappa * ideal / 1000
    }

    /// Apparent specific volume of glycerol, cm³/g, in a mixture where its mass
    /// fraction is `c`: what Volk and Kähler's density leaves after the water's own
    /// volume (their water density, so the two cancel consistently).
    static func apparentSpecificVolume(massFraction c: Double, celsius t: Double) -> Double {
        let water = (1 - pow(abs((t - 3.98) / 615), 1.71))
        guard c > 0 else { return 1000 / (1273 - 0.612 * t) }
        return (1 / density(massFraction: c, celsius: t) - (1 - c) / water) / c
    }

    /// Apparent specific refraction (n² − 1)/((n² + 2)ρ) of glycerol at 589 nm, cm³/g.
    /// Hoyt (1934), Ind. Eng. Chem. 26, 329–332 (n_D at 20 °C, 0–100 % in 1 % steps)
    /// with Volk and Kähler's densities gives 0.2227–0.2234 from 10 to 100 %; this is
    /// the mean.
    static let specificRefraction = 0.2229
}

/// Sodium chloride, and phosphate-buffered saline counted as sodium chloride by
/// mass, in water. Method and limits: docs/dispersants.md.
enum SalineSolution {
    /// NaCl mass fraction the viscosity table covers.
    static let viscosityMassFractions: ClosedRange<Double> = 0...0.10

    /// Viscosity in mPa·s of NaCl solutions at 20 °C: 0, 0.5, 1, 2, … 10 % by weight.
    /// CRC Handbook of Chemistry and Physics, 86th ed. (2005), Concentrative
    /// properties of aqueous solutions, p. 8-116 (water at 1.002).
    static let viscosityPercents: [Double] = [0, 0.5, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]
    static let viscosity20: [Double] = [1.002, 1.011, 1.02, 1.036, 1.052, 1.068, 1.085, 1.104, 1.124, 1.145, 1.168, 1.193]

    /// η/η_water at NaCl mass fraction `w`: the CRC table at 20 °C divided by water,
    /// interpolated linearly. Used at every temperature: the Jones–Dole B coefficient
    /// of NaCl rises with temperature, which moves the relative viscosity of 0.9 %
    /// saline by a few tenths of a percent between 20 and 37 °C; this leaves that out.
    static func relativeViscosity(massFraction w: Double) -> Double? {
        guard viscosityMassFractions.contains(w) else { return nil }
        let percent = min(w * 100, 10)
        guard let upper = viscosityPercents.firstIndex(where: { $0 >= percent }) else { return nil }
        if upper == 0 { return 1 }
        let p0 = viscosityPercents[upper - 1], p1 = viscosityPercents[upper]
        let fraction = (percent - p0) / (p1 - p0)
        let eta = viscosity20[upper - 1] + fraction * (viscosity20[upper] - viscosity20[upper - 1])
        return eta / viscosity20[0]
    }

    /// Apparent specific volume of NaCl in dilute water, cm³/g (about 17.5 cm³/mol).
    /// With it the CRC Handbook densities of 1 and 5 % NaCl at 20 °C (1.0053 and
    /// 1.0340 g/cm³) come out within 0.0005 g/cm³.
    static let apparentSpecificVolume = 0.30

    /// Apparent specific refraction of NaCl at 589 nm, cm³/g (molar refraction about
    /// 9.1 cm³/mol), from the CRC Handbook refractive indices of 1 and 5 % NaCl at
    /// 20 °C (1.3347 and 1.3418).
    static let specificRefraction = 0.155

    /// The mass fraction up to which density and refractive index are modelled.
    static let maximumMassFraction = 0.05
}
