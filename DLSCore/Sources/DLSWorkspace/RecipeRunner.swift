import DLSAnalysis
import Foundation

/// One record a recipe is applied to, with the Sample Settings the user entered
/// for it. A plain value so a run can leave the main actor.
public struct RecipeInput: Sendable, Hashable {
    public var measurement: DLSMeasurement
    public var userSettings: SampleProperties

    public init(measurement: DLSMeasurement, userSettings: SampleProperties = SampleProperties()) {
        self.measurement = measurement
        self.userSettings = userSettings
    }
}

/// What one step did for one record.
public enum RecipeStepOutcome: Sendable, Hashable {
    /// The new record the step made.
    case produced(DLSMeasurement)
    /// The step does not apply to this record (a zeta step on a size record, a fit
    /// on a vendor average, a record without a correlogram). Not a problem.
    case skipped(String)
    /// The step applies but could not run, usually for a missing setting.
    case failed(String)

    public var record: DLSMeasurement? {
        if case .produced(let record) = self { return record }
        return nil
    }
}

/// Everything one run of a recipe did, record by record and step by step.
public struct RecipeRun: Sendable, Hashable {
    public struct Item: Sendable, Hashable {
        public var measurementID: DLSMeasurement.ID
        /// One outcome per recipe step, in step order.
        public var steps: [RecipeStepOutcome]
    }

    public var recipe: AnalysisRecipe
    public var runID: UUID
    public var ranAt: Date
    public var items: [Item]

    /// The new records, in input order and step order within each input.
    public var results: [DLSMeasurement] {
        items.flatMap { $0.steps.compactMap(\.record) }
    }

    /// Per step: how many records it made, and the reasons it skipped or failed
    /// with how many records each.
    public struct StepSummary: Sendable {
        public var step: RecipeStep
        public var produced: Int
        public var skipped: [(reason: String, count: Int)]
        public var failed: [(reason: String, count: Int)]
    }

    public var stepSummaries: [StepSummary] {
        recipe.steps.enumerated().map { index, step in
            var produced = 0
            var skipped: [(String, Int)] = []
            var failed: [(String, Int)] = []
            func count(_ reason: String, in list: inout [(String, Int)]) {
                if let i = list.firstIndex(where: { $0.0 == reason }) { list[i].1 += 1 } else { list.append((reason, 1)) }
            }
            for item in items where index < item.steps.count {
                switch item.steps[index] {
                case .produced: produced += 1
                case .skipped(let reason): count(reason, in: &skipped)
                case .failed(let reason): count(reason, in: &failed)
                }
            }
            return StepSummary(step: step, produced: produced, skipped: skipped, failed: failed)
        }
    }

    public var failureCount: Int {
        items.reduce(0) { total, item in
            total + item.steps.filter { if case .failed = $0 { true } else { false } }.count
        }
    }
}

/// Applies an `AnalysisRecipe` to records.
///
/// For each record, each step runs the step's analyzer through
/// `Workspace.reanalysis`, exactly as the inspector's buttons do, with the recipe's
/// settings over the user's Sample Settings over the file's values. The result
/// is a new record marked with `RecipeProvenance`. Nothing is changed: the caller
/// appends `RecipeRun.results` to the workspace (`Workspace.add`).
///
/// One record's failure never stops the others, and the outcome does not depend on
/// the order of the inputs.
public enum RecipeRunner {
    public static func run(
        _ recipe: AnalysisRecipe,
        on inputs: [RecipeInput],
        runID: UUID = UUID(),
        ranAt: Date = Date()
    ) throws -> RecipeRun {
        if let problem = recipe.problems.first { throw RecipeRunError.invalidRecipe(problem) }
        var items: [RecipeRun.Item] = []
        for input in inputs {
            try Task.checkCancellation()
            items.append(RecipeRun.Item(
                measurementID: input.measurement.id,
                steps: steps(of: recipe, on: input, runID: runID, ranAt: ranAt)
            ))
        }
        return RecipeRun(recipe: recipe, runID: runID, ranAt: ranAt, items: items)
    }

