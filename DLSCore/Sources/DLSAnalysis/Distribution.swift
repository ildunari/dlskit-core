import Foundation

public enum DistributionFitError: Error, Equatable, Sendable {
    case shape
    case singular
    case didNotConverge
    case nonPositiveDiameter
    case lengthMismatch
}

/// Lawson–Hanson non-negative least squares: minimize `||Ax − b||` with `x ≥ 0`.
///
/// This is the solver a General Purpose (lightly regularized NNLS) or Multiple
/// Narrow Modes fit will call. The DLS decay kernel and CONTIN-style regularization
/// are not wired up yet. The Malvern manual does not name NNLS or CONTIN; that
/// mapping is an inference, documented in `docs/feature-checklist.md`.
public func nonNegativeLeastSquares(
    matrix a: [[Double]],
    values b: [Double],
    iterationLimit: Int? = nil
) throws -> [Double] {
    guard let width = a.first?.count, width > 0, a.count == b.count, a.allSatisfy({ $0.count == width }) else {
        throw DistributionFitError.shape
    }
    let height = a.count
    let limit = iterationLimit ?? width * 3
    var x = [Double](repeating: 0, count: width)
    var passive = [Bool](repeating: false, count: width)

    func residualGradient() -> [Double] {
        var residual = b
        for row in 0..<height {
            var predicted = 0.0
            for column in 0..<width {
                predicted += a[row][column] * x[column]
            }
            residual[row] -= predicted
        }
        var gradient = [Double](repeating: 0, count: width)
        for column in 0..<width {
            var sum = 0.0
            for row in 0..<height {
                sum += a[row][column] * residual[row]
            }
            gradient[column] = sum
        }
        return gradient
    }

    // A column enters only on a gradient above rounding noise: at an exact
    // solution, a 1e-17 gradient would otherwise enter, solve to zero, leave and
    // enter again until the iteration limit. The noise level is per column
    // (|a_j|·|b|), so a column far smaller than the others can still enter.
    let valuesNorm = b.reduce(0) { $0 + $1 * $1 }.squareRoot()
    let tolerance = (0..<width).map { column in
        1e-12 * a.reduce(0) { $0 + $1[column] * $1[column] }.squareRoot() * valuesNorm
    }
    var iterations = 0
    while iterations < limit {
        let gradient = residualGradient()
        var entering = -1
        var largest = 0.0
        for column in 0..<width where !passive[column] && gradient[column] > tolerance[column] && gradient[column] > largest {
            largest = gradient[column]
            entering = column
        }
        if entering < 0 {
            return x
        }
        passive[entering] = true
        iterations += 1

        var inner = 0
        while inner < limit {
            inner += 1
            let columns = (0..<width).filter { passive[$0] }
            if columns.isEmpty {
                break
            }
            let solved = try leastSquaresColumns(matrix: a, columns: columns, values: b)
            var candidate = [Double](repeating: 0, count: width)
            for (offset, column) in columns.enumerated() {
                candidate[column] = solved[offset]
            }
            if columns.allSatisfy({ candidate[$0] > 1e-12 }) {
                x = candidate
                break
            }
            var alpha = Double.infinity
            for column in columns where candidate[column] <= 1e-12 {
                let denominator = x[column] - candidate[column]
                guard denominator != 0 else { continue }
                alpha = min(alpha, x[column] / denominator)
            }
            if !alpha.isFinite {
                throw DistributionFitError.didNotConverge
            }
            for column in 0..<width {
                x[column] += alpha * (candidate[column] - x[column])
            }
            for column in columns where x[column] <= 1e-10 {
                passive[column] = false
                x[column] = 0
            }
        }
    }
    throw DistributionFitError.didNotConverge
}

/// Rayleigh-limit conversion of an intensity distribution to volume percent.
///
/// Valid only when the diameter is much smaller than the wavelength, where
/// scattered intensity scales as `d⁶` and volume as `d³`, so a volume weight is
/// `intensity / d³`. For particles near or above about λ/10, use `mieVolumePercents`.
public func rayleighVolumePercents(
    diametersNanometers: [Double],
    intensityPercents: [Double]
) throws -> [Double] {
    try normalized(diametersNanometers: diametersNanometers, intensityPercents: intensityPercents, power: 3)
}

/// Rayleigh-limit number percent: `intensity / d⁶`.
public func rayleighNumberPercents(
    diametersNanometers: [Double],
    intensityPercents: [Double]
) throws -> [Double] {
    try normalized(diametersNanometers: diametersNanometers, intensityPercents: intensityPercents, power: 6)
}

