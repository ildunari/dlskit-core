import Foundation

// Mode robustness sweep: does a size peak survive reasonable analysis choices?
//
// The sweep reruns `SizeInversion` over a small, fixed grid of regularization
// strengths, lag-channel trims and baseline choices, then matches each run's peaks
// to the peaks of the default (reference) fit by log-diameter proximity.
// docs/mode-robustness.md has the grid, the matching rule, the thresholds and the
// limits. The persistence fraction is sensitivity to those choices, not a
// probability that a population exists.

/// Which lag channels a run drops before fitting.
public struct ModeRobustnessLagTrim: Sendable, Equatable, Hashable {
    /// Channels removed from the start of the correlogram (the shortest lags).
    public var dropFirst: Int
    /// Fraction of the channels removed from the end (the longest lags), rounded up.
    public var dropLastFraction: Double

    public init(dropFirst: Int = 0, dropLastFraction: Double = 0) {
        self.dropFirst = dropFirst
        self.dropLastFraction = dropLastFraction
    }

    public static let none = ModeRobustnessLagTrim()

    /// Channels removed from the end of a correlogram of `count` channels.
    public func dropLast(of count: Int) -> Int {
        dropLastFraction > 0 ? Int(ceil(Double(count) * dropLastFraction)) : 0
    }

    public var label: String {
        switch (dropFirst > 0, dropLastFraction > 0) {
        case (false, false): "all lags"
        case (true, false): "first \(dropFirst) lags dropped"
        case (false, true): "last \(Int((dropLastFraction * 100).rounded()))% of lags dropped"
        case (true, true): "first \(dropFirst) and last \(Int((dropLastFraction * 100).rounded()))% of lags dropped"
        }
    }
}

/// A baseline choice for a run, among those `SizeInversion` already supports.
public enum ModeRobustnessBaseline: Sendable, Equatable, Hashable {
    /// The reference fit's own baseline (a stored δ, the theoretical value, or
    /// whatever the caller's options name).
    case reference
    /// The median of the final fraction of channels (`SizeInversionBaseline.estimateTail`).
    case estimateTail(fraction: Double)

    public var label: String {
        switch self {
        case .reference: "reference baseline"
        case .estimateTail(let fraction): "baseline from last \(Int((fraction * 100).rounded()))% of lags"
        }
    }
}

/// The analysis choices the sweep varies. The default is 5 × 3 × 2 = 30 runs,
/// one of which is the reference fit itself.
public struct ModeRobustnessGrid: Sendable, Equatable {
    /// Multiples of the reference fit's chosen alpha (GCV, or GCV × 0.05 for narrow modes).
    public var alphaMultipliers: [Double]
    public var lagTrims: [ModeRobustnessLagTrim]
    public var baselines: [ModeRobustnessBaseline]

    public init(
        alphaMultipliers: [Double] = [0.1, 0.3, 1, 3, 10],
        lagTrims: [ModeRobustnessLagTrim] = [.none, .init(dropFirst: 3), .init(dropLastFraction: 0.1)],
        baselines: [ModeRobustnessBaseline] = [.reference, .estimateTail(fraction: 0.1)]
    ) {
        self.alphaMultipliers = alphaMultipliers
        self.lagTrims = lagTrims
        self.baselines = baselines
    }

    public static let standard = ModeRobustnessGrid()

    /// Every combination, in a fixed order: baseline, then trim, then alpha.
    public var recipes: [ModeRobustnessRecipe] {
        var recipes: [ModeRobustnessRecipe] = []
        for baseline in baselines {
            for trim in lagTrims {
                for multiplier in alphaMultipliers {
                    recipes.append(ModeRobustnessRecipe(alphaMultiplier: multiplier, lagTrim: trim, baseline: baseline))
                }
            }
        }
        return recipes
    }
}

/// One run of the sweep.
public struct ModeRobustnessRecipe: Sendable, Equatable, Hashable {
    public var alphaMultiplier: Double
    public var lagTrim: ModeRobustnessLagTrim
    public var baseline: ModeRobustnessBaseline