    private static func steps(of recipe: AnalysisRecipe, on input: RecipeInput, runID: UUID, ranAt: Date) -> [RecipeStepOutcome] {
        var outcomes: [RecipeStepOutcome] = []
        for (index, step) in recipe.steps.enumerated() {
            let source: RecipeInput
            switch step.input {
            case .measurement:
                source = input
            case .previousStep:
                guard let previous = outcomes.last?.record else {
                    outcomes.append(.skipped("The previous step made no record."))
                    continue
                }
                // A record the recipe just made carries the values it was made with
                // as its stored values. The original's Sample Settings come along
                // too: applied again they change nothing, but the step's provenance
                // then records them, so a rerun with other settings isn't pooled.
                source = RecipeInput(measurement: previous, userSettings: input.userSettings)
            }
            outcomes.append(outcome(of: step.analysis, recipe: recipe, on: source, stepIndex: index, runID: runID, ranAt: ranAt))
        }
        return outcomes
    }

    /// When a recipe names a different dispersant than the record stored (and neither
    /// the recipe nor the user's Sample Settings sets viscosity or dielectric), clear
    /// the record's stored viscosity/dielectric before resolving so the old solvent's
    /// values never bleed into the new solvent.
    private static func measurementForResolution(
        _ measurement: DLSMeasurement,
        recipeSettings: SampleProperties,
        userSettings: SampleProperties
    ) -> DLSMeasurement {
        guard let recipeDispersant = recipeSettings.dispersantName?.trimmingCharacters(in: .whitespaces),
              !recipeDispersant.isEmpty else {
            return measurement
        }
        let storedDispersant = measurement.storedProperties.dispersantName?.trimmingCharacters(in: .whitespaces)
        if let storedDispersant, !storedDispersant.isEmpty {
            let sameDispersant = recipeDispersant.caseInsensitiveCompare(storedDispersant) == .orderedSame
                || (SampleSettingsResolver.isWater(recipeDispersant) && SampleSettingsResolver.isWater(storedDispersant))
            guard !sameDispersant else { return measurement }
        } else if measurement.storedProperties.viscosityMillipascalSeconds == nil,
                  measurement.storedProperties.dielectricConstant == nil {
            return measurement
        }
        let override = recipeSettings.overlaid(on: userSettings)
        var adjusted = measurement
        if override.viscosityMillipascalSeconds == nil {
            adjusted.sampleProperties.viscosityMillipascalSeconds = nil
            adjusted.zeta?.dispersantViscosityCentipoise = nil
        }
        if override.dielectricConstant == nil {
            adjusted.sampleProperties.dielectricConstant = nil
            adjusted.zeta?.dispersantDielectricConstant = nil
        }
        return adjusted
    }

