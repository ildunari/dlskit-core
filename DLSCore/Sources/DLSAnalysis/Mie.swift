import Foundation

/// Complex scalar used by the homogeneous, nonmagnetic sphere solution.
/// The optical convention is exp(-i ω t). On the conventional n >= 0 branch,
/// a passive index is n + i κ, κ >= 0. The sphere's permittivity is m².
public struct MieComplex: Equatable, Sendable {
    public var real: Double
    public var imaginary: Double

    public init(real: Double, imaginary: Double = 0) {
        self.real = real
        self.imaginary = imaginary
    }

    public var magnitude: Double { hypot(real, imaginary) }
    public var magnitudeSquared: Double { real * real + imaginary * imaginary }
    public var conjugate: MieComplex { MieComplex(real: real, imaginary: -imaginary) }
    public var isFinite: Bool { real.isFinite && imaginary.isFinite }

    public static prefix func - (z: Self) -> Self {
        Self(real: -z.real, imaginary: -z.imaginary)
    }

    public static func + (a: Self, b: Self) -> Self {
        Self(real: a.real + b.real, imaginary: a.imaginary + b.imaginary)
    }

    public static func - (a: Self, b: Self) -> Self {
        Self(real: a.real - b.real, imaginary: a.imaginary - b.imaginary)
    }

    public static func * (a: Self, b: Self) -> Self {
        Self(real: a.real * b.real - a.imaginary * b.imaginary,
             imaginary: a.real * b.imaginary + a.imaginary * b.real)
    }

    public static func * (a: Self, b: Double) -> Self {
        Self(real: a.real * b, imaginary: a.imaginary * b)
    }

    public static func * (a: Double, b: Self) -> Self { b * a }

    public static func / (a: Self, b: Double) -> Self {
        Self(real: a.real / b, imaginary: a.imaginary / b)
    }

    public static func / (a: Self, b: Self) -> Self {
        // Scale before squaring: |b|^2 can overflow even when a/b is finite.
        let scale = max(abs(b.real), abs(b.imaginary))
        let br = b.real / scale
        let bi = b.imaginary / scale
        let ar = a.real / scale
        let ai = a.imaginary / scale
        let denominator = br * br + bi * bi
        return Self(real: (ar * br + ai * bi) / denominator,
                    imaginary: (ai * br - ar * bi) / denominator)
    }
}

public enum MieError: Error, Equatable, Sendable {
    case invalidSizeParameter
    case invalidRefractiveIndex
    case invalidDiameter
    case invalidWavelength
    case invalidAngle
    case logarithmicDerivativeDidNotConverge
    case numericalFailure
}

/// Polarization relative to the scattering plane, not the laboratory vertical.
public enum MiePolarization: Equatable, Sendable {
    case unpolarized
    case perpendicular
    case parallel
}

/// Vacuum wavelength and diameter use the same unit (nanometers).
/// The surrounding medium must be nonabsorbing and have a positive real index.
public struct MieOptics: Equatable, Sendable {
    public var particleRefractiveIndex: MieComplex
    public var dispersantRefractiveIndex: Double
    public var wavelengthNanometers: Double
    public var scatteringAngleDegrees: Double
    public var polarization: MiePolarization

    public init(
        particleRefractiveIndex: MieComplex,
        dispersantRefractiveIndex: Double = 1.33,
        wavelengthNanometers: Double = 633,
        scatteringAngleDegrees: Double = 173,
        polarization: MiePolarization = .unpolarized
    ) {
        self.particleRefractiveIndex = particleRefractiveIndex
        self.dispersantRefractiveIndex = dispersantRefractiveIndex
        self.wavelengthNanometers = wavelengthNanometers
        self.scatteringAngleDegrees = scatteringAngleDegrees
        self.polarization = polarization
    }
}

/// Raw, dimensionless Bohren-Huffman amplitude sums, with outgoing h_n^(1).
/// S1 and S2 are complex amplitudes; their squared magnitudes are intensities.
/// No unit-integral phase-function normalization is applied.
public struct MieAmplitudes: Equatable, Sendable {
    public let s1: MieComplex
    public let s2: MieComplex

