import Foundation

// Static light scattering at one angle: the Rayleigh ratio from count rates against a
// standard, the optical constant K, the Debye plot fit KC/Rθ = 1/(Mw·P(θ)) + 2A2·C,
// the shape factor P(θ), and a size-based mass estimate for folded proteins.
// Method, sources and limits: docs/molecular-weight.md.

/// Avogadro's constant, mol⁻¹ (exact since the 2019 SI).
public let avogadroConstant = 6.022_140_76e23

public enum StaticLightScatteringError: Error, Equatable, Sendable, LocalizedError {
    case invalidInput(String)
    case tooFewConcentrations(Int)

    public var errorDescription: String? {
        switch self {
        case .invalidInput(let message): message
        case .tooFewConcentrations(let count):
            "A Debye plot needs at least two different concentrations; there \(count == 1 ? "is 1" : "are \(count)")."
        }
    }
}

/// A liquid scattering standard with a known Rayleigh ratio.
public struct ScatteringStandard: Sendable, Hashable, Codable {
    public var name: String
    /// Rθ of the standard in cm⁻¹ at `wavelengthNanometers`.
    public var rayleighRatioPerCentimeter: Double
    public var refractiveIndex: Double
    /// The wavelength the Rayleigh ratio belongs to.
    public var wavelengthNanometers: Double
    /// Where the value comes from, shown next to it.
    public var source: String

    public init(name: String, rayleighRatioPerCentimeter: Double, refractiveIndex: Double, wavelengthNanometers: Double, source: String) {
        self.name = name
        self.rayleighRatioPerCentimeter = rayleighRatioPerCentimeter
        self.refractiveIndex = refractiveIndex
        self.wavelengthNanometers = wavelengthNanometers
        self.source = source
    }

    /// Toluene at 633 nm: Rθ = 1.3522 × 10⁻⁵ cm⁻¹ (Malvern application note AN060922,
    /// "Molecular weight determination of polymers and polysaccharides using the
    /// Zetasizer Nano"). n = 1.496 is toluene's index near 633 nm (1.4961 at 589 nm,
    /// 20 °C; the dispersion to 633 nm is about −0.002).
    public static let toluene633 = ScatteringStandard(
        name: "Toluene",
        rayleighRatioPerCentimeter: 1.3522e-5,
        refractiveIndex: 1.496,
        wavelengthNanometers: 633,
        source: "Malvern AN060922, 633 nm"
    )
}

/// How P(θ), the particle's form factor at the detector angle, is estimated from
/// the DLS hydrodynamic radius. P(θ) = 1 is the small-particle limit.
public enum ParticleShapeModel: String, Sendable, Hashable, Codable, CaseIterable, Identifiable {
    /// P(θ) = 1. Malvern's default, for radii under about 15 nm.
    case none
    /// A homogeneous sphere whose radius is the hydrodynamic radius.
    case sphere
    /// A Gaussian (random) coil with Rg = 1.5 Rh.
    case randomCoil

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "None (P = 1)"
        case .sphere: "Sphere"
        case .randomCoil: "Random coil"
        }
    }

    /// Rg / Rh for a flexible linear coil. 1.5 is a typical measured value for
    /// flexible chains in theta and good solvents (Burchard, Adv. Polym. Sci. 48,
    /// 1983); real chains span roughly 1.3 to 1.8, so treat the coil correction as
    /// an estimate.
    public static let coilRadiusRatio = 1.5

    /// The radius of gyration this model assigns to a hydrodynamic radius. A
    /// homogeneous sphere has Rg = √(3/5) R.
    public func radiusOfGyration(hydrodynamicRadius rh: Double) -> Double? {
        switch self {
        case .none: nil
        case .sphere: (3.0 / 5.0).squareRoot() * rh
        case .randomCoil: Self.coilRadiusRatio * rh
        }
    }

    /// P(θ) for a hydrodynamic radius `rh` and scattering vector `q`, in reciprocal
    /// units of each other (nm and nm⁻¹).
    ///
    /// - Sphere: P = [3(sin u − u cos u)/u³]², u = qR (Rayleigh 1914; Guinier & Fournet).
    /// - Coil: Debye function P = 2(e⁻ˣ − 1 + x)/x², x = q²Rg² (Debye 1947).
    public func formFactor(hydrodynamicRadius rh: Double, scatteringVector q: Double) -> Double {
        switch self {
        case .none:
            return 1
        case .sphere:
            let u = q * rh
            // Series near zero, where the closed form loses digits: 1 − u²/5 + 3u⁴/175.
            if u < 1e-3 { return 1 - u * u / 5 + 3 * pow(u, 4) / 175 }
            let amplitude = 3 * (sin(u) - u * cos(u)) / (u * u * u)
            return amplitude * amplitude
        case .randomCoil:
            let rg = Self.coilRadiusRatio * rh
            let x = q * q * rg * rg
            if x < 1e-4 { return 1 - x / 3 + x * x / 12 }
            return 2 * (exp(-x) - 1 + x) / (x * x)
        }
    }
}