    public init(alphaMultiplier: Double, lagTrim: ModeRobustnessLagTrim, baseline: ModeRobustnessBaseline) {
        self.alphaMultiplier = alphaMultiplier
        self.lagTrim = lagTrim
        self.baseline = baseline
    }

    /// The default-settings fit.
    public var isReference: Bool {
        alphaMultiplier == 1 && lagTrim == .none && baseline == .reference
    }

    public var label: String {
        "α × \(String(format: "%g", alphaMultiplier)), \(lagTrim.label), \(baseline.label)"
    }
}

/// How a reference peak behaved across the sweep.
public enum ModeRobustnessClassification: String, Sendable, Codable, CaseIterable {
    /// Matched in at least `persistsFraction` of the successful runs with its mode
    /// moving by at most `maximumModeSpread`, and not a boundary peak.
    case persists
    /// Matched in fewer runs than that, or its mode moves further.
    case dependsOnSettings
    /// Mode in the grid's outer bins in at least half of its matched runs; or tail
    /// reaching them in at least half with the mode moving by more than
    /// `maximumModeSpread`; or too few runs succeeded to judge.
    case boundaryOrUnresolved

    public var displayName: String {
        switch self {
        case .persists: "Persists across the sweep"
        case .dependsOnSettings: "Depends on settings"
        case .boundaryOrUnresolved: "Boundary or unresolved"
        }
    }
}

/// The fixed rules the sweep classifies with. docs/mode-robustness.md explains each.
public enum ModeRobustnessThresholds {
    /// A run peak matches a reference peak when their mode diameters differ by at
    /// most this factor (ln 2 in log diameter), capped at half the log distance to
    /// the neighbouring reference peak so no run peak can match two.
    public static let matchFactor = 2.0
    /// Fraction of successful runs a peak must appear in to persist.
    public static let persistsFraction = 0.9
    /// Fraction of runs that must succeed before any peak can be called persistent.
    public static let minimumSuccessfulFraction = 0.5
    /// Fraction of a peak's matched runs whose mode lies in the outer bins that
    /// makes it a boundary peak.
    public static let boundaryModeFraction = 0.5
    /// Fraction of a peak's matched runs whose tail reaches the outer bins that,
    /// together with a mode spread above `maximumModeSpread`, makes it unresolved.
    public static let boundaryTailFraction = 0.5
    /// Largest max/min mode diameter over matched runs a persistent peak may have.
    public static let maximumModeSpread = 2.0
    /// The outer 5% of bins at each end (at least two), as `boundaryIntensityPercent` uses.
    public static func boundaryBinCount(bins: Int) -> Int {
        max(2, Int(ceil(Double(bins) * 0.05)))
    }

    public static let caveat = "Persistence is sensitivity to analysis choices on this one correlogram, not a probability that the population exists. A peak that persists can still be an artifact of the data (dust, a baseline error), and the size grid is not a resolution claim."
}

/// A peak one run found, in the terms the sweep needs.
public struct ModeRobustnessRunPeak: Sendable, Equatable {
    public let modeDiameterNanometers: Double
    public let meanDiameterNanometers: Double
    public let intensityPercent: Double
    /// The peak's mode (tallest bin) lies in the outer bins of the size grid.
    public let modeAtEdge: Bool
    /// The peak's basin, its tail included, reaches the outer bins of the size grid.
    public let tailReachesEdge: Bool
    /// Index of the reference peak it matched, or nil for an extra peak.
    public let matchedReferencePeak: Int?
}

/// One run's outcome.
public struct ModeRobustnessRun: Sendable, Equatable {
    public enum Outcome: Sendable, Equatable {
        case fitted(peaks: [ModeRobustnessRunPeak], alpha: Double, baseline: Double, boundaryIntensityPercent: Double)
        case failed(String)
    }

    public let recipe: ModeRobustnessRecipe
    public let outcome: Outcome

