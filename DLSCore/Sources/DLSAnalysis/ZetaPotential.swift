import Foundation

public enum ZetaPotentialError: Error, Sendable, Equatable {
    case invalidTemperature
    case invalidViscosity
    case invalidRelativePermittivity
    case invalidIonConcentration(index: Int)
    case invalidIonicStrength
    case invalidDebyeLength
    case invalidParticleRadius
    case missingParticleRadius
    case missingDebyeLength
    case invalidKappaA
    case nonFiniteMobility
    case nonFiniteZetaPotential
    case invalidConductivity
    case distributionLengthMismatch
    case invalidDistributionWeight(index: Int)
    case henryIntegralDidNotConverge
    case unrepresentableResult
}

/// Properties at the experiment temperature. No automatic temperature correction
/// of viscosity or dielectric constant is applied.
public struct ZetaDispersant: Sendable, Equatable {
    public var temperatureCelsius: Double
    /// cP = mPa·s. One cP is 0.001 Pa·s.
    public var viscosityCentipoise: Double
    /// εᵣ, the dimensionless relative dielectric permittivity.
    public var relativePermittivity: Double

    public init(
        temperatureCelsius: Double = 25,
        viscosityCentipoise: Double = 0.8872,
        relativePermittivity: Double = 78.5
    ) {
        self.temperatureCelsius = temperatureCelsius
        self.viscosityCentipoise = viscosityCentipoise
        self.relativePermittivity = relativePermittivity
    }

    public static let waterAt25Celsius = ZetaDispersant()
    public var viscosityPascalSeconds: Double { viscosityCentipoise * 1e-3 }

    func validate() throws {
        try ElectrokineticConstants.validateTemperature(temperatureCelsius)
        try ElectrokineticConstants.validatePermittivity(relativePermittivity)
        guard viscosityCentipoise.isFinite, viscosityCentipoise > 0 else {
            throw ZetaPotentialError.invalidViscosity
        }
    }
}

/// Malvern's Henry-factor normalization: Hückel = 1 and Smoluchowski = 1.5.
/// All Henry options are the rigid, nonconducting-sphere, low-potential theory;
/// numerical integration does not add O'Brien–White relaxation corrections.
public enum ZetaPotentialModel: String, Sendable, Hashable, Codable, CaseIterable {
    case smoluchowski
    case huckel
    case henryOhshima
    case henryNumerical

    public var displayName: String {
        switch self {
        case .smoluchowski: "Smoluchowski"
        case .huckel: "Hückel"
        case .henryOhshima: "Henry (Ohshima)"
        case .henryNumerical: "Henry (exact)"
        }
    }

    /// Henry models need a particle radius and a Debye length; the two limits do not.
    public var needsKappaA: Bool {
        switch self {
        case .smoluchowski, .huckel: false
        case .henryOhshima, .henryNumerical: true
        }
    }
}

public enum ZetaDistributionWeightKind: String, Sendable, Equatable {
    /// Integrated counts, fractions, or percentages per bin; preserve each value.
    case binMass
    /// Density per mobility unit; divide by dζ/dμ to obtain density per mV.
    case probabilityDensity
}

public struct ZetaDistribution: Sendable, Equatable {
    public let zetaMillivolts: [Double]
    public let weights: [Double]
    public let weightKind: ZetaDistributionWeightKind
}

/// Reusable signed mobility ↔ zeta conversion under fixed experimental conditions.
///
/// Henry's equation is `μ = 2 ε₀ εᵣ ζ f(κa) / (3 η)` in SI units.
/// Public mobility values use Malvern's µm·cm/(V·s), where one unit is
/// 10⁻⁸ m²/(V·s); zeta values use mV. The conversion preserves sign.
/// See docs/zeta-potential.md for assumptions and cited equations.
public struct ZetaPotential: Sendable, Equatable {
    public let dispersant: ZetaDispersant
    public let model: ZetaPotentialModel
    public let kappaA: Double?
    public let henryFactor: Double
    /// Positive dζ[mV]/dμ[µm·cm/(V·s)], also the distribution-axis Jacobian.
    public let millivoltsPerMobilityUnit: Double