    private static func outcome(
        of analysis: RecipeAnalysis,
        recipe: AnalysisRecipe,
        on input: RecipeInput,
        stepIndex: Int,
        runID: UUID,
        ranAt: Date
    ) -> RecipeStepOutcome {
        let measurement = input.measurement
        if let reason = skipReason(analysis, measurement) { return .skipped(reason) }
        // The recipe's values win; empty fields fall back to what the user entered,
        // then to the file. Water's reference values join only through the resolver,
        // so a recipe that names another dispersant never gets water's viscosity.
        let adjusted = Self.measurementForResolution(measurement, recipeSettings: recipe.settings, userSettings: input.userSettings)
        let override = recipe.settings.overlaid(on: input.userSettings)
        let effective = SampleSettingsResolver.effective(adjusted, override: override)
        let carried = override.overlaid(on: adjusted.storedProperties)
        let analyzer = analysis.analyzer
        let analysisSettings = SampleSettingsResolver.analysisSettings(effective)
        do {
            var result = try Workspace.reanalysis(
                of: adjusted,
                properties: effective,
                carrying: carried,
                entered: override,
                using: analyzer
            )
            result.reanalysis?.recipe = RecipeProvenance(
                recipe: recipe,
                stepIndex: stepIndex,
                settingsFingerprint: analyzer.relevantFingerprint(for: override, settings: analysisSettings),
                runID: runID,
                ranAt: ranAt
            )
            return .produced(result)
        } catch {
            if let reason = skipReason(for: error) { return .skipped(reason) }
            return .failed((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }

    /// Why `analysis` does not apply to `measurement`, judged before running it.
    static func skipReason(_ analysis: RecipeAnalysis, _ measurement: DLSMeasurement) -> String? {
        switch (analysis, measurement.kind) {
        case (.zeta, .zeta), (.cumulants, .size), (.contin, .size), (.mie, .size): break
        case (.zeta, _): return "Not a zeta record."
        default: return "Not a size record."
        }
        switch analysis {
        case .cumulants, .contin:
            if measurement.origin.isAverage { return "Averages are not fitted." }
            guard let correlogram = measurement.correlogram, !correlogram.values.isEmpty else {
                return "No correlogram to fit."
            }
            if !correlogram.isValidated { return "The correlogram's units are not verified." }
        case .mie:
            guard let intensity = measurement.distribution?.intensityPercent, intensity.contains(where: { $0 > 0 }) else {
                return "No intensity distribution to convert."
            }
        case .zeta:
            if measurement.zeta?.mobility == nil { return "No mobility stored." }
        }
        return nil
    }

    /// Errors that mean the record lacks the data a step reads, which count as
    /// skipped; anything else (a missing setting, a failed fit) is a failure.
    private static func skipReason(for error: Error) -> String? {
        switch error {
        case CumulantsAnalyzerError.noCorrelogram, ContinAnalysisError.noCorrelogram: "No correlogram to fit."
        case CumulantsAnalyzerError.average, ContinAnalysisError.average: "Averages are not fitted."
        case CumulantsAnalyzerError.unverifiedCorrelogram, ContinAnalysisError.unverifiedCorrelogram:
            "The correlogram's units are not verified."
        case MieConversionAnalyzerError.noIntensityDistribution: "No intensity distribution to convert."
        default: nil
        }
    }

    // MARK: Checking before a run

    /// What a run is expected to do, from the records and settings alone, without
    /// fitting anything. A step that reads the previous step's record is judged as
    /// though that step succeeded.
    public struct Check: Sendable, Hashable {
        public struct Step: Sendable, Hashable {
            public var step: RecipeStep
            /// Records the step is expected to run on.
            public var ready: Int
            /// Records it does not apply to, by reason.
            public var skipped: [String: Int]
            /// Records missing a setting the step needs, by setting.
            public var missing: [SampleSetting: Int]
        }

        public var steps: [Step]
        public var problems: [String]

        /// Whether any step would run on at least one record.
        public var canRun: Bool { problems.isEmpty && steps.contains { $0.ready > 0 } }
    }

    public static func check(_ recipe: AnalysisRecipe, on inputs: [RecipeInput]) -> Check {
        var steps = recipe.steps.map { Check.Step(step: $0, ready: 0, skipped: [:], missing: [:]) }
        var problems = recipe.problems
        for input in inputs {
            var previousReady = false
            var previous: RecipeAnalysis?
            for (index, step) in recipe.steps.enumerated() {
                let measurement = input.measurement
                // A previous step's record carries these same values as its stored ones.
                let adjusted = Self.measurementForResolution(measurement, recipeSettings: recipe.settings, userSettings: input.userSettings)
                let override = recipe.settings.overlaid(on: input.userSettings)
                let properties = SampleSettingsResolver.effective(adjusted, override: override)
                var reason: String?
                if step.input == .previousStep {
                    if !previousReady { reason = "The previous step makes no record." }
                    // The previous step's record keeps the original's type and data,
                    // plus what that step adds: CONTIN adds an intensity distribution.
                    else if case .mie = step.analysis, case .contin = previous {
                        reason = nil
                    }
                    // A cumulants result drops the distribution it can't vouch for.
                    else if case .mie = step.analysis, case .cumulants = previous {
                        reason = "No intensity distribution to convert."
                    } else {
                        reason = skipReason(step.analysis, measurement)
                    }
                } else {
                    reason = skipReason(step.analysis, measurement)
                }
                if let reason {
                    steps[index].skipped[reason, default: 0] += 1
                    previousReady = false
                } else {
                    let missing = missingSettings(step.analysis, properties: properties, measurement: adjusted)
                    for setting in missing { steps[index].missing[setting, default: 0] += 1 }
                    var sizeRangeInvalid = false
                    if properties.minimumDiameterNanometers != nil || properties.maximumDiameterNanometers != nil,
                       let sizeProblem = SampleSettingsResolver.sizeRangeProblem(properties) {
                        if !problems.contains(sizeProblem) { problems.append(sizeProblem) }
                        if case .contin = step.analysis { sizeRangeInvalid = true }
                    }
                    let ready = missing.isEmpty && !sizeRangeInvalid
                    if ready { steps[index].ready += 1 }
                    previousReady = ready
                }
                previous = step.analysis
            }
        }
        return Check(steps: steps, problems: problems)
    }

    /// Settings `analysis` needs that `properties` lacks, mirroring each analyzer's
    /// own rules (cumulants may fall back to water when no other dispersant is named).
    static func missingSettings(_ analysis: RecipeAnalysis, properties: SampleProperties, measurement: DLSMeasurement) -> [SampleSetting] {
        switch analysis {
        case .cumulants:
            // Mirrors CumulantsAnalyzer: water's viscosity exists only for 0–100 °C,
            // and an unknown temperature means 25 °C.
            let mayAssumeWater = properties.dispersantName == nil || SampleSettingsResolver.isWater(properties.dispersantName)
            let temperature = properties.temperatureCelsius ?? measurement.temperatureCelsius ?? 25
            var missing: [SampleSetting] = []
            if properties.viscosityMillipascalSeconds == nil,
               !mayAssumeWater || SampleSettingsResolver.water(at: temperature) == nil {
                missing.append(.viscosity)
            }
            if properties.dispersantRefractiveIndex == nil, !mayAssumeWater { missing.append(.dispersantRefractiveIndex) }
            return missing
        case .contin:
            return SampleSettingsResolver.missingContinInputs(properties)
        case .mie:
            return SampleSettingsResolver.missingMieInputs(properties)
        case .zeta:
            // Mirrors ZetaAnalyzer.convert: water's 25 °C values only for a
            // non-average record at 25 °C whose dispersant is water or unnamed.
            let temperature = properties.temperatureCelsius ?? measurement.temperatureCelsius ?? 25
            let dispersant = properties.dispersantName ?? measurement.sampleProperties.dispersantName
            let mayAssumeWater = abs(temperature - 25) <= 0.05 && !measurement.origin.isAverage
                && (dispersant == nil || SampleSettingsResolver.isWater(dispersant))
            var missing: [SampleSetting] = []
            if !mayAssumeWater {
                if properties.viscosityMillipascalSeconds == nil, measurement.zeta?.dispersantViscosityCentipoise == nil {
                    missing.append(.viscosity)
                }
                if properties.dielectricConstant == nil, measurement.zeta?.dispersantDielectricConstant == nil {
                    missing.append(.dielectricConstant)
                }
            }
            if (properties.zetaModel ?? .smoluchowski).needsKappaA {
                if properties.ionicStrengthMolesPerLiter == nil { missing.append(.ionicStrength) }
                if properties.particleRadiusNanometers == nil, measurement.size?.zAverageNanometers == nil {
                    missing.append(.particleRadius)
                }
            }
            return missing
        }
    }
}

public enum RecipeRunError: Error, LocalizedError, Equatable {
    case invalidRecipe(String)

    public var errorDescription: String? {
        switch self {
        case .invalidRecipe(let problem): problem
        }
    }
}

extension Workspace {
    /// The records `ids` with their Sample Settings, in workspace order, ready for
    /// `RecipeRunner`.
    public func recipeInputs(for ids: some Sequence<DLSMeasurement.ID>) -> [RecipeInput] {
        measurements(ids).map { RecipeInput(measurement: $0, userSettings: sampleSettings(for: $0.id)) }
    }

    /// Runs `recipe` on `ids` and appends every record it made. The originals stay
    /// as they were. Returns the run, so the caller can report what was skipped.
    @discardableResult
    public mutating func applyRecipe(_ recipe: AnalysisRecipe, to ids: some Sequence<DLSMeasurement.ID>) throws -> RecipeRun {
        let run = try RecipeRunner.run(recipe, on: recipeInputs(for: ids))
        add(run.results)
        return run
    }
}
