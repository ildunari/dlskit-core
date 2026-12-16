import Foundation

/// Physically shaped stand-in data for previews, screenshots and tests, until real
/// records and our own analysis feed the plots. Nothing here is a measurement.
///
/// Correlograms average `exp(−Γτ)` over a log-normal size population (Stokes–Einstein,
/// water at 25 °C, 633 nm, 173° backscatter), so they decay where a real sample of that
/// size would. Distributions are log-normal modes on 70 log-spaced bins from 0.4 nm to
/// 10 µm, the Zetasizer's default display range.
public enum SyntheticDLS {
    public static let boltzmann = 1.380649e-23

    /// The decay rate Γ (1/s) for a diameter in water at 25 °C, 633 nm, 173°.
    public static func decayRate(diameterNanometers d: Double, temperatureKelvin: Double = 298.15, viscosityPascalSeconds: Double = 0.8872e-3) -> Double {
        let n = 1.330, wavelength = 633e-9, angle = 173.0 * Double.pi / 180
        let q = 4 * Double.pi * n / wavelength * sin(angle / 2)
        let diffusion = boltzmann * temperatureKelvin / (3 * Double.pi * viscosityPascalSeconds * d * 1e-9)
        return diffusion * q * q
    }

    /// Log-spaced lag times in microseconds, as a correlator's channels are.
    public static func lagTimes(from first: Double = 0.5, to last: Double = 1e5, count: Int = 180) -> [Double] {
        guard count > 1 else { return [first] }
        let a = log10(first), b = log10(last)
        return (0..<count).map { pow(10, a + (b - a) * Double($0) / Double(count - 1)) }
    }

    /// A correlogram for a log-normal population around `diameterNanometers` whose width
    /// gives roughly the requested polydispersity index, with seeded noise.
    public static func correlogram(
        id: String,
        name: String,
        diameterNanometers: Double,
        polydispersity: Double = 0.1,
        intercept: Double = 0.92,
        noise: Double = 0.002,
        channels: Int = 180,
        seed: UInt64 = 1
    ) -> CorrelogramSeries {
        let lags = lagTimes(count: channels)
        var random = SeededRandom(seed: seed)
        let values = lags.map { lag -> Double in
            let g1 = fieldCorrelation(lagMicroseconds: lag, diameterNanometers: diameterNanometers, polydispersity: polydispersity)
            return intercept * g1 * g1 + noise * random.nextGaussian()
        }
        return CorrelogramSeries(id: id, name: name, lagMicroseconds: lags, g2MinusOne: values)
    }

    /// The noise-free `|g1(τ)|` of the same population.
    public static func fieldCorrelation(lagMicroseconds lag: Double, diameterNanometers: Double, polydispersity: Double) -> Double {
        // PdI ≈ σ²/Γ̄² for a narrow log-normal in Γ: σ_ln = sqrt(ln(1 + PdI)).
        let sigma = sqrt(log(1 + max(polydispersity, 0)))
        let tau = lag * 1e-6
        guard sigma > 1e-6 else { return exp(-decayRate(diameterNanometers: diameterNanometers) * tau) }
        var sum = 0.0, weight = 0.0
        for k in -12...12 {
            let z = Double(k) / 4
            let w = exp(-z * z / 2)
            let d = diameterNanometers * exp(sigma * z)
            sum += w * exp(-decayRate(diameterNanometers: d) * tau)
            weight += w
        }
        return sum / weight
    }

    /// The noise-free `g2 − 1` curve, as a fit back-calculates it.
    public static func fitter(method: String = "Cumulants fit", diameterNanometers: Double, polydispersity: Double = 0.1, intercept: Double = 0.92) -> ClosureCorrelogramFitter {
        ClosureCorrelogramFitter(method: method) { _, lag in
            let g1 = fieldCorrelation(lagMicroseconds: lag, diameterNanometers: diameterNanometers, polydispersity: polydispersity)
            return intercept * g1 * g1
        }
    }

    /// Diameter bins: `count` log-spaced values from 0.4 nm to 10 000 nm.
    public static func diameterBins(count: Int = 70) -> [Double] {
        let a = log10(0.4), b = log10(10_000.0)
        return (0..<count).map { pow(10, a + (b - a) * Double($0) / Double(count - 1)) }
    }

    /// One mode of a distribution: centre diameter, relative width (σ of ln d) and weight.
    public struct Mode: Sendable {
        public var diameterNanometers: Double
        public var width: Double
        public var weight: Double

        public init(diameterNanometers: Double, width: Double = 0.25, weight: Double = 1) {
            self.diameterNanometers = diameterNanometers
            self.width = width
            self.weight = weight
        }
    }

    /// An intensity distribution from log-normal modes, with volume and number from a Mie
    /// conversion for polystyrene latex in water at 633 nm and 173°.
    public static func distribution(id: String, name: String, modes: [Mode], bins: [Double] = diameterBins(), isAverage: Bool = false) -> DistributionSeries {
        let raw = bins.map { d in
            modes.reduce(0.0) { sum, mode in
                let z = (log(d) - log(mode.diameterNanometers)) / mode.width
                return sum + mode.weight * exp(-z * z / 2)
            }
        }
        let total = raw.reduce(0, +)
        let intensity = raw.map { total > 0 ? $0 / total * 100 : 0 }
        var result = DistributionSeries(id: id, name: name, diametersNanometers: bins, intensityPercent: intensity, isAverage: isAverage)
        let converter = MieDistributionConverter.polystyreneInWater
        result.volumePercent = try? converter.convert(result, to: .volume)
        result.numberPercent = try? converter.convert(result, to: .number)
        return result
    }

    /// A long, noisy trace for exercising decimation (count-rate style).
    public static func longTrace(id: String = "trace", count: Int = 100_000, seed: UInt64 = 7) -> PlotSeries {
        var random = SeededRandom(seed: seed)
        var level = 300.0
        let points = (0..<count).map { i -> PlotPoint in
            level += random.nextGaussian() * 0.8 - (level - 300) * 0.01
            let spike = i % 9_973 == 0 ? 120.0 : 0
            return PlotPoint(x: Double(i + 1) * 1e-3, y: level + spike)
        }
        return PlotSeries(id: id, name: "Count rate", points: points)
    }
}

/// SplitMix64 with a Box–Muller normal, so synthetic data is the same on every run and platform.
public struct SeededRandom: Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    public mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Uniform in (0, 1).
    public mutating func nextUniform() -> Double {
        (Double(next() >> 11) + 0.5) / Double(1 << 53)
    }

    public mutating func nextGaussian() -> Double {
        let u = nextUniform(), v = nextUniform()
        return sqrt(-2 * log(u)) * cos(2 * Double.pi * v)
    }
}
