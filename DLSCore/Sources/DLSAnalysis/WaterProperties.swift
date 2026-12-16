import Foundation

/// Viscosity and dielectric constant of liquid water at atmospheric pressure,
/// from 0 to 100 °C, for prefilling a water dispersant's settings at the
/// measurement temperature.
///
/// - Viscosity: the CRC Handbook of Chemistry and Physics table for liquid water
///   at 0.1 MPa, interpolated linearly in ln η between 5 °C points (within about
///   0.3% of the 1 °C table).
/// - Dielectric constant: Malmberg and Maryott (1956), J. Res. Natl. Bur. Stand.
///   56, 1–8: εr = 87.740 − 0.40008 t + 9.398×10⁻⁴ t² − 1.410×10⁻⁶ t³.
///
/// Malvern's water preset at 25 °C (0.8872 cP, εr 78.5) differs slightly from
/// these (0.890 cP, 78.30); the analyzers keep using Malvern's numbers at 25 °C.
public enum WaterProperties {
    public static let validCelsius: ClosedRange<Double> = 0...100

    /// Malvern's water preset refractive index. Water's index at 633 nm moves by
    /// less than 0.002 between 0 and 50 °C, below what the size fit resolves.
    public static let refractiveIndex = 1.330

    /// (°C, mPa·s), CRC Handbook.
    static let viscosityTable: [(Double, Double)] = [
        (0, 1.793), (5, 1.519), (10, 1.307), (15, 1.138), (20, 1.002),
        (25, 0.890), (30, 0.798), (35, 0.719), (40, 0.653), (45, 0.596),
        (50, 0.547), (55, 0.504), (60, 0.467), (65, 0.434), (70, 0.404),
        (75, 0.378), (80, 0.355), (85, 0.334), (90, 0.315), (95, 0.298),
        (100, 0.282),
    ]

    /// Viscosity in mPa·s (= cP), or nil outside 0–100 °C.
    public static func viscosityMillipascalSeconds(celsius: Double) -> Double? {
        guard validCelsius.contains(celsius) else { return nil }
        guard let upper = viscosityTable.firstIndex(where: { $0.0 >= celsius }) else { return nil }
        if upper == 0 || viscosityTable[upper].0 == celsius { return viscosityTable[upper].1 }
        let (t0, v0) = viscosityTable[upper - 1]
        let (t1, v1) = viscosityTable[upper]
        let fraction = (celsius - t0) / (t1 - t0)
        return exp(log(v0) + fraction * (log(v1) - log(v0)))
    }

    /// Relative permittivity εr, or nil outside 0–100 °C.
    public static func dielectricConstant(celsius t: Double) -> Double? {
        guard validCelsius.contains(t) else { return nil }
        return 87.740 - 0.40008 * t + 9.398e-4 * t * t - 1.410e-6 * t * t * t
    }

    /// Density of air-free water at 0.1 MPa in g/cm³, or nil outside 0–100 °C.
    /// Kell (1975), J. Chem. Eng. Data 20, 97–105, eq. 16 (0–150 °C):
    /// 998.204 kg/m³ at 20 °C, 993.33 at 37 °C (ITS-90 tables give 998.207 at 20 °C;
    /// the 3 ppm difference is the temperature scale and far below what matters here).
    public static func densityGramsPerCubicCentimeter(celsius t: Double) -> Double? {
        guard validCelsius.contains(t) else { return nil }
        let numerator = 999.83952 + 16.945176 * t - 7.9870401e-3 * t * t - 46.170461e-6 * pow(t, 3)
            + 105.56302e-9 * pow(t, 4) - 280.54253e-12 * pow(t, 5)
        return numerator / (1 + 16.879850e-3 * t) / 1000
    }

    /// Water's refractive index at the sodium D line (589.3 nm) and 20 °C, the value
    /// the ICUMSA sucrose and Hoyt glycerol tables are built on. It is not the 633 nm
    /// index (about 1.3317) or Malvern's preset (`refractiveIndex`).
    public static let refractiveIndexD20 = 1.33299
}