    public var perpendicularIntensity: Double { s1.magnitudeSquared }
    public var parallelIntensity: Double { s2.magnitudeSquared }
    public var unpolarizedIntensity: Double {
        0.5 * perpendicularIntensity + 0.5 * parallelIntensity
    }

    public func intensity(polarization: MiePolarization = .unpolarized) -> Double {
        switch polarization {
        case .unpolarized: return unpolarizedIntensity
        case .perpendicular: return perpendicularIntensity
        case .parallel: return parallelIntensity
        }
    }
}

/// Efficiencies are cross sections divided by πr². `g` is mean cos(scattering angle).
/// Arrays start at order n=1: a[0] is a_1 and b[0] is b_1.
public struct MieSolution: Sendable {
    public let sizeParameter: Double
    public let relativeRefractiveIndex: MieComplex
    public let a: [MieComplex]
    public let b: [MieComplex]
    public let qExt: Double
    public let qSca: Double
    public let qBack: Double
    /// Defined as zero for an exactly non-scattering, index-matched sphere.
    public let g: Double

    public func angularAmplitudes(at angleDegrees: Double) throws -> MieAmplitudes {
        guard angleDegrees.isFinite, (0...180).contains(angleDegrees) else {
            throw MieError.invalidAngle
        }
        let mu = cos(angleDegrees * .pi / 180)
        var piPrevious = 0.0
        var piCurrent = 1.0
        var sum1 = MieComplexSum()
        var sum2 = MieComplexSum()
        for index in a.indices {
            let n = Double(index + 1)
            let piN: Double
            let tauN: Double
            if mu == 1 {
                piN = n * (n + 1) / 2
                tauN = piN
            } else if mu == -1 {
                piN = (index.isMultiple(of: 2) ? 1 : -1) * n * (n + 1) / 2
                tauN = -piN
            } else {
                piN = piCurrent
                tauN = n * mu * piN - (n + 1) * piPrevious
            }
            let factor = (2 * n + 1) / (n * (n + 1))
            sum1.add((a[index] * piN + b[index] * tauN) * factor)
            sum2.add((a[index] * tauN + b[index] * piN) * factor)
            let next = ((2 * n + 1) * mu * piCurrent - (n + 1) * piPrevious) / n
            piPrevious = piCurrent
            piCurrent = next
        }
        guard sum1.value.isFinite, sum2.value.isFinite else { throw MieError.numericalFailure }
        return MieAmplitudes(s1: sum1.value, s2: sum2.value)
    }
}

/// Homogeneous, isotropic, nonmagnetic spheres in a real, nonabsorbing medium.
///
/// Method: B&H (1983), §4.4; Wiscombe (1980), doi:10.1364/AO.19.001505.
/// Log derivatives use Lentz's continued fraction followed by downward recurrence.
/// The validation envelope is 0.001 <= x <= 10,000; finite smaller x are accepted
/// where representable. Complex m is not silently conjugated. On the n >= 0
/// branch, positive imaginary parts describe absorption and negative parts gain.
/// For signed indices the response depends on m². Gain poles can cause failure.
public enum Mie {
    private static let one = MieComplex(real: 1)
    private static let zero = MieComplex(real: 0)

