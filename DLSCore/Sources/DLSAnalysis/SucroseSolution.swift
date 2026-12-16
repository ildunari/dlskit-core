import Foundation

/// Aqueous sucrose: viscosity, apparent specific volume, specific refraction and
/// dielectric decrement, each from a measured reference table or the equation its
/// authors fitted to their measurements. Method and limits: docs/dispersants.md.
enum SucroseSolution {
    /// Mass fractions the viscosity, density and refractive index cover.
    static let massFractions: ClosedRange<Double> = 0...0.60
    /// Temperatures the viscosity covers: NBS Table 132 runs 0–40 °C.
    static let viscosityCelsius: ClosedRange<Double> = 0...40
    /// Malmberg and Maryott measured the dielectric constant at 20, 25 and 30 °C.
    static let measuredDielectricCelsius: ClosedRange<Double> = 20...30

    // MARK: Viscosity

    /// Viscosity relative to water, η/η_H2O, at 20 °C for 0–20 % sucrose by weight
    /// in 1 % steps. NBS Circular 440 Supplement (Swindells, Snyder, Hardy and
    /// Golden, 1958), Table 131.
    static let relativeViscosity20: [Double] = [
        1.000, 1.026, 1.053, 1.082, 1.112, 1.144, 1.177, 1.213, 1.251, 1.291,
        1.333, 1.378, 1.426, 1.477, 1.531, 1.589, 1.650, 1.716, 1.786, 1.861, 1.941,
    ]

    /// Temperatures of `viscosityTable`'s columns, °C.
    static let tableCelsius: [Double] = [0, 5, 10, 15, 20, 25, 30, 35, 40]

