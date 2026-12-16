import Foundation

/// The quantity represented by the integrated weight of each diameter bin.
///
/// Values passed to `DistributionConverter` may be counts, fractions, percentages,
/// or any common positive multiple of the bin weights. They are not densities
/// per nanometer or per unit log diameter: multiply a density by its bin width
/// before converting. All diameters describe homogeneous spheres of one material.
public enum DistributionBasis: String, CaseIterable, Sendable {
    case intensity
    case volume
    case number
}

/// How an intensity inversion handles bins with insufficient detector response.
public enum DistributionUnobservableBinPolicy: Sendable, Equatable {
    /// An unobservable bin makes its particle population unidentifiable.
    case reject

    /// Remove the affected bins, report their indices and input mass, and
    /// normalize the remaining bins. This is an explicitly truncated estimate.
    case omit
}

public struct DistributionConversionOptions: Sendable, Equatable {
    /// Minimum acceptable differential scattering cross-section divided by the
    /// geometric particle area `pi * d^2 / 4`, in inverse steradians.
    ///
    /// Applied only when converting intensity to number or volume. Responses
    /// less than or equal to this threshold are unobservable. The default, zero,
    /// rejects exact zeros without rejecting weak but valid Rayleigh scattering.
    /// A positive threshold is an application-specific conditioning choice; it
    /// cannot be inferred from the largest response elsewhere on the size grid.
    public var minimumDetectorEfficiency: Double
    public var unobservableBinPolicy: DistributionUnobservableBinPolicy

    public init(
        minimumDetectorEfficiency: Double = 0,
        unobservableBinPolicy: DistributionUnobservableBinPolicy = .reject
    ) {
        self.minimumDetectorEfficiency = minimumDetectorEfficiency
        self.unobservableBinPolicy = unobservableBinPolicy
    }
}

public enum DistributionConversionError: Error, Equatable, Sendable {
    case emptyDistribution
    case lengthMismatch(diameters: Int, weights: Int)
    case invalidDiameter(index: Int)
    case invalidWeight(index: Int)
    case zeroTotalWeight
    case opticsRequired
    case detectorWeightCountMismatch(expected: Int, actual: Int)
    case invalidDetectorWeight(index: Int)
    case invalidMinimumDetectorEfficiency
    case unobservableBins(indices: [Int])
    case noObservableWeight
}

extension DistributionConversionError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .emptyDistribution:
            return "A distribution must contain at least one diameter bin."
        case let .lengthMismatch(diameters, weights):
            return "The distribution has \(diameters) diameters but \(weights) weights."
        case let .invalidDiameter(index):
            return "Diameter \(index) must be finite and strictly positive."
        case let .invalidWeight(index):
            return "Distribution weight \(index) must be finite and nonnegative."
        case .zeroTotalWeight:
            return "An all-zero distribution cannot be normalized."
        case .opticsRequired:
            return "An intensity conversion requires Mie optics or detector weights."
        case let .detectorWeightCountMismatch(expected, actual):
            return "Expected \(expected) detector weights, received \(actual)."
        case let .invalidDetectorWeight(index):
            return "Detector weight \(index) must be finite and nonnegative."
        case .invalidMinimumDetectorEfficiency:
            return "The minimum detector efficiency must be finite and nonnegative."
        case let .unobservableBins(indices):
            return "Particle populations are not identifiable in detector bins \(indices)."
        case .noObservableWeight:
            return "No positive distribution weight remains observable at the detector."
        }
    }
}

public struct DistributionConversionResult: Sendable, Equatable {
    /// Integrated bin fractions in the requested basis, normalized to sum to one
    /// to floating-point precision. Omitted bins retain their positions as zeros.
    public let fractions: [Double]

    /// Bins explicitly removed by `.omit` while inverting an intensity
    /// distribution. This includes unobservable bins whose input intensity was
    /// zero: zero scattering does not establish a zero particle population.
    public let suppressedIndices: [Int]

    /// Fraction of the original input intensity removed by `.omit`, before
    /// renormalization. This does not estimate the missing volume or number.
    public let discardedInputFraction: Double

    /// Positive output weights whose normalized fractions were too small to
    /// represent as `Double` and rounded to zero. Such bins cannot round-trip.
    /// These indices are distinct from bins deliberately removed by `.omit`.
    public let underflowedIndices: [Int]

    public var percents: [Double] {
        fractions.map { $0 * 100 }
    }
}