    public static func solve(
        sizeParameter x: Double,
        relativeRefractiveIndex m: MieComplex
    ) throws -> MieSolution {
        guard x.isFinite, x > 0, x <= 10_000 else { throw MieError.invalidSizeParameter }
        guard m.isFinite else { throw MieError.invalidRefractiveIndex }
        let mx = m * x
        let mSquared = m * m
        guard mx.isFinite, mSquared.isFinite else { throw MieError.numericalFailure }
        // Wiscombe's usual truncation, rounded UP, with the +2 safety terms.
        let nMax = max(1, Int(ceil(x + 4.05 * cbrt(x) + 2)))
        if mSquared == one {
            let coefficients = [MieComplex](repeating: zero, count: nMax)
            return MieSolution(sizeParameter: x, relativeRefractiveIndex: m,
                               a: coefficients, b: coefficients,
                               qExt: 0, qSca: 0, qBack: 0, g: 0)
        }

        let psi = try riccatiPsi(x: x, nMax: nMax)
        // F_n = mx D_n(mx). This form also has a finite, exact m=0 limit.
        let smallInternal = mx.magnitude <= 0.1
        let deltaM = smallInternal ? smallLogDerivativeCorrection(zSquared: mx * mx, nMax: nMax) : []
        let derivative = smallInternal ? [] : try downwardLogDerivatives(z: mx, nMax: nMax)
        let useSmallNumerators = x <= 0.1 && smallInternal
        let deltaX = useSmallNumerators
            ? smallLogDerivativeCorrection(zSquared: MieComplex(real: x * x), nMax: nMax) : []

        var a = [MieComplex]()
        var b = [MieComplex]()
        a.reserveCapacity(nMax)
        b.reserveCapacity(nMax)
        var chiPrevious = cos(x)
        var chiCurrent = cos(x) / x + sin(x)
        for order in 1...nMax {
            let n = Double(order)
            let xiPrevious = MieComplex(real: psi[order - 1], imaginary: -chiPrevious)
            let xi = MieComplex(real: psi[order], imaginary: -chiCurrent)
            let f = smallInternal ? MieComplex(real: n + 1) + deltaM[order] : mx * derivative[order]
            let xXiPrime = xiPrevious * x - xi * n
            let denominatorA = f * xi - mSquared * xXiPrime
            let denominatorB = f * xi - xXiPrime
            let numeratorA: MieComplex
            let numeratorB: MieComplex
            if useSmallNumerators {
                // Do not subtract O(x^n) terms to obtain b_n's O(x^(n+2))
                // numerator. δ_n = z D_n - (n+1) is computed without that loss.
                numeratorA = ((one - mSquared) * (n + 1) + deltaM[order]
                              - mSquared * deltaX[order]) * psi[order]
                numeratorB = (deltaM[order] - deltaX[order]) * psi[order]
            } else {
                let xPsiPrime = x * psi[order - 1] - n * psi[order]
                numeratorA = f * psi[order] - mSquared * xPsiPrime
                numeratorB = f * psi[order] - MieComplex(real: xPsiPrime)
            }
            let an = numeratorA / denominatorA
            let bn = numeratorB / denominatorB
            guard an.isFinite, bn.isFinite else { throw MieError.numericalFailure }
            a.append(an)
            b.append(bn)
            let chiNext = (2 * n + 1) / x * chiCurrent - chiPrevious
            chiPrevious = chiCurrent
            chiCurrent = chiNext
        }

        var extinction = MieRealSum()
        var scattering = MieRealSum()
        var backscatter = MieComplexSum()
        var asymmetry = MieRealSum()
        for index in a.indices {
            let n = Double(index + 1)
            let factor = 2 * n + 1
            extinction.add(factor * (a[index].real + b[index].real))
            scattering.add(factor * (a[index].magnitudeSquared + b[index].magnitudeSquared))
            backscatter.add((a[index] - b[index]) * (index.isMultiple(of: 2) ? -factor : factor))
            asymmetry.add(factor / (n * (n + 1)) * realConjugateProduct(a[index], b[index]))
            if index + 1 < a.count {
                asymmetry.add(n * (n + 2) / (n + 1)
                              * (realConjugateProduct(a[index], a[index + 1])
                                 + realConjugateProduct(b[index], b[index + 1])))
            }
        }
        let inverseX2 = 1 / (x * x)
        let qExt = 2 * inverseX2 * extinction.value
        let qSca = 2 * inverseX2 * scattering.value
        let qBack = inverseX2 * backscatter.value.magnitudeSquared
        let g = scattering.value > 0 ? 2 * asymmetry.value / scattering.value : 0
        guard qExt.isFinite, qSca.isFinite, qBack.isFinite, g.isFinite else {
            throw MieError.numericalFailure
        }
        return MieSolution(sizeParameter: x, relativeRefractiveIndex: m, a: a, b: b,
                           qExt: qExt, qSca: qSca, qBack: qBack, g: g)
    }