/// Static light scattering at a single detector angle.
public enum StaticLightScattering {
    /// K = 4π² n0² (dn/dc)² / (N_A λ⁴), in mol·cm²/g² with dn/dc in mL/g (= cm³/g)
    /// and λ, the vacuum wavelength, in cm. With C in g/mL and Rθ in cm⁻¹,
    /// K·C/Rθ is in mol/g.
    public static func opticalConstant(solventRefractiveIndex n0: Double, refractiveIndexIncrement dndc: Double,
                                       wavelengthNanometers: Double) -> Double {
        let lambda = wavelengthNanometers * 1e-7
        return 4 * Double.pi * Double.pi * n0 * n0 * dndc * dndc / (avogadroConstant * pow(lambda, 4))
    }

    /// The sample's excess Rayleigh ratio from count rates measured with the same
    /// optics: Rθ = (I_sample − I_solvent) / I_standard · (n0 / n_standard)² · R_standard.
    /// The (n0/n_std)² term corrects for the different scattering volume and solid
    /// angle the detector sees through liquids of different index. Count rates must be
    /// comparable (the derived, attenuation-corrected rate).
    public static func rayleighRatio(sampleCountRate: Double, solventCountRate: Double, standardCountRate: Double,
                                     standard: ScatteringStandard, solventRefractiveIndex n0: Double) -> Double {
        let ratio = n0 / standard.refractiveIndex
        return (sampleCountRate - solventCountRate) / standardCountRate * ratio * ratio * standard.rayleighRatioPerCentimeter
    }

    /// q = 4πn sin(θ/2) / λ, in nm⁻¹.
    public static func scatteringVector(refractiveIndex n: Double, wavelengthNanometers: Double, angleDegrees: Double) -> Double {
        4 * Double.pi * n * sin(angleDegrees * Double.pi / 360) / wavelengthNanometers
    }
}

// MARK: Debye plot

/// One point of a Debye plot.
public struct DebyePoint: Sendable, Hashable, Codable {
    /// Mass concentration in g/mL (1 mg/mL = 0.001 g/mL).
    public var concentrationGramsPerMilliliter: Double
    /// K·C/Rθ in mol/g.
    public var kcOverR: Double

    public init(concentrationGramsPerMilliliter: Double, kcOverR: Double) {
        self.concentrationGramsPerMilliliter = concentrationGramsPerMilliliter
        self.kcOverR = kcOverR
    }
}

/// The straight-line fit of a Debye plot and what it gives.
public struct DebyeFit: Sendable, Hashable, Codable {
    public enum Warning: Sendable, Hashable, Codable {
        /// Fewer than three different concentrations: the line has no residual
        /// degrees of freedom to show it is straight (two) or an error estimate.
        case fewConcentrations(Int)
        /// The intercept is zero or negative, so 1/intercept is not a molecular weight.
        case nonPositiveIntercept

        public var message: String {
            switch self {
            case .fewConcentrations(let count):
                "Only \(count) concentrations. Measure at least three so the fit can show the line is straight and give an error."
            case .nonPositiveIntercept:
                "The intercept is zero or negative, so no molecular weight is reported. Check the solvent and standard count rates, dn/dc, and the lowest concentrations."
            }
        }
    }

    /// 1/(Mw·P) in mol/g.
    public var intercept: Double
    /// 2A2 in mol·mL/g².
    public var slope: Double
    public var interceptStandardError: Double?
    public var slopeStandardError: Double?
    /// 1 − SS_res/SS_tot; nil with two points (always 1) or no spread in y.
    public var rSquared: Double?
    public var pointCount: Int
    public var concentrationCount: Int
    /// The P(θ) the intercept was corrected with.
    public var formFactor: Double
    /// The two-sided level of `molecularWeightInterval`.
    public var confidenceLevel: Double
    public var warnings: [Warning]

    /// Mw = 1 / (intercept · P), g/mol; nil when the intercept is not positive.
    public var molecularWeight: Double? {
        guard intercept > 0, formFactor > 0 else { return nil }
        return 1 / (intercept * formFactor)
    }

    /// The standard error of Mw by the delta method: SE(a) / (a² P).
    public var molecularWeightStandardError: Double? {
        guard let se = interceptStandardError, intercept > 0, formFactor > 0 else { return nil }
        return se / (intercept * intercept * formFactor)
    }