/// Converts integrated size-distribution bins using single-particle detector
/// scattering, rather than total scattering efficiency.
///
/// For each bin, number is proportional to intensity / detectorWeight, and
/// volume is proportional to number * diameter^3. The common sphere factor
/// pi/6 cancels on normalization. The logarithmic implementation avoids forming
/// d^3 or dividing by very small detector weights directly.
///
/// These estimates assume homogeneous spheres with common optical properties
/// and the same optical and hydrodynamic diameters. They do not add information
/// to the original DLS inversion, nor resolve particles invisible at the chosen
/// angle. No small-intensity floor or smoothing is silently applied.
public enum DistributionConverter {
    /// Convert number to volume, volume to number, or normalize any basis to
    /// itself. A change involving intensity requires one of the other overloads.
    public static func convert(
        diametersNanometers: [Double],
        weights: [Double],
        from source: DistributionBasis,
        to destination: DistributionBasis,
        options: DistributionConversionOptions = .init()
    ) throws -> DistributionConversionResult {
        let inputLogs = try validatedInputLogs(
            diameters: diametersNanometers, weights: weights, options: options
        )
        guard source == destination || (source != .intensity && destination != .intensity) else {
            throw DistributionConversionError.opticsRequired
        }
        return try reweight(
            diameters: diametersNanometers, inputLogs: inputLogs,
            from: source, to: destination, detectorWeights: nil, options: options
        )
    }

    /// Compute detector weights with `Mie.scatteredIntensity` and convert bins.
    /// The wavelength, angle, polarization and refractive indices must describe
    /// the measurement. Optics are unused for number/volume-only or identity
    /// conversions. Mie errors propagate to the caller without substitution.
    public static func convert(
        diametersNanometers: [Double],
        weights: [Double],
        from source: DistributionBasis,
        to destination: DistributionBasis,
        optics: MieOptics,
        options: DistributionConversionOptions = .init()
    ) throws -> DistributionConversionResult {
        let inputLogs = try validatedInputLogs(
            diameters: diametersNanometers, weights: weights, options: options
        )
        var detectorWeights: [Double]?
        if source != destination && (source == .intensity || destination == .intensity) {
            let computedWeights = try diametersNanometers.map {
                try Mie.scatteredIntensity(diameterNanometers: $0, optics: optics)
            }
            try validateDetectorWeights(computedWeights, expectedCount: inputLogs.count)
            detectorWeights = computedWeights
        }
        return try reweight(
            diameters: diametersNanometers, inputLogs: inputLogs,
            from: source, to: destination, detectorWeights: detectorWeights, options: options
        )
    }

    /// Reuse precomputed, nonnegative single-particle differential scattering
    /// cross-sections in nm^2/sr, one per diameter bin. These must incorporate the
    /// same detector angle and polarization as the measured intensity.
    ///
    /// With a zero conditioning threshold, multiplying every detector weight by
    /// the same positive factor leaves normalized fractions unchanged. A positive
    /// threshold requires physical nm^2/sr units because it compares against area.
    public static func convert(
        diametersNanometers: [Double],
        weights: [Double],
        from source: DistributionBasis,
        to destination: DistributionBasis,
        detectorWeights: [Double],
        options: DistributionConversionOptions = .init()
    ) throws -> DistributionConversionResult {
        let inputLogs = try validatedInputLogs(
            diameters: diametersNanometers, weights: weights, options: options
        )
        try validateDetectorWeights(detectorWeights, expectedCount: inputLogs.count)
        return try reweight(
            diameters: diametersNanometers, inputLogs: inputLogs,
            from: source, to: destination, detectorWeights: detectorWeights, options: options
        )
    }

    private static func validatedInputLogs(
        diameters: [Double], weights: [Double], options: DistributionConversionOptions
    ) throws -> [Double] {
        guard diameters.count == weights.count else {
            throw DistributionConversionError.lengthMismatch(
                diameters: diameters.count, weights: weights.count
            )
        }
        guard !diameters.isEmpty else { throw DistributionConversionError.emptyDistribution }
        guard options.minimumDetectorEfficiency.isFinite && options.minimumDetectorEfficiency >= 0 else {
            throw DistributionConversionError.invalidMinimumDetectorEfficiency
        }
        var inputLogs: [Double] = []
        inputLogs.reserveCapacity(weights.count)
        var hasPositiveWeight = false
        for index in weights.indices {
            guard diameters[index].isFinite && diameters[index] > 0 else {
                throw DistributionConversionError.invalidDiameter(index: index)
            }
            guard weights[index].isFinite && weights[index] >= 0 else {
                throw DistributionConversionError.invalidWeight(index: index)
            }
            if weights[index] > 0 {
                hasPositiveWeight = true
                inputLogs.append(log(weights[index]))
            } else {
                inputLogs.append(-Double.infinity)
            }
        }
        guard hasPositiveWeight else { throw DistributionConversionError.zeroTotalWeight }
        return inputLogs
    }

