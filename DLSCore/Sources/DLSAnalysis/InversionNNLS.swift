import Foundation

/// The *actual* least-squares system, including any regularization rows.
///
/// This is retained for a rank-revealing QR fallback. Solving a nearly singular
/// normal equation with another normal-equation method cannot recover the
/// precision already lost in forming AᵀA.
struct InversionLeastSquaresSystem: Sendable {
    let matrix: [Double]
    let values: [Double]
    let rows: Int
    let columns: Int
}

struct InversionNNLSSolution: Sendable {
    let x: [Double]
    let converged: Bool
    let iterations: Int

    /// Infinity norm of the projected KKT gradient, divided by ||Aᵀb||∞.
    /// Zero coefficients require Aᵀ(b-Ax) ≤ 0; positive coefficients require 0.
    let kktResidual: Double
}

/// Lawson–Hanson active-set NNLS with a warm start, diagonal scaling, and a
/// column-pivoted Householder QR fallback. No diagonal ridge is added.
enum InversionNNLS {
    /// Minimize 1/2 xᵀ H x - rhsᵀ x, subject to x ≥ 0.
    ///
    /// `hessian` is a symmetric, positive-semidefinite, row-major matrix. The
    /// caller supplies the entire Hessian, including its chosen regularization.
    /// `leastSquares`, when supplied, must describe that same objective.
    static func solve(
        hessian: [Double],
        rhs: [Double],
        count: Int,
        initial: [Double]? = nil,
        relativeTolerance: Double = 1e-10,
        maxIterations: Int = 0,
        leastSquares: InversionLeastSquaresSystem? = nil
    ) -> InversionNNLSSolution {
        guard count >= 0, count <= Int.max / max(count, 1),
              hessian.count == count * count, rhs.count == count,
              relativeTolerance.isFinite, relativeTolerance > 0,
              hessian.allSatisfy(\.isFinite), rhs.allSatisfy(\.isFinite),
              initial == nil || initial?.count == count,
              leastSquares == nil || valid(leastSquares!, columns: count) else {
            return .init(x: [], converged: false, iterations: 0, kktResidual: .infinity)
        }
        guard count > 0 else {
            return .init(x: [], converged: true, iterations: 0, kktResidual: 0)
        }

        let rhsScale = max(rhs.reduce(0) { max($0, abs($1)) }, Double.leastNormalMagnitude)
        var largestDiagonal = 0.0
        var diagonalScale = Array(repeating: 1.0, count: count)
        for i in 0..<count {
            let diagonal = hessian[i * count + i]
            guard diagonal >= 0 else {
                return .init(x: Array(repeating: 0, count: count), converged: false,
                             iterations: 0, kktResidual: .infinity)
            }
            largestDiagonal = max(largestDiagonal, diagonal)
            diagonalScale[i] = diagonal > 0 ? sqrt(diagonal) : 1
        }
        var x = initial?.map { $0.isFinite ? max(0, $0) : 0 }
            ?? Array(repeating: 0.0, count: count)
        let naturalScale = rhsScale / max(largestDiagonal, Double.leastNormalMagnitude)
        let coefficientScale = max(x.max() ?? 0, naturalScale.isFinite ? naturalScale : 0)
        let zeroTolerance = 64 * Double.ulpOfOne * coefficientScale
        for i in 0..<count where x[i] <= zeroTolerance { x[i] = 0 }
        var passive = x.map { $0 > 0 }
        var needsPassiveSolve = passive.contains(true)
        var iterations = 0
        let iterationLimit = maxIterations > 0 ? maxIterations : max(200, 12 * count)
        let gradientTolerance = relativeTolerance * rhsScale
        var forceQR = false
        var gradient = Array(repeating: 0.0, count: count)

        while iterations < iterationLimit {
            if needsPassiveSolve {
                let indices = (0..<count).filter { passive[$0] }
                if indices.isEmpty {
                    needsPassiveSolve = false
                } else {
                    iterations += 1
                    guard let coefficients = passiveSolution(
                        hessian: hessian, rhs: rhs, count: count, active: indices,
                        leastSquares: leastSquares, forceQR: forceQR
                    ), coefficients.allSatisfy(\.isFinite) else { break }

                    var z = Array(repeating: 0.0, count: count)
                    var isPositive = true
                    for (local, global) in indices.enumerated() {
                        z[global] = coefficients[local]
                        if coefficients[local] <= zeroTolerance { isPositive = false }
                    }
                    if isPositive {
                        x = z
                        needsPassiveSolve = false
                    } else {
                        // Move only as far as the first nonnegativity boundary,
                        // then remove every coefficient that reaches it.
                        var step = 1.0
                        for i in indices where z[i] <= zeroTolerance {
                            if z[i] <= 0, x[i] > z[i] {
                                // x / (x + |z|), without overflowing the sum
                                // when both finite magnitudes are very large.
                                let magnitude = -z[i]
                                let boundaryStep: Double
                                if x[i] >= magnitude {
                                    boundaryStep = 1 / (1 + magnitude / x[i])
                                } else {
                                    let ratio = x[i] / magnitude
                                    boundaryStep = ratio / (1 + ratio)
                                }
                                step = min(step, boundaryStep)
                            }
                        }
                        var removed = false
                        for i in indices {
                            // Convex interpolation avoids an overflowing z-x
                            // followed by 0*infinity at a zero-length step.
                            x[i] = (1 - step) * x[i] + step * z[i]
                            if x[i] <= zeroTolerance {
                                x[i] = 0
                                passive[i] = false
                                removed = true
                            }
                        }
                        // With a rank-deficient active set, a newly entered
                        // dependent column can have exactly zero step and zero
                        // coefficient. Ensure the loop still makes progress.
                        if !removed, let i = indices.first(where: { z[$0] <= zeroTolerance }) {
                            x[i] = 0
                            passive[i] = false
                        }
                        continue
                    }
                }
            }

            fillGradient(hessian: hessian, rhs: rhs, x: x, count: count, result: &gradient)
            let residual = projectedResidual(x: x, gradient: gradient) / rhsScale
            if residual <= relativeTolerance {
                return .init(x: x, converged: true, iterations: iterations, kktResidual: residual)
            }

            var entering: Int?
            var bestGradient = -Double.infinity
            for i in 0..<count where !passive[i] && gradient[i] > gradientTolerance {
                let scaledGradient = gradient[i] / diagonalScale[i]
                if scaledGradient > bestGradient {
                    bestGradient = scaledGradient
                    entering = i
                }
            }
            guard let entering else {
                // A passive normal-equation solve may have lost precision even
                // before Cholesky detects a small pivot. Try the original
                // least-squares system before reporting nonconvergence.
                if leastSquares != nil, !forceQR, passive.contains(true) {
                    forceQR = true
                    needsPassiveSolve = true
                    continue
                }
                break
            }
            passive[entering] = true
            needsPassiveSolve = true
        }

        fillGradient(hessian: hessian, rhs: rhs, x: x, count: count, result: &gradient)
        let residual = projectedResidual(x: x, gradient: gradient) / rhsScale
        return .init(x: x, converged: residual <= relativeTolerance,
                     iterations: iterations, kktResidual: residual)
    }