    /// The Mw interval from the intercept's t interval, inverted (so it is not
    /// symmetric). The upper end is nil (unbounded) when the interval reaches zero.
    public var molecularWeightInterval: (lower: Double, upper: Double?)? {
        guard let se = interceptStandardError, intercept > 0, formFactor > 0, pointCount > 2 else { return nil }
        let t = FitStatistics.fQuantileOneNumerator(confidenceLevel, denominatorDegrees: Double(pointCount - 2)).squareRoot()
        let high = intercept + t * se
        let low = intercept - t * se
        return (1 / (high * formFactor), low > 0 ? 1 / (low * formFactor) : nil)
    }

    /// A2 = slope / 2, mol·mL/g².
    public var secondVirialCoefficient: Double { slope / 2 }
    public var secondVirialCoefficientStandardError: Double? { slopeStandardError.map { $0 / 2 } }

    public func predicted(atConcentration c: Double) -> Double { intercept + slope * c }
}

public enum DebyeAnalysis {
    /// Fits KC/Rθ = a + b·C by ordinary least squares, every point weighted the
    /// same. a = 1/(Mw·P(θ)) and b = 2A2 (Zimm's single-angle form, with P(θ) on the
    /// molecular-weight term only). Standard errors use the residual variance with
    /// n − 2 degrees of freedom, so they need three points or more.
    public static func fit(_ points: [DebyePoint], formFactor: Double = 1, confidenceLevel: Double = 0.95) throws -> DebyeFit {
        guard formFactor > 0, formFactor <= 1, formFactor.isFinite else {
            throw StaticLightScatteringError.invalidInput("The shape factor P(θ) must be between 0 and 1.")
        }
        guard points.allSatisfy({ $0.concentrationGramsPerMilliliter.isFinite && $0.kcOverR.isFinite }) else {
            throw StaticLightScatteringError.invalidInput("Every point needs a finite concentration and KC/Rθ.")
        }
        let concentrations = Set(points.map(\.concentrationGramsPerMilliliter))
        guard concentrations.count >= 2 else {
            throw StaticLightScatteringError.tooFewConcentrations(concentrations.count)
        }
        let x = points.map(\.concentrationGramsPerMilliliter)
        let y = points.map(\.kcOverR)
        guard let line = ConcentrationAnalysis.weightedLine(x: x, y: y, weights: Array(repeating: 1, count: x.count)) else {
            throw StaticLightScatteringError.invalidInput("The concentrations don't spread enough to fit a line.")
        }
        let n = points.count
        let residuals = zip(x, y).map { $1 - (line.intercept + line.slope * $0) }
        let ssRes = residuals.reduce(0) { $0 + $1 * $1 }
        let mean = y.reduce(0, +) / Double(n)
        let ssTot = y.reduce(0) { $0 + ($1 - mean) * ($1 - mean) }

        var interceptSE: Double?
        var slopeSE: Double?
        if n > 2 {
            let variance = ssRes / Double(n - 2)
            interceptSE = (variance * line.covariance.aa).squareRoot()
            slopeSE = (variance * line.covariance.bb).squareRoot()
        }
        var warnings: [DebyeFit.Warning] = []
        if concentrations.count < 3 { warnings.append(.fewConcentrations(concentrations.count)) }
        if line.intercept <= 0 { warnings.append(.nonPositiveIntercept) }
        return DebyeFit(
            intercept: line.intercept,
            slope: line.slope,
            interceptStandardError: interceptSE,
            slopeStandardError: slopeSE,
            rSquared: n > 2 && ssTot > 0 ? 1 - ssRes / ssTot : nil,
            pointCount: n,
            concentrationCount: concentrations.count,
            formFactor: formFactor,
            confidenceLevel: confidenceLevel,
            warnings: warnings
        )
    }
}

// MARK: Mass from size

/// A molar mass estimated from the hydrodynamic radius alone, for folded globular
/// proteins: Rh = 4.75 N^0.29 Å with N residues (Wilkins et al., Biochemistry 38,
/// 16424, 1999, fitted to native proteins of 58 to 760 residues), and N = M / 110 Da,
/// a typical mean residue mass. It is an empirical correlation, not a measurement: an
/// unfolded protein, a glycoprotein, an elongated one or any other material breaks it.
public enum ProteinMassFromSize {
    public static let prefactorAngstrom = 4.75
    public static let exponent = 0.29
    public static let meanResidueMass = 110.0

    /// g/mol for a hydrodynamic radius in nm.
    public static func molarMass(hydrodynamicRadiusNanometers rh: Double) -> Double? {
        guard rh > 0, rh.isFinite else { return nil }
        let residues = pow(rh * 10 / prefactorAngstrom, 1 / exponent)
        return residues * meanResidueMass
    }

    /// nm for a molar mass in g/mol; the inverse of `molarMass`.
    public static func hydrodynamicRadius(molarMass: Double) -> Double? {
        guard molarMass > 0, molarMass.isFinite else { return nil }
        return prefactorAngstrom * pow(molarMass / meanResidueMass, exponent) / 10
    }
}