/// Mie intensity → volume percent for homogeneous spheres, at the detector angle.
///
/// `materialAbsorption` is the imaginary part κ of the particle index `n + iκ`.
/// The default polarization is `.perpendicular`: a vertically polarized laser with
/// the detector in the horizontal plane, which is the usual DLS geometry. See
/// `DistributionConverter` for the full API and docs/mie.md for the method.
public func mieVolumePercents(
    diametersNanometers: [Double],
    intensityPercents: [Double],
    materialRefractiveIndex: Double,
    materialAbsorption: Double,
    dispersantRefractiveIndex: Double,
    wavelengthNanometers: Double,
    scatteringAngleDegrees: Double,
    polarization: MiePolarization = .perpendicular
) throws -> [Double] {
    try miePercents(
        to: .volume, diametersNanometers: diametersNanometers, intensityPercents: intensityPercents,
        optics: MieOptics(
            particleRefractiveIndex: MieComplex(real: materialRefractiveIndex, imaginary: materialAbsorption),
            dispersantRefractiveIndex: dispersantRefractiveIndex,
            wavelengthNanometers: wavelengthNanometers,
            scatteringAngleDegrees: scatteringAngleDegrees,
            polarization: polarization
        )
    )
}

/// Mie intensity → number percent. Same inputs and conventions as `mieVolumePercents`.
public func mieNumberPercents(
    diametersNanometers: [Double],
    intensityPercents: [Double],
    materialRefractiveIndex: Double,
    materialAbsorption: Double,
    dispersantRefractiveIndex: Double,
    wavelengthNanometers: Double,
    scatteringAngleDegrees: Double,
    polarization: MiePolarization = .perpendicular
) throws -> [Double] {
    try miePercents(
        to: .number, diametersNanometers: diametersNanometers, intensityPercents: intensityPercents,
        optics: MieOptics(
            particleRefractiveIndex: MieComplex(real: materialRefractiveIndex, imaginary: materialAbsorption),
            dispersantRefractiveIndex: dispersantRefractiveIndex,
            wavelengthNanometers: wavelengthNanometers,
            scatteringAngleDegrees: scatteringAngleDegrees,
            polarization: polarization
        )
    )
}

/// An all-zero intensity distribution converts to all zeros, matching the Rayleigh
/// helpers; every other conversion error propagates.
private func miePercents(
    to basis: DistributionBasis,
    diametersNanometers: [Double],
    intensityPercents: [Double],
    optics: MieOptics
) throws -> [Double] {
    guard diametersNanometers.count == intensityPercents.count else { throw DistributionFitError.lengthMismatch }
    guard !diametersNanometers.isEmpty else { return [] }
    guard diametersNanometers.allSatisfy({ $0.isFinite && $0 > 0 }) else { throw DistributionFitError.nonPositiveDiameter }
    for (index, weight) in intensityPercents.enumerated() {
        guard weight.isFinite && weight >= 0 else {
            throw DistributionConversionError.invalidWeight(index: index)
        }
    }
    guard intensityPercents.contains(where: { $0 > 0 }) else {
        return Array(repeating: 0, count: intensityPercents.count)
    }
    return try DistributionConverter.convert(
        diametersNanometers: diametersNanometers,
        weights: intensityPercents,
        from: .intensity,
        to: basis,
        optics: optics
    ).percents
}

private func normalized(
    diametersNanometers: [Double],
    intensityPercents: [Double],
    power: Double
) throws -> [Double] {
    guard diametersNanometers.count == intensityPercents.count else { throw DistributionFitError.lengthMismatch }
    guard !diametersNanometers.isEmpty else { return [] }
    var weights: [Double] = []
    weights.reserveCapacity(diametersNanometers.count)
    for (index, (diameter, intensity)) in zip(diametersNanometers, intensityPercents).enumerated() {
        guard diameter.isFinite && diameter > 0 else { throw DistributionFitError.nonPositiveDiameter }
        guard intensity.isFinite && intensity >= 0 else {
            throw DistributionConversionError.invalidWeight(index: index)
        }
        weights.append(intensity / pow(diameter, power))
    }
    let total = weights.reduce(0, +)
    if !total.isFinite {
        // Fallback to log-space normalization if extreme diameters overflow `pow(d, power)`.
        let logs = zip(diametersNanometers, intensityPercents).map { d, w -> Double in
            w > 0 ? log(w) - power * log(d) : -.infinity
        }
        guard let maxLog = logs.max(), maxLog.isFinite else {
            return Array(repeating: 0, count: weights.count)
        }
        let scaled = logs.map { $0.isFinite ? exp($0 - maxLog) : 0 }
        let sum = scaled.reduce(0, +)
        guard sum > 0 else { return Array(repeating: 0, count: weights.count) }
        return scaled.map { $0 / sum * 100 }
    }
    guard total > 0 else { return Array(repeating: 0, count: weights.count) }
    return weights.map { $0 / total * 100 }
}

private func leastSquaresColumns(matrix a: [[Double]], columns: [Int], values b: [Double]) throws -> [Double] {
    let width = columns.count
    var normal = Array(repeating: Array(repeating: 0.0, count: width), count: width)
    var right = Array(repeating: 0.0, count: width)
    for row in a.indices {
        for i in 0..<width {
            let ai = a[row][columns[i]]
            right[i] += ai * b[row]
            for j in 0..<width {
                normal[i][j] += ai * a[row][columns[j]]
            }
        }
    }
    do {
        return try gaussianSolve(matrix: normal, right: right)
    } catch CumulantsError.singularFit {
        throw DistributionFitError.singular
    }
}