    /// Effective degrees of freedom on the selected positive face:
    /// tr((G_PP + α² R_PP)⁻¹ G_PP).
    ///
    /// For an ill-conditioned face, pass the augmented system and the number of
    /// data rows (before the penalty rows). A pivoted QR then obtains the same
    /// trace as the squared Frobenius norm of those rows of Q. It also handles
    /// exact rank deficiency without an invented ridge or a matrix inverse.
    static func degreesOfFreedom(
        dataGram: [Double],
        hessian: [Double],
        active: [Int],
        count: Int,
        leastSquares: InversionLeastSquaresSystem? = nil,
        dataRows: Int? = nil
    ) -> Double? {
        guard count >= 0, count <= Int.max / max(1, count),
              dataGram.count == count * count, hessian.count == count * count,
              active.allSatisfy({ $0 >= 0 && $0 < count }),
              Set(active).count == active.count else { return nil }
        guard !active.isEmpty else { return 0 }

        if let factor = Cholesky(hessian: hessian, count: count, active: active) {
            let p = active.count
            var total = 0.0
            for column in 0..<p {
                var b = Array(repeating: 0.0, count: p)
                for row in 0..<p {
                    b[row] = dataGram[active[row] * count + active[column]]
                }
                let solved = factor.solve(b)
                total += solved[column]
            }
            if total.isFinite, total >= -1e-7, total <= Double(p) + 1e-7 {
                return min(Double(p), max(0, total))
            }
        }

        guard let system = leastSquares, valid(system, columns: count),
              let dataRows, dataRows >= 0, dataRows <= system.rows,
              let qr = QR(system: system, active: active) else { return nil }
        return qr.leadingRowsProjectionTrace(dataRows)
    }

    /// Form the symmetric normal equations once, with all weights and penalty
    /// scales already represented in the supplied rows.
    static func normalEquations(
        for system: InversionLeastSquaresSystem
    ) -> (hessian: [Double], rhs: [Double]) {
        let n = system.columns
        guard valid(system, columns: n) else { return ([], []) }
        var hessian = Array(repeating: 0.0, count: n * n)
        var rhs = Array(repeating: 0.0, count: n)
        system.matrix.withUnsafeBufferPointer { a in
            hessian.withUnsafeMutableBufferPointer { h in
                rhs.withUnsafeMutableBufferPointer { b in
                    for row in 0..<system.rows {
                        let base = row * n
                        let y = system.values[row]
                        for i in 0..<n {
                            let ai = a[base + i]
                            b[i] += ai * y
                            for j in 0...i { h[i * n + j] += ai * a[base + j] }
                        }
                    }
                    for i in 0..<n {
                        for j in 0..<i { h[j * n + i] = h[i * n + j] }
                    }
                }
            }
        }
        return (hessian, rhs)
    }