    public init(
        dispersant: ZetaDispersant = .waterAt25Celsius,
        model: ZetaPotentialModel = .smoluchowski,
        particleRadiusNanometers: Double? = nil,
        debyeLength: DebyeLength? = nil
    ) throws {
        try dispersant.validate()
        if let radius = particleRadiusNanometers, !radius.isFinite || radius <= 0 {
            throw ZetaPotentialError.invalidParticleRadius
        }
        let x: Double?
        if let radius = particleRadiusNanometers, let length = debyeLength {
            x = try length.kappaA(particleRadiusNanometers: radius)
        } else {
            x = nil
        }
        switch model {
        case .henryOhshima, .henryNumerical:
            guard particleRadiusNanometers != nil else { throw ZetaPotentialError.missingParticleRadius }
            guard debyeLength != nil else { throw ZetaPotentialError.missingDebyeLength }
        case .smoluchowski, .huckel:
            break
        }
        let factor = try Self.henryFunction(kappaA: x ?? 0, model: model)
        // Includes 10⁻⁸ (mobility), 10³ (mV/V), and 10⁻³ (Pa·s/cP).
        let scale = (1.5e-8 / ElectrokineticConstants.vacuumPermittivity)
            * (dispersant.viscosityCentipoise / dispersant.relativePermittivity) / factor
        guard scale.isFinite, scale > 0 else { throw ZetaPotentialError.unrepresentableResult }
        self.dispersant = dispersant
        self.model = model
        kappaA = x
        henryFactor = factor
        millivoltsPerMobilityUnit = scale
    }

    public func zetaMillivolts(fromMobility mobility: Double) throws -> Double {
        guard mobility.isFinite else { throw ZetaPotentialError.nonFiniteMobility }
        let result = mobility * millivoltsPerMobilityUnit
        guard result.isFinite, mobility == 0 || result != 0 else {
            throw ZetaPotentialError.unrepresentableResult
        }
        return result
    }

    public func mobility(fromZetaMillivolts zeta: Double) throws -> Double {
        guard zeta.isFinite else { throw ZetaPotentialError.nonFiniteZetaPotential }
        let result = zeta / millivoltsPerMobilityUnit
        guard result.isFinite, zeta == 0 || result != 0 else {
            throw ZetaPotentialError.unrepresentableResult
        }
        return result
    }

    /// Converts a shared-condition ELS distribution without changing bin order
    /// or normalizing its weights. Apply the same axis scaling to bin edges.
    /// A common radius/screening pair is assumed for every bin in Henry models.
    public func convertDistribution(
        mobility: [Double],
        weights: [Double],
        weightKind: ZetaDistributionWeightKind = .binMass
    ) throws -> ZetaDistribution {
        guard mobility.count == weights.count else { throw ZetaPotentialError.distributionLengthMismatch }
        var outputWeights: [Double] = []
        outputWeights.reserveCapacity(weights.count)
        for (index, weight) in weights.enumerated() {
            guard weight.isFinite, weight >= 0 else {
                throw ZetaPotentialError.invalidDistributionWeight(index: index)
            }
            let converted = weightKind == .binMass ? weight : weight / millivoltsPerMobilityUnit
            guard converted.isFinite, weight == 0 || converted != 0 else {
                throw ZetaPotentialError.unrepresentableResult
            }
            outputWeights.append(converted)
        }
        return ZetaDistribution(
            zetaMillivolts: try mobility.map { try zetaMillivolts(fromMobility: $0) },
            weights: outputWeights,
            weightKind: weightKind
        )
    }

    /// Malvern General Purpose zeta-distribution quality flag. Above 10 mS/cm,
    /// consider Monomodal acquisition (mean only); conversion remains defined.
    /// This is the same strict threshold as QualityFlag.conductivityHighForZeta.
    public static func conductivityIsHigh(milliSiemensPerCentimeter value: Double) throws -> Bool {
        guard value.isFinite, value >= 0 else { throw ZetaPotentialError.invalidConductivity }
        return value > 10
    }