    /// Viscosity in mPa·s (= cP) of 20–60 % sucrose by weight in 1 % steps (rows) at
    /// `tableCelsius` (columns). NBS Circular 440 Supplement (1958), Table 132, on
    /// the basis η(water, 20 °C) = 1.0020 cP; stated accuracy about 0.1 % for the
    /// measured range (30–75 %, 0–35 °C), with 20 % fixed by Jones and Stauffer (1937).
    static let viscosityTable: [[Double]] = [
        [3.782, 3.137, 2.642, 2.254, 1.945, 1.695, 1.493, 1.325, 1.184], // 20 %
        [3.977, 3.293, 2.768, 2.357, 2.031, 1.769, 1.555, 1.379, 1.231], // 21 %
        [4.187, 3.46, 2.904, 2.469, 2.124, 1.846, 1.622, 1.436, 1.281], // 22 %
        [4.415, 3.642, 3.05, 2.589, 2.224, 1.931, 1.692, 1.497, 1.333], // 23 %
        [4.661, 3.838, 3.208, 2.719, 2.331, 2.021, 1.769, 1.563, 1.39], // 24 %
        [4.931, 4.051, 3.38, 2.859, 2.447, 2.118, 1.852, 1.634, 1.451], // 25 %
        [5.223, 4.282, 3.565, 3.01, 2.573, 2.223, 1.941, 1.709, 1.516], // 26 %
        [5.542, 4.533, 3.767, 3.175, 2.708, 2.336, 2.037, 1.791, 1.587], // 27 %
        [5.889, 4.807, 3.986, 3.352, 2.855, 2.459, 2.14, 1.88, 1.663], // 28 %
        [6.271, 5.107, 4.225, 3.546, 3.015, 2.592, 2.251, 1.974, 1.744], // 29 %
        [6.692, 5.435, 4.487, 3.757, 3.187, 2.735, 2.373, 2.078, 1.833], // 30 %
        [7.148, 5.794, 4.772, 3.988, 3.376, 2.892, 2.504, 2.188, 1.927], // 31 %
        [7.653, 6.187, 5.084, 4.239, 3.581, 3.062, 2.645, 2.306, 2.029], // 32 %
        [8.214, 6.623, 5.428, 4.515, 3.806, 3.246, 2.799, 2.437, 2.141], // 33 %
        [8.841, 7.106, 5.808, 4.818, 4.052, 3.448, 2.967, 2.578, 2.26], // 34 %
        [9.543, 7.645, 6.23, 5.154, 4.323, 3.67, 3.15, 2.732, 2.39], // 35 %
        [10.31, 8.234, 6.693, 5.524, 4.621, 3.914, 3.353, 2.901, 2.532], // 36 %
        [11.19, 8.904, 7.212, 5.933, 4.95, 4.182, 3.573, 3.083, 2.687], // 37 %
        [12.17, 9.651, 7.791, 6.389, 5.315, 4.476, 3.815, 3.285, 2.856], // 38 %
        [13.27, 10.49, 8.436, 6.895, 5.718, 4.803, 4.082, 3.506, 3.039], // 39 %
        [14.55, 11.44, 9.166, 7.463, 6.167, 5.164, 4.375, 3.747, 3.241], // 40 %
        [16.0, 12.53, 9.992, 8.102, 6.671, 5.565, 4.701, 4.014, 3.461], // 41 %
        [17.67, 13.76, 10.93, 8.821, 7.234, 6.014, 5.063, 4.31, 3.706], // 42 %
        [19.58, 15.17, 11.98, 9.63, 7.867, 6.515, 5.467, 4.639, 3.977], // 43 %
        [21.76, 16.77, 13.18, 10.55, 8.579, 7.077, 5.917, 5.004, 4.277], // 44 %
        [24.29, 18.6, 14.55, 11.59, 9.383, 7.71, 6.421, 5.412, 4.611], // 45 %
        [27.22, 20.72, 16.11, 12.77, 10.3, 8.423, 6.988, 5.869, 4.983], // 46 %
        [30.6, 23.15, 17.91, 14.12, 11.33, 9.231, 7.628, 6.381, 5.4], // 47 %
        [34.56, 25.99, 19.98, 15.67, 12.51, 10.15, 8.35, 6.96, 5.868], // 48 %
        [39.22, 29.3, 22.39, 17.47, 13.87, 11.2, 9.171, 7.613, 6.395], // 49 %
        [44.74, 33.18, 25.21, 19.53, 15.43, 12.4, 10.11, 8.358, 6.991], // 50 %
        [51.29, 37.76, 28.48, 21.94, 17.24, 13.78, 11.18, 9.203, 7.669], // 51 %
        [59.11, 43.18, 32.34, 24.76, 19.34, 15.37, 12.41, 10.17, 8.439], // 52 %
        [68.51, 49.64, 36.91, 28.08, 21.79, 17.23, 13.84, 11.28, 9.321], // 53 %
        [79.92, 57.42, 42.38, 32.0, 24.68, 19.39, 15.49, 12.57, 10.34], // 54 %
        [93.86, 66.82, 48.9, 36.65, 28.07, 21.93, 17.42, 14.06, 11.5], // 55 %
        [111.0, 78.27, 56.79, 42.23, 32.12, 24.92, 19.68, 15.8, 12.86], // 56 %
        [132.3, 92.35, 66.39, 48.96, 36.95, 28.48, 22.35, 17.83, 14.44], // 57 %
        [159.0, 109.5, 78.15, 57.12, 42.78, 32.73, 25.51, 20.22, 16.29], // 58 %
        [192.5, 131.5, 92.7, 67.12, 49.84, 37.83, 29.28, 23.06, 18.46], // 59 %
        [235.7, 159.1, 110.9, 79.49, 58.49, 44.03, 33.82, 26.46, 21.04], // 60 %
    ]