    public var peaks: [ModeRobustnessRunPeak] {
        if case .fitted(let peaks, _, _, _) = outcome { return peaks }
        return []
    }

    public var failure: String? {
        if case .failed(let message) = outcome { return message }
        return nil
    }
}

/// What the sweep says about one reference peak.
public struct ModeRobustnessPeakSummary: Sendable, Equatable {
    public let reference: SizeDistributionPeak
    /// Successful runs (the reference included) in which a matching peak appears.
    public let matchedRuns: Int
    public let successfulRuns: Int
    public let minimumModeDiameterNanometers: Double
    public let maximumModeDiameterNanometers: Double
    public let minimumIntensityPercent: Double
    public let maximumIntensityPercent: Double
    /// Matched runs in which the peak's mode lies in the size grid's outer bins.
    public let modeEdgeRuns: Int
    /// Matched runs in which the peak's basin (its tail) reaches the outer bins,
    /// whether or not its mode does. A note, not a classification rule.
    public let tailEdgeRuns: Int
    public let classification: ModeRobustnessClassification

    public var persistenceFraction: Double {
        successfulRuns > 0 ? Double(matchedRuns) / Double(successfulRuns) : 0
    }

    /// "Tail reaches the size-range edge in N of M fits", or nil when it never does.
    public var tailNote: String? {
        tailEdgeRuns > 0 ? "Tail reaches the size-range edge in \(tailEdgeRuns) of \(matchedRuns) fits" : nil
    }
}

public struct ModeRobustnessReport: Sendable, Equatable {
    /// The default-settings fit the peaks are taken from.
    public let reference: SizeInversionResult
    public let peaks: [ModeRobustnessPeakSummary]
    /// Every run in grid order, the reference included.
    public let runs: [ModeRobustnessRun]

    public var successfulRuns: Int { runs.filter { $0.failure == nil }.count }
    public var failedRuns: [ModeRobustnessRun] { runs.filter { $0.failure != nil } }
    /// Successful runs that found at least one peak matching no reference peak.
    public var runsWithExtraPeaks: Int {
        runs.filter { $0.peaks.contains { $0.matchedReferencePeak == nil } }.count
    }
}