    /// Henry f(κa) in [1, 1.5]. Positive infinity is the thin-layer limit.
    ///
    /// Ohshima (1994), DOI: 10.1006/jcis.1994.1419. The approximation and the
    /// exact exponential-integral form are reproduced by Ohshima (2022),
    /// DOI: 10.3390/molecules27165108, equations (52)–(54).
    public static func henryFunction(
        kappaA x: Double,
        model: ZetaPotentialModel = .henryOhshima
    ) throws -> Double {
        guard !x.isNaN, x >= 0 else { throw ZetaPotentialError.invalidKappaA }
        switch model {
        case .smoluchowski:
            return 1.5
        case .huckel:
            return 1
        case .henryOhshima:
            if x == 0 { return 1 }
            if x == .infinity { return 1.5 }
            // Rearranged to avoid exp(+x), overflow in x*(1+2exp(-x)),
            // and cancellation at either limiting value.
            let fraction = 1 / (1 + (2.5 / x) / (1 + 2 * exp(-x)))
            return 1 + 0.5 * fraction * fraction * fraction
        case .henryNumerical:
            if x == 0 { return 1 }
            if x == .infinity { return 1.5 }
            return try numericalHenry(x)
        }
    }
}

private extension ZetaPotential {
    /// Exact low-potential Henry integral, not a fit to the Ohshima approximation.
    /// f = 3/2 {1 − exp(x)[5 E₇(x) − 2 E₅(x)]},
    /// Eₙ(x) = ∫₁∞ exp(−xt)t⁻ⁿ dt.
    static func numericalHenry(_ x: Double) throws -> Double {
        let integral: Double
        if x <= 1 {
            // y=1/t gives a finite interval and resolves the thick-layer regime.
            integral = try integrateHenry(from: 0, to: 1) { y in
                if y == 0 { return 0 }
                let y2 = y * y
                return exp(-x * ((1 - y) / y)) * y * y2 * (5 * y2 - 2)
            }
        } else {
            // v=x(t−1) prevents a thin, unresolved endpoint layer for large x.
            // |tail beyond 40| ≤ 7 exp(−40)/x < 3e−17 for x > 1.
            integral = try integrateHenry(from: 0, to: 40) { v in
                let r = 1 / (1 + v / x)
                let r2 = r * r
                return exp(-v) * r * r2 * r2 * (5 * r2 - 2) / x
            }
        }
        let factor = 1.5 * (1 - integral)
        guard factor.isFinite, factor >= 1 - 1e-12, factor <= 1.5 + 1e-12 else {
            throw ZetaPotentialError.henryIntegralDidNotConverge
        }
        // Roundoff alone can put the weak-screening result just below one.
        return min(1.5, max(1, factor))
    }

    /// Adaptive Simpson quadrature with a fixed absolute error budget.
    /// Throws on budget/depth exhaustion instead of accepting a coarse result.
    static func integrateHenry(
        from a: Double,
        to b: Double,
        function f: (Double) -> Double
    ) throws -> Double {
        let middle = (a + b) / 2
        let fa = f(a), fm = f(middle), fb = f(b)
        let initial = (b - a) * (fa + 4 * fm + fb) / 6
        var evaluations = 3

        func refine(
            _ left: Double, _ right: Double,
            _ fl: Double, _ fc: Double, _ fr: Double,
            _ estimate: Double, _ tolerance: Double, _ depth: Int
        ) throws -> Double {
            evaluations += 2
            guard evaluations <= 100_000 else { throw ZetaPotentialError.henryIntegralDidNotConverge }
            let center = (left + right) / 2
            let f1 = f((left + center) / 2)
            let f2 = f((center + right) / 2)
            let first = (center - left) * (fl + 4 * f1 + fc) / 6
            let second = (right - center) * (fc + 4 * f2 + fr) / 6
            let difference = first + second - estimate
            if abs(difference) <= 15 * tolerance {
                return first + second + difference / 15
            }
            guard depth > 0 else { throw ZetaPotentialError.henryIntegralDidNotConverge }
            return try refine(left, center, fl, f1, fc, first, tolerance / 2, depth - 1)
                + refine(center, right, fc, f2, fr, second, tolerance / 2, depth - 1)
        }
        return try refine(a, b, fa, fm, fb, initial, 2e-13, 28)
    }
}