    /// η/η_water of a sucrose solution with mass fraction `w` at `celsius`, or nil
    /// outside 0–60 % or 0–40 °C.
    ///
    /// From 20 % up: Table 132, interpolated linearly in ln η between 1 % rows and
    /// 5 °C columns, divided by water's viscosity at the same temperature. Below
    /// 20 %: Table 131's excess viscosity at 20 °C, (η/η_w − 1), scaled by how the
    /// 20 % solution's excess changes with temperature. The tables give no data below
    /// 20 % away from 20 °C, so that scaling is this model's assumption.
    static func relativeViscosity(massFraction w: Double, celsius: Double) -> Double? {
        guard massFractions.contains(w), viscosityCelsius.contains(celsius),
              let water = WaterProperties.viscosityMillipascalSeconds(celsius: celsius) else { return nil }
        // Guards against rounding just past the last row.
        let percent = min(w * 100, 60)
        if percent >= 20 {
            guard let eta = tableViscosity(percent: percent, celsius: celsius) else { return nil }
            return eta / water
        }
        guard let eta20 = tableViscosity(percent: 20, celsius: celsius) else { return nil }
        let scale = (eta20 / water - 1) / (relativeViscosity20[20] - 1)
        let excess20 = interpolate(relativeViscosity20, at: percent) - 1
        return 1 + excess20 * scale
    }

    /// Table 132 at `percent` (20–60) and `celsius` (0–40), interpolated in ln η.
    static func tableViscosity(percent: Double, celsius: Double) -> Double? {
        guard (20...60).contains(percent), viscosityCelsius.contains(celsius) else { return nil }
        let row = percent - 20
        let lower = min(Int(row.rounded(.down)), viscosityTable.count - 2)
        let rowFraction = row - Double(lower)
        let column = celsius / 5
        let left = min(Int(column.rounded(.down)), tableCelsius.count - 2)
        let columnFraction = column - Double(left)
        func lnEta(_ r: Int) -> Double {
            let a = log(viscosityTable[r][left])
            let b = log(viscosityTable[r][left + 1])
            return a + columnFraction * (b - a)
        }
        let low = lnEta(lower)
        let high = lnEta(lower + 1)
        return exp(low + rowFraction * (high - low))
    }

    /// Linear interpolation in a 1 %-step table starting at 0 %.
    private static func interpolate(_ table: [Double], at percent: Double) -> Double {
        let lower = min(Int(percent.rounded(.down)), table.count - 2)
        let fraction = percent - Double(lower)
        return table[lower] + fraction * (table[lower + 1] - table[lower])
    }

    // MARK: Density and refractive index

    /// Apparent specific volume of sucrose in water, cm³/g, as a function of its mass
    /// fraction. A least-squares line through the values implied by the ICUMSA
    /// specific-gravity polynomial (20/20 °C, 5–40 % sucrose) and water's density;
    /// it reproduces the ICUMSA densities to 0.0001 g/cm³ over 5–40 % and is
    /// 0.15 % high at 60 %. Taken as independent of temperature.
    static func apparentSpecificVolume(massFraction w: Double) -> Double {
        0.61425 + 0.01914 * w
    }

    /// Apparent specific refraction (n² − 1)/((n² + 2)ρ) of sucrose in water, cm³/g, at
    /// 589 nm: a line fitted to the ICUMSA refractive index table (20 °C, 5–40 %)
    /// with the densities above. With them the Lorentz–Lorenz sum reproduces the
    /// ICUMSA index to 0.0001 at 5–40 % and to 0.0008 at 60 %.
    static func specificRefraction(massFraction w: Double) -> Double {
        0.20690 - 0.00253 * w
    }

    // MARK: Dielectric constant

    /// How far sucrose lowers water's static dielectric constant, at `percent` by
    /// weight (0–60) and `celsius`. Malmberg and Maryott (1950), J. Res. NBS 45,
    /// 299–303: ε = ε_w − 0.226C − [6.75×10⁻⁴ − 1.5×10⁻⁵(t − 25)]C²
    /// − [1.09×10⁻⁵ + 4×10⁻⁸(t − 25)]C³, measured at 20, 25 and 30 °C and fitted to
    /// within 0.03.
    static func dielectricDecrement(percent c: Double, celsius t: Double) -> Double {
        0.226 * c + (6.75e-4 - 1.5e-5 * (t - 25)) * c * c + (1.09e-5 + 4e-8 * (t - 25)) * c * c * c
    }
}