    /// Detector weighting per particle: dσ/dΩ in nm²/sr, not total Q_sca and
    /// not a phase function normalized separately for each particle size.
    /// Multiply by incident irradiance and collected solid angle for detector power.
    /// For max(x, |m|x) < 0.001 the Rayleigh dipole limit supplies the d^6 law,
    /// except near material resonances or a parallel-polarization dipole null.
    /// This optical wrapper requires a passive particle index with n, κ >= 0;
    /// `solve` also accepts signed indices and gain media.
    public static func scatteredIntensity(
        diameterNanometers diameter: Double,
        optics: MieOptics
    ) throws -> Double {
        guard diameter.isFinite, diameter > 0 else { throw MieError.invalidDiameter }
        guard optics.wavelengthNanometers.isFinite, optics.wavelengthNanometers > 0 else {
            throw MieError.invalidWavelength
        }
        guard optics.dispersantRefractiveIndex.isFinite, optics.dispersantRefractiveIndex > 0,
              optics.particleRefractiveIndex.isFinite,
              optics.particleRefractiveIndex.real >= 0, optics.particleRefractiveIndex.imaginary >= 0 else {
            throw MieError.invalidRefractiveIndex
        }
        guard optics.scatteringAngleDegrees.isFinite, (0...180).contains(optics.scatteringAngleDegrees) else {
            throw MieError.invalidAngle
        }
        let waveNumber = 2 * .pi * optics.dispersantRefractiveIndex / optics.wavelengthNanometers
        let x = waveNumber * (diameter / 2)
        let m = optics.particleRefractiveIndex / optics.dispersantRefractiveIndex
        guard waveNumber.isFinite, waveNumber > 0, x.isFinite, x > 0, x <= 10_000, m.isFinite else {
            throw MieError.invalidSizeParameter
        }
        let mSquared = m * m
        let denominator = mSquared + MieComplex(real: 2)
        let mu = cos(optics.scatteringAngleDegrees * .pi / 180)
        let angularGuard = optics.polarization == .parallel ? abs(mu) : 1
        let rayleighCorrectionBound = x * x * (mSquared.magnitude + 2) / denominator.magnitude
        let intensity: Double
        if max(x, m.magnitude * x) < 0.001, rayleighCorrectionBound < 1e-6 * angularGuard {
            // Size-sensitive guards keep higher multipoles at a dipole zero,
            // and dynamic depolarization near the electrostatic pole ε≈-2.
            let polarizability = (mSquared - one) / denominator
            let dipole = MieComplex(real: 0, imaginary: -1) * polarizability * (x * x * x)
            let amplitudes = MieAmplitudes(s1: dipole, s2: dipole * mu)
            intensity = amplitudes.intensity(polarization: optics.polarization)
        } else {
            let result = try solve(sizeParameter: x, relativeRefractiveIndex: m)
            intensity = try result.angularAmplitudes(at: optics.scatteringAngleDegrees)
                .intensity(polarization: optics.polarization)
        }
        let crossSection = intensity / waveNumber / waveNumber
        guard crossSection.isFinite, crossSection >= 0 else { throw MieError.numericalFailure }
        return crossSection
    }

    private static func realConjugateProduct(_ a: MieComplex, _ b: MieComplex) -> Double {
        a.real * b.real + a.imaginary * b.imaginary
    }

