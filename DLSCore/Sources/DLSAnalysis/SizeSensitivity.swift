import Foundation

/// First-order sensitivity of the Stokes–Einstein diameter to its inputs.
///
/// From `d = kT q² / (3πηΓ)` with `q = (4πn/λ) sin(θ/2)`:
///
///     δd/d ≈ δT/T − δη/η − δΓ/Γ + 2 δn/n − 2 δλ/λ + cot(θ/2) δθ
///
/// with T in kelvin and θ in radians. Each coefficient is the relative change in
/// diameter per relative (or, for the angle, absolute) change in that input,
/// holding the others fixed. Temperature and viscosity are not independent in a
/// real liquid: a temperature error also changes the viscosity, which this type
/// does not know about. `SizeUncertaintyAnalysis` adds that coupling for water.
public struct StokesEinsteinSensitivity: Sendable, Equatable {
    /// ∂ln d / ∂T, per kelvin (= 1/T).
    public var perKelvin: Double
    /// ∂ln d / ∂ln η (= −1).
    public var viscosityElasticity: Double
    /// ∂ln d / ∂ln Γ (= −1).
    public var decayRateElasticity: Double
    /// ∂ln d / ∂ln n (= 2).
    public var refractiveIndexElasticity: Double
    /// ∂ln d / ∂ln λ (= −2).
    public var wavelengthElasticity: Double
    /// ∂ln d / ∂θ, per radian (= cot(θ/2)).
    public var perRadian: Double

    public init(sample: CumulantsSample) {
        perKelvin = 1 / (sample.temperatureCelsius + 273.15)
        viscosityElasticity = -1
        decayRateElasticity = -1
        refractiveIndexElasticity = 2
        wavelengthElasticity = -2
        let halfAngle = sample.scatteringAngleDegrees * .pi / 360
        perRadian = cos(halfAngle) / sin(halfAngle)
    }

    /// The first-order relative diameter change for these input changes. The
    /// temperature and angle changes are absolute (K, degrees); the others relative.
    public func relativeDiameterChange(
        temperatureKelvin: Double = 0,
        relativeViscosity: Double = 0,
        relativeDecayRate: Double = 0,
        relativeRefractiveIndex: Double = 0,
        relativeWavelength: Double = 0,
        angleDegrees: Double = 0
    ) -> Double {
        perKelvin * temperatureKelvin
            + viscosityElasticity * relativeViscosity
            + decayRateElasticity * relativeDecayRate
            + refractiveIndexElasticity * relativeRefractiveIndex
            + wavelengthElasticity * relativeWavelength
            + perRadian * angleDegrees * .pi / 180
    }
}

extension WaterProperties {
    /// d ln η / dT of liquid water in 1/K, by a central difference over ±0.5 °C on
    /// the viscosity table, or nil outside 0.5–99.5 °C. About −0.022/K at 25 °C:
    /// water's viscosity falls about 2.2% per kelvin there.
    public static func viscosityTemperatureCoefficient(celsius: Double) -> Double? {
        let step = 0.5
        guard let low = viscosityMillipascalSeconds(celsius: celsius - step),
              let high = viscosityMillipascalSeconds(celsius: celsius + step) else { return nil }
        return (log(high) - log(low)) / (2 * step)
    }
}