    private static func valid(_ system: InversionLeastSquaresSystem, columns: Int) -> Bool {
        system.rows >= 0 && system.columns == columns && columns >= 0
            && columns <= Int.max / max(1, columns)
            && system.rows <= Int.max / max(1, columns)
            && system.matrix.count == system.rows * columns
            && system.values.count == system.rows
            && system.matrix.allSatisfy(\.isFinite) && system.values.allSatisfy(\.isFinite)
    }

    private static func fillGradient(
        hessian: [Double], rhs: [Double], x: [Double], count: Int,
        result: inout [Double]
    ) {
        hessian.withUnsafeBufferPointer { h in
            x.withUnsafeBufferPointer { coefficients in
                result.withUnsafeMutableBufferPointer { gradient in
                    for i in 0..<count {
                        var product = 0.0
                        let base = i * count
                        for j in 0..<count { product += h[base + j] * coefficients[j] }
                        gradient[i] = rhs[i] - product
                    }
                }
            }
        }
    }

    private static func projectedResidual(x: [Double], gradient: [Double]) -> Double {
        var result = 0.0
        for i in x.indices {
            // Swift's max(0, NaN) returns 0. Never let a nonfinite matrix
            // product or coefficient masquerade as a satisfied KKT condition.
            guard x[i].isFinite, x[i] >= 0, gradient[i].isFinite else { return .infinity }
            result = max(result, x[i] > 0 ? abs(gradient[i]) : max(0, gradient[i]))
        }
        return result.isFinite ? result : .infinity
    }

    private static func passiveSolution(
        hessian: [Double], rhs: [Double], count: Int, active: [Int],
        leastSquares: InversionLeastSquaresSystem?, forceQR: Bool
    ) -> [Double]? {
        if !forceQR, let factor = Cholesky(hessian: hessian, count: count, active: active) {
            return factor.solve(active.map { rhs[$0] })
        }
        if let leastSquares {
            return QR(system: leastSquares, active: active)?.solution()
        }
        // Without the original design, rank-revealing QR of H is the best
        // available fallback. It does not undo Gram conditioning; the public
        // convergence flag still requires the projected KKT residual to pass.
        let p = active.count
        var matrix = Array(repeating: 0.0, count: p * p)
        for i in 0..<p {
            for j in 0..<p { matrix[i * p + j] = hessian[active[i] * count + active[j]] }
        }
        let system = InversionLeastSquaresSystem(
            matrix: matrix, values: active.map { rhs[$0] }, rows: p, columns: p
        )
        return QR(system: system, active: Array(0..<p))?.solution()
    }

    /// Cholesky of D⁻¹ H_PP D⁻¹; diagonal scaling keeps very differently
    /// weighted columns from determining the pivot threshold for each other.
    private struct Cholesky {
        let lower: [Double]
        let scales: [Double]
        let count: Int

        init?(hessian: [Double], count originalCount: Int, active: [Int]) {
            let n = active.count
            var scales = Array(repeating: 0.0, count: n)
            for i in 0..<n {
                let diagonal = hessian[active[i] * originalCount + active[i]]
                guard diagonal.isFinite, diagonal > 0 else { return nil }
                scales[i] = sqrt(diagonal)
            }
            var lower = Array(repeating: 0.0, count: n * n)
            let pivotTolerance = max(1e-11, 128 * Double.ulpOfOne * Double(n))
            var failed = false
            lower.withUnsafeMutableBufferPointer { l in
                for i in 0..<n {
                    if failed { break }
                    for j in 0...i {
                        var value = (hessian[active[i] * originalCount + active[j]] / scales[i]) / scales[j]
                        for k in 0..<j { value -= l[i * n + k] * l[j * n + k] }
                        if i == j {
                            guard value.isFinite, value > pivotTolerance else {
                                failed = true
                                break
                            }
                            l[i * n + j] = sqrt(value)
                        } else {
                            l[i * n + j] = value / l[j * n + j]
                        }
                    }
                }
            }
            guard !failed else { return nil }
            self.lower = lower
            self.scales = scales
            self.count = n
        }