    /// Miller downward recurrence for the regular real Riccati-Bessel function.
    /// Upward ψ recurrence suffers severe cancellation for small x and high n.
    private static func riccatiPsi(x: Double, nMax: Int) throws -> [Double] {
        let top = nMax + max(32, Int(ceil(4 * cbrt(x))))
        var values = [Double](repeating: 0, count: top + 2)
        values[top] = 1
        for n in stride(from: top, through: 1, by: -1) {
            if abs(values[n]) > 1e150 {
                for i in n...(top + 1) { values[i] *= 1e-150 }
            }
            values[n - 1] = Double(2 * n + 1) / x * values[n] - values[n + 1]
            guard values[n - 1].isFinite else { throw MieError.numericalFailure }
        }
        let psi0 = sin(x)
        let psi1 = sin(x) / x - cos(x)
        // A two-choice anchor avoids dividing by sin(x) close to its zeros.
        let scale = abs(psi0) >= abs(psi1) ? psi0 / values[0] : psi1 / values[1]
        guard scale.isFinite else { throw MieError.numericalFailure }
        return values[0...nMax].map { $0 * scale }
    }

    /// δ_n(z)=zD_n(z)-(n+1) = -z²/(2n+3+δ_(n+1)).
    /// At |z|<=0.1, 20 guard orders make the omitted tail negligible in Double.
    private static func smallLogDerivativeCorrection(zSquared: MieComplex, nMax: Int) -> [MieComplex] {
        var delta = zero
        var result = [MieComplex](repeating: zero, count: nMax + 1)
        for n in stride(from: nMax + 20, through: 0, by: -1) {
            delta = -zSquared / (MieComplex(real: Double(2 * n + 3)) + delta)
            if n <= nMax { result[n] = delta }
        }
        return result
    }

    private static func downwardLogDerivatives(z: MieComplex, nMax: Int) throws -> [MieComplex] {
        var result = [MieComplex](repeating: zero, count: nMax + 1)
        result[nMax] = try lentzLogDerivative(z: z, order: nMax)
        for n in stride(from: nMax, through: 1, by: -1) {
            let nOverZ = MieComplex(real: Double(n)) / z
            result[n - 1] = nOverZ - one / (result[n] + nOverZ)
            guard result[n - 1].isFinite else { throw MieError.numericalFailure }
        }
        return result
    }

    /// Modified Lentz evaluation of J_(n-1/2)(z)/J_(n+1/2)(z).
    /// Alternating denominators are (2n+1)/z, -(2n+3)/z, (2n+5)/z, ... .
    private static func lentzLogDerivative(z: MieComplex, order: Int) throws -> MieComplex {
        let tiny = MieComplex(real: 1e-150)
        let inverseZ = one / z
        var fraction = inverseZ * Double(2 * order + 1)
        if fraction.magnitude < 1e-150 { fraction = tiny }
        var c = fraction
        var d = zero
        var stableIterations = 0
        for iteration in 1...1_000_000 {
            let sign = iteration.isMultiple(of: 2) ? 1.0 : -1.0
            let denominator = inverseZ * (sign * Double(2 * order + 2 * iteration + 1))
            d = denominator + d
            if d.magnitude < 1e-150 { d = tiny }
            c = denominator + one / c
            if c.magnitude < 1e-150 { c = tiny }
            d = one / d
            let change = c * d
            fraction = fraction * change
            guard fraction.isFinite, c.isFinite, d.isFinite else { throw MieError.numericalFailure }
            stableIterations = (change - one).magnitude < 8e-15 ? stableIterations + 1 : 0
            if stableIterations >= 3 {
                return fraction - inverseZ * Double(order)
            }
        }
        throw MieError.logarithmicDerivativeDidNotConverge
    }
}

/// Compensated accumulation matters for forward/backward amplitude cancellation.
private struct MieRealSum {
    private(set) var value = 0.0
    private var correction = 0.0

    mutating func add(_ term: Double) {
        let adjusted = term - correction
        let next = value + adjusted
        correction = (next - value) - adjusted
        value = next
    }
}

private struct MieComplexSum {
    private var real = MieRealSum()
    private var imaginary = MieRealSum()
    var value: MieComplex { MieComplex(real: real.value, imaginary: imaginary.value) }

    mutating func add(_ term: MieComplex) {
        real.add(term.real)
        imaginary.add(term.imaginary)
    }
}