    private static func validateDetectorWeights(_ weights: [Double], expectedCount: Int) throws {
        guard weights.count == expectedCount else {
            throw DistributionConversionError.detectorWeightCountMismatch(
                expected: expectedCount, actual: weights.count
            )
        }
        for index in weights.indices {
            guard weights[index].isFinite && weights[index] >= 0 else {
                throw DistributionConversionError.invalidDetectorWeight(index: index)
            }
        }
    }

    private static func reweight(
        diameters: [Double], inputLogs: [Double],
        from source: DistributionBasis, to destination: DistributionBasis,
        detectorWeights: [Double]?, options: DistributionConversionOptions
    ) throws -> DistributionConversionResult {
        if source == destination {
            let output = try normalize(logWeights: inputLogs)
            return DistributionConversionResult(
                fractions: output.fractions, suppressedIndices: [], discardedInputFraction: 0,
                underflowedIndices: output.underflowedIndices
            )
        }

        // Comparisons stay logarithmic so very large or small diameters do not
        // overflow/underflow while computing the geometric cross-sectional area.
        let logAreaConstant = log(Double.pi / 4)
        let logThreshold = options.minimumDetectorEfficiency > 0
            ? log(options.minimumDetectorEfficiency) : -Double.infinity
        var suppressedIndices: [Int] = []
        var outputLogs = [Double](repeating: -Double.infinity, count: inputLogs.count)

        for index in inputLogs.indices {
            let logDiameter = log(diameters[index])
            let detectorWeight = detectorWeights?[index]
            let logDetectorWeight = detectorWeight.map { $0 > 0 ? log($0) : -Double.infinity }

            if source == .intensity {
                guard let logDetectorWeight else { throw DistributionConversionError.opticsRequired }
                let logEfficiency = logDetectorWeight - logAreaConstant - 2 * logDiameter
                if logEfficiency <= logThreshold {
                    suppressedIndices.append(index)
                    continue
                }
            }

            // Known zero bin weights remain zero; avoid undefined 0 / 0 or
            // (-infinity) - (-infinity) arithmetic in unobservable forward bins.
            guard inputLogs[index].isFinite else { continue }
            if destination == .intensity && logDetectorWeight == -Double.infinity {
                continue
            }

            func logPerParticleWeight(_ basis: DistributionBasis) throws -> Double {
                switch basis {
                case .number: return 0
                case .volume: return 3 * logDiameter
                case .intensity:
                    guard let logDetectorWeight else { throw DistributionConversionError.opticsRequired }
                    return logDetectorWeight
                }
            }
            outputLogs[index] = try inputLogs[index]
                + logPerParticleWeight(destination) - logPerParticleWeight(source)
        }

        if !suppressedIndices.isEmpty && options.unobservableBinPolicy == .reject {
            throw DistributionConversionError.unobservableBins(indices: suppressedIndices)
        }
        let output = try normalize(logWeights: outputLogs)
        let discardedInputFraction: Double
        if suppressedIndices.isEmpty {
            discardedInputFraction = 0
        } else {
            let normalizedInput = try normalize(logWeights: inputLogs).fractions
            discardedInputFraction = min(1, compensatedSum(suppressedIndices.map { normalizedInput[$0] }))
        }
        return DistributionConversionResult(
            fractions: output.fractions,
            suppressedIndices: suppressedIndices,
            discardedInputFraction: discardedInputFraction,
            underflowedIndices: output.underflowedIndices
        )
    }

    private static func normalize(
        logWeights: [Double]
    ) throws -> (fractions: [Double], underflowedIndices: [Int]) {
        guard let maximum = logWeights.max(), maximum.isFinite else {
            throw DistributionConversionError.noObservableWeight
        }
        let scaled = logWeights.map { $0.isFinite ? exp($0 - maximum) : 0 }
        let total = compensatedSum(scaled)
        let fractions = scaled.map { $0 / total }
        let underflowedIndices = logWeights.indices.filter {
            logWeights[$0].isFinite && fractions[$0] == 0
        }
        return (fractions, underflowedIndices)
    }

    /// Neumaier summation for nonnegative quantities spanning a wide range.
    private static func compensatedSum(_ values: [Double]) -> Double {
        var sum = 0.0
        var correction = 0.0
        for value in values {
            let next = sum + value
            if sum >= value {
                correction += (sum - next) + value
            } else {
                correction += (value - next) + sum
            }
            sum = next
        }
        return sum + correction
    }
}