        func solve(_ values: [Double]) -> [Double] {
            let n = count
            var result = values
            lower.withUnsafeBufferPointer { l in
                result.withUnsafeMutableBufferPointer { x in
                    for i in 0..<n {
                        var value = x[i] / scales[i]
                        for j in 0..<i { value -= l[i * n + j] * x[j] }
                        x[i] = value / l[i * n + i]
                    }
                    if n > 0 {
                        for i in stride(from: n - 1, through: 0, by: -1) {
                            var value = x[i]
                            for j in (i + 1)..<n { value -= l[j * n + i] * x[j] }
                            x[i] = value / l[i * n + i]
                        }
                    }
                    for i in 0..<n { x[i] /= scales[i] }
                }
            }
            return result
        }
    }

    /// Column-pivoted Householder QR, retaining its reflectors for the GCV
    /// projection trace. No AᵀA is formed along this path.
    private struct QR {
        let matrix: [Double]
        let transformedValues: [Double]
        let permutation: [Int]
        let tau: [Double]
        let rows: Int
        let columns: Int
        let rank: Int

        init?(system: InversionLeastSquaresSystem, active: [Int]) {
            let m = system.rows
            let n = active.count
            guard m > 0, n > 0 else { return nil }
            var a = Array(repeating: 0.0, count: m * n)
            for row in 0..<m {
                for col in 0..<n { a[row * n + col] = system.matrix[row * system.columns + active[col]] }
            }
            var b = system.values
            var permutation = Array(0..<n)
            var taus = Array(repeating: 0.0, count: min(m, n))
            var rank = 0
            var firstNorm = 0.0
            a.withUnsafeMutableBufferPointer { a in
                for k in 0..<min(m, n) {
                    var bestColumn = k
                    var bestNorm = -1.0
                    // Recompute column norms: at this size it is inexpensive,
                    // and avoids cancellation in downdated norm estimates.
                    for column in k..<n {
                        var normSquared = 0.0
                        for row in k..<m {
                            let value = a[row * n + column]
                            normSquared += value * value
                        }
                        if normSquared > bestNorm {
                            bestNorm = normSquared
                            bestColumn = column
                        }
                    }
                    let norm = sqrt(max(0, bestNorm))
                    if k == 0 { firstNorm = norm }
                    let threshold = 64 * Double.ulpOfOne * Double(max(m, n)) * firstNorm
                    if !norm.isFinite || norm <= threshold || norm == 0 { break }
                    if bestColumn != k {
                        for row in 0..<m {
                            a.swapAt(row * n + k, row * n + bestColumn)
                        }
                        permutation.swapAt(k, bestColumn)
                    }
                    let diagonal = a[k * n + k]
                    let beta = diagonal >= 0 ? -norm : norm
                    let denominator = diagonal - beta
                    let tau = (beta - diagonal) / beta
                    taus[k] = tau
                    a[k * n + k] = beta
                    for row in (k + 1)..<m { a[row * n + k] /= denominator }
                    for column in (k + 1)..<n {
                        var dot = a[k * n + column]
                        for row in (k + 1)..<m { dot += a[row * n + k] * a[row * n + column] }
                        dot *= tau
                        a[k * n + column] -= dot
                        for row in (k + 1)..<m { a[row * n + column] -= a[row * n + k] * dot }
                    }
                    var dot = b[k]
                    for row in (k + 1)..<m { dot += a[row * n + k] * b[row] }
                    dot *= tau
                    b[k] -= dot
                    for row in (k + 1)..<m { b[row] -= a[row * n + k] * dot }
                    rank += 1
                }
            }
            self.matrix = a
            self.transformedValues = b
            self.permutation = permutation
            self.tau = taus
            self.rows = m
            self.columns = n
            self.rank = rank
        }

        func solution() -> [Double] {
            var pivoted = Array(repeating: 0.0, count: columns)
            if rank > 0 {
                for i in stride(from: rank - 1, through: 0, by: -1) {
                    var value = transformedValues[i]
                    for j in (i + 1)..<rank { value -= matrix[i * columns + j] * pivoted[j] }
                    pivoted[i] = value / matrix[i * columns + i]
                }
            }
            var result = Array(repeating: 0.0, count: columns)
            for i in 0..<columns { result[permutation[i]] = pivoted[i] }
            return result
        }

        func leadingRowsProjectionTrace(_ dataRows: Int) -> Double {
            guard rank > 0, dataRows > 0 else { return 0 }
            var total = 0.0
            for column in 0..<rank {
                var q = Array(repeating: 0.0, count: rows)
                q[column] = 1
                // Q = H₀ H₁ … Hᵣ₋₁. Reflectors after `column` leave this
                // unit vector unchanged, so only these need to be applied.
                for k in stride(from: column, through: 0, by: -1) {
                    var dot = q[k]
                    for row in (k + 1)..<rows { dot += matrix[row * columns + k] * q[row] }
                    dot *= tau[k]
                    q[k] -= dot
                    for row in (k + 1)..<rows { q[row] -= matrix[row * columns + k] * dot }
                }
                for row in 0..<dataRows { total += q[row] * q[row] }
            }
            return min(Double(rank), max(0, total))
        }
    }
}