public enum ModeRobustnessSweep {
    /// Fits the reference, then every other recipe in `grid`, and classifies the
    /// reference peaks. Throws the reference fit's error when that fit fails; a
    /// failed sweep run is reported in `runs` instead. Checks `Task.isCancelled`
    /// before each fit and before returning, and throws `CancellationError`. `progress` is called after
    /// each fit with (completed, total).
    ///
    /// `options` are the reference fit's options. Each other run fixes alpha at a
    /// multiple of the reference's chosen alpha, so `method` matters only for the
    /// reference.
    public static func run(
        lagTimesSeconds: [Double],
        correlation: [Double],
        parameters: SizeInversionParameters,
        options: SizeInversionOptions = .init(),
        grid: ModeRobustnessGrid = .standard,
        progress: (_ completed: Int, _ total: Int) -> Void = { _, _ in }
    ) throws -> ModeRobustnessReport {
        guard !grid.alphaMultipliers.isEmpty, !grid.lagTrims.isEmpty, !grid.baselines.isEmpty,
              grid.alphaMultipliers.allSatisfy({ $0.isFinite && $0 >= 0 }),
              grid.lagTrims.allSatisfy({ $0.dropFirst >= 0 && $0.dropLastFraction >= 0 && $0.dropLastFraction < 0.5 }),
              // SizeInversion accepts a tail fraction in (0, 0.5]; anything else would
              // fail every run that uses it and leave the verdict to the other runs.
              grid.baselines.allSatisfy({ baseline in
                  if case .estimateTail(let fraction) = baseline { return fraction.isFinite && fraction > 0 && fraction <= 0.5 }
                  return true
              }) else {
            throw SizeInversionError.invalidParameter("mode robustness grid")
        }
        var recipes = grid.recipes
        // The reference runs first; add it if the grid leaves it out.
        if let index = recipes.firstIndex(where: \.isReference) {
            recipes.remove(at: index)
        }
        let total = recipes.count + 1
        try Task.checkCancellation()
        let reference = try SizeInversion.fit(
            lagTimesSeconds: lagTimesSeconds, correlation: correlation,
            parameters: parameters, options: options
        )
        progress(1, total)
        let referenceRecipe = ModeRobustnessRecipe(alphaMultiplier: 1, lagTrim: .none, baseline: .reference)
        let bins = reference.diametersNanometers.count
        let edge = ModeRobustnessThresholds.boundaryBinCount(bins: bins)
        let referencePeaks = reference.peaks
        let tolerances = matchTolerances(referencePeaks)

        func isEdge(_ index: Int) -> Bool { index < edge || index >= bins - edge }
        func runPeaks(_ result: SizeInversionResult) -> [ModeRobustnessRunPeak] {
            let assignments = match(result.peaks, to: referencePeaks, tolerances: tolerances)
            return result.peaks.enumerated().map { index, peak in
                ModeRobustnessRunPeak(
                    modeDiameterNanometers: peak.modeDiameterNanometers,
                    meanDiameterNanometers: peak.meanDiameterNanometers,
                    intensityPercent: peak.intensityPercent,
                    modeAtEdge: isEdge(modeIndex(peak.modeDiameterNanometers, in: result.diametersNanometers)),
                    tailReachesEdge: isEdge(peak.lowerBinIndex) || isEdge(peak.upperBinIndex),
                    matchedReferencePeak: assignments[index]
                )
            }
        }

        var runs = [ModeRobustnessRun(recipe: referenceRecipe, outcome: .fitted(
            peaks: runPeaks(reference), alpha: reference.chosenAlpha, baseline: reference.baseline,
            boundaryIntensityPercent: reference.quality.boundaryIntensityPercent
        ))]
        for (index, recipe) in recipes.enumerated() {
            try Task.checkCancellation()
            var runOptions = options
            runOptions.method = .contin
            runOptions.alpha = reference.chosenAlpha * recipe.alphaMultiplier
            switch recipe.baseline {
            case .reference: break
            case .estimateTail(let fraction): runOptions.baseline = .estimateTail(fraction: fraction)
            }
            let count = lagTimesSeconds.count
            let first = min(recipe.lagTrim.dropFirst, count)
            let last = max(first, count - recipe.lagTrim.dropLast(of: count))
            let outcome: ModeRobustnessRun.Outcome
            do {
                let result = try SizeInversion.fit(
                    lagTimesSeconds: Array(lagTimesSeconds[first..<last]),
                    correlation: Array(correlation[first..<last]),
                    parameters: parameters, options: runOptions
                )
                outcome = .fitted(
                    peaks: runPeaks(result), alpha: result.chosenAlpha, baseline: result.baseline,
                    boundaryIntensityPercent: result.quality.boundaryIntensityPercent
                )
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                outcome = .failed(describe(error))
            }
            runs.append(ModeRobustnessRun(recipe: recipe, outcome: outcome))
            progress(index + 2, total)
        }
        // A cancel during the last fit or the last progress call still cancels.
        try Task.checkCancellation()
        return ModeRobustnessReport(
            reference: reference,
            peaks: summarize(referencePeaks, runs: runs),
            runs: runs
        )
    }

    /// The grid bin nearest a diameter in log terms (a peak's mode is a grid value).
    static func modeIndex(_ diameter: Double, in grid: [Double]) -> Int {
        grid.indices.min { abs(log(grid[$0] / diameter)) < abs(log(grid[$1] / diameter)) } ?? 0
    }

    /// Log-diameter match tolerance for each reference peak: ln(matchFactor),
    /// capped at half the log distance to the nearest other reference peak.
    static func matchTolerances(_ peaks: [SizeDistributionPeak]) -> [Double] {
        peaks.indices.map { i in
            var tolerance = log(ModeRobustnessThresholds.matchFactor)
            for j in peaks.indices where j != i {
                let distance = abs(log(peaks[j].modeDiameterNanometers / peaks[i].modeDiameterNanometers))
                tolerance = min(tolerance, distance / 2)
            }
            return tolerance
        }
    }

    /// For each run peak, the reference peak it matches. Each reference peak takes
    /// at most one run peak: the nearest in log mode diameter within its tolerance.
    static func match(_ peaks: [SizeDistributionPeak], to reference: [SizeDistributionPeak], tolerances: [Double]) -> [Int?] {
        var assignments = [Int?](repeating: nil, count: peaks.count)
        for (r, target) in reference.enumerated() {
            var best: (index: Int, distance: Double)?
            for (index, peak) in peaks.enumerated() where assignments[index] == nil {
                let distance = abs(log(peak.modeDiameterNanometers / target.modeDiameterNanometers))
                guard distance <= tolerances[r] else { continue }
                if best == nil || distance < best!.distance { best = (index, distance) }
            }
            if let best { assignments[best.index] = r }
        }
        return assignments
    }

    static func summarize(_ reference: [SizeDistributionPeak], runs: [ModeRobustnessRun]) -> [ModeRobustnessPeakSummary] {
        let successful = runs.filter { $0.failure == nil }
        let enoughRuns = Double(successful.count) >= ModeRobustnessThresholds.minimumSuccessfulFraction * Double(runs.count)
        return reference.enumerated().map { r, peak in
            let matched = successful.compactMap { run in run.peaks.first { $0.matchedReferencePeak == r } }
            let modes = matched.map(\.modeDiameterNanometers)
            let intensities = matched.map(\.intensityPercent)
            let modeEdgeRuns = matched.filter(\.modeAtEdge).count
            let tailEdgeRuns = matched.filter(\.tailReachesEdge).count
            let spread = (modes.max() ?? 1) / (modes.min() ?? 1)
            let modeAtBoundary = Double(modeEdgeRuns) >= ModeRobustnessThresholds.boundaryModeFraction * Double(matched.count)
            let tailUnresolved = Double(tailEdgeRuns) >= ModeRobustnessThresholds.boundaryTailFraction * Double(matched.count)
                && spread > ModeRobustnessThresholds.maximumModeSpread
            let atBoundary = !matched.isEmpty && (modeAtBoundary || tailUnresolved)
            let fraction = successful.isEmpty ? 0 : Double(matched.count) / Double(successful.count)
            let classification: ModeRobustnessClassification
            if atBoundary || !enoughRuns {
                classification = .boundaryOrUnresolved
            } else if fraction >= ModeRobustnessThresholds.persistsFraction,
                      spread <= ModeRobustnessThresholds.maximumModeSpread {
                classification = .persists
            } else {
                classification = .dependsOnSettings
            }
            return ModeRobustnessPeakSummary(
                reference: peak,
                matchedRuns: matched.count,
                successfulRuns: successful.count,
                minimumModeDiameterNanometers: modes.min() ?? peak.modeDiameterNanometers,
                maximumModeDiameterNanometers: modes.max() ?? peak.modeDiameterNanometers,
                minimumIntensityPercent: intensities.min() ?? peak.intensityPercent,
                maximumIntensityPercent: intensities.max() ?? peak.intensityPercent,
                modeEdgeRuns: modeEdgeRuns,
                tailEdgeRuns: tailEdgeRuns,
                classification: classification
            )
        }
    }

    /// A sentence for a failed run.
    public static func describe(_ error: any Error) -> String {
        switch error {
        case let error as SizeInversionError:
            switch error {
            case .shape: "The lags and values do not match in length or order."
            case .invalidParameter(let name): "Invalid input: \(name)."
            case .insufficientUsableSamples(let count): "Only \(count) channels stay above the noise; at least 8 are needed."
            case .noSignal: "No signal above the baseline."
            case .numericalFailure: "The fit produced non-finite values."
            case .solverDidNotConverge: "The solver did not converge."
            }
        default:
            String(describing: error)
        }
    }
}
