import ArgumentParser
import DLSAnalysis
import DLSWorkspace
import Foundation

// The command shapes follow SpectrumKit's `spectrumkit recipe` commands
// (Packages/SpectrumCLI/Sources/SpectrumCLIKit/Commands/Recipe*.swift).

/// `dlskit recipe`: saved analysis recipes, shared with the app.
struct RecipeCommand: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "recipe",
        abstract: "Save, inspect and run analysis recipes: sample settings plus analysis steps applied to many records.",
        discussion: """
        A recipe holds the sample settings to use (empty fields keep each record's own \
        value) and the analyses to run in order. Running it appends new re-analysis \
        records, exactly as the app's Run Recipe does; originals are never changed, \
        and every result carries the recipe it came from (reanalysis.recipe).

        Recipes live in the app's library (Recipes.json). --library or DLSKIT_RECIPES \
        points at another file. Anywhere a recipe is named, a path to a .json file \
        written by `dlskit recipe show` works too.

          dlskit recipe create "PS latex" --step cumulants --step contin --step mie:previous \\
              --material-ri 1.59 --absorption 0.01 --dispersant Water --dispersant-ri 1.330
          dlskit recipe check "PS latex" water.dts -f table
          dlskit recipe run "PS latex" water.dts --measured-only -f table
        """,
        subcommands: [
            RecipeListCommand.self,
            RecipeShowCommand.self,
            RecipeCreateCommand.self,
            RecipeCheckCommand.self,
            RecipeRunCommand.self,
            RecipeRemoveCommand.self,
        ]
    )
}

struct RecipeLibraryOptions: ParsableArguments {
    @Option(help: ArgumentHelp("The recipe library file (default: $DLSKIT_RECIPES, else the app's Recipes.json).", valueName: "path"))
    var library: String?

    func url(in context: CLIContext) -> URL {
        RecipeLibraryLocation.url(option: library, in: context)
    }
}

/// A step on the command line: `cumulants[:third][:log-linear]`,
/// `contin[:narrow|:protein]`, `mie[:previous][:parallel|:unpolarized]` or `zeta`.
struct RecipeStepArgument: ExpressibleByArgument {
    var step: RecipeStep

    init?(argument: String) {
        let parts = argument.lowercased().split(separator: ":").map(String.init)
        guard let name = parts.first else { return nil }
        let options = Set(parts.dropFirst())
        let input: RecipeStepInput = options.contains("previous") ? .previousStep : .measurement
        let known: Set<String>
        let analysis: RecipeAnalysis
        switch name {
        case "cumulants":
            known = ["third", "second", "log-linear", "nonlinear", "previous"]
            analysis = .cumulants(.init(order: options.contains("third") ? .third : .second, fit: options.contains("log-linear") ? .logLinear : .nonlinear))
        case "contin":
            known = ["narrow", "general", "protein", "previous"]
            let mode: ContinAnalyzer.Mode =
                options.contains("narrow") ? .multipleNarrowModes :
                options.contains("protein") ? .proteinAnalysis : .generalPurpose
            analysis = .contin(.init(mode: mode))
        case "mie":
            known = ["previous", "perpendicular", "parallel", "unpolarized"]
            let polarization: RecipeAnalysis.MieStep.Polarization =
                options.contains("parallel") ? .parallel : options.contains("unpolarized") ? .unpolarized : .perpendicular
            analysis = .mie(.init(polarization: polarization))
        case "zeta":
            known = ["previous"]
            analysis = .zeta
        default:
            return nil
        }
        guard options.isSubset(of: known) else { return nil }
        // Alternatives such as parallel and unpolarized can't both apply.
        let exclusive: [Set<String>] = [
            ["third", "second"],
            ["log-linear", "nonlinear"],
            ["narrow", "general", "protein"],
            ["perpendicular", "parallel", "unpolarized"],
        ]
        guard exclusive.allSatisfy({ $0.intersection(options).count <= 1 }) else { return nil }
        step = RecipeStep(analysis, input: input)
    }

    static var defaultCompletionKind: CompletionKind {
        .list(["cumulants", "cumulants:third", "contin", "contin:narrow", "contin:protein", "mie", "mie:previous", "zeta"])
    }
}

// MARK: - list

struct RecipeListCommand: ContextCommand {
    static let configuration = CommandConfiguration(commandName: "list", abstract: "List the saved recipes.")

    @OptionGroup var library: RecipeLibraryOptions
    @OptionGroup var output: OutputOptions

    func execute(in context: CLIContext) throws {
        let url = library.url(in: context)
        let file = try RecipeLibraryLocation.load(url)
        if !file.unreadable.isEmpty {
            context.warn("\(file.unreadable.count) recipe\(file.unreadable.count == 1 ? "" : "s") in \(url.path) need a newer dlskit and are left untouched.")
        }
        try output.emit(
            file.recipes,
            tables: [TextTable(
                header: ["Name", "Version", "Steps", "Fingerprint", "Id"],
                numericColumns: [1],
                rows: file.recipes.map { [$0.name, String($0.version), $0.steps.map(\.summary).joined(separator: "; "), $0.fingerprint, $0.id.uuidString] }
            )],
            in: context
        )
    }
}

// MARK: - show

struct RecipeShowCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "show",
        abstract: "Print one recipe: as JSON (a file `recipe run` reads back) or as a table of its settings and steps."
    )

    @Argument(help: ArgumentHelp("The recipe: a saved recipe's name or id, or a .json file.", valueName: "recipe"))
    var recipe: String
    @OptionGroup var library: RecipeLibraryOptions
    @OptionGroup var output: OutputOptions

    func execute(in context: CLIContext) throws {
        let recipe = try RecipeLibraryLocation.recipe(self.recipe, library: library.url(in: context), in: context)
        if output.format == .json {
            var data = try recipe.encoded()
            data.append(0x0A)
            try output.emit(data, in: context)
            return
        }
        var settings = recipe.changes(from: AnalysisRecipe(name: recipe.name, settings: SampleProperties(), steps: recipe.steps))
        if settings.isEmpty { settings = ["Every setting comes from each record."] }
        let tables = [
            TextTable(title: "\(recipe.name) v\(recipe.version) (\(recipe.fingerprint))", header: ["Step", "Analysis", "Reads"], numericColumns: [0], rows: recipe.steps.enumerated().map {
                [String($0.offset + 1), $0.element.analysis.title, $0.element.input == .previousStep ? "previous step's record" : "the record"]
            }),
            TextTable(header: ["Setting"], rows: settings.map { [$0.replacingOccurrences(of: "record's value → ", with: "")] }),
        ]
        try output.emit(recipe, tables: tables, in: context)
    }
}

// MARK: - create

struct RecipeCreateCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "create",
        abstract: "Save a new recipe from steps and sample settings.",
        discussion: """
        Steps run in the order given: cumulants[:third][:log-linear], \
        contin[:narrow|:protein], mie[:previous][:parallel|:unpolarized], zeta. \
        `:previous` makes a step read the record the step before it made, so \
        `--step contin --step mie:previous` converts the new CONTIN distribution.

        Sample settings left out keep each record's own value when the recipe runs. \
        Saving a recipe with the exact name of one already saved replaces it and raises \
        its version when its settings or steps changed; names that differ only in case \
        are refused.
        """
    )

    @Argument(help: "The recipe's name.")
    var name: String
    @Option(name: .customLong("step"), help: ArgumentHelp("An analysis step (repeatable, in order).", valueName: "step"))
    var steps: [RecipeStepArgument] = []
    @Option(help: "A note saved with the recipe.")
    var notes: String = ""
    @OptionGroup(title: "Sample settings") var dispersant: DispersantOptions
    @OptionGroup(title: "Material") var material: MaterialOptions
    @Option(name: .customLong("material-name"), help: ArgumentHelp("Material name saved with the recipe.", valueName: "name"))
    var materialName: String?
    @Option(name: .customLong("dielectric-constant"), help: ArgumentHelp("Relative permittivity εr of the dispersant.", valueName: "εr"))
    var dielectricConstant: Double?
    @Option(name: .customLong("zeta-model"), help: "Mobility-to-zeta model.")
    var zetaModel: ZetaModelArgument?
    @Option(name: .customLong("ionic-strength"), help: ArgumentHelp("Ionic strength in mM, for Henry models.", valueName: "mM"))
    var ionicStrength: Double?
    @Option(name: .customLong("particle-radius"), help: ArgumentHelp("Particle radius in nm, for Henry models.", valueName: "nm"))
    var particleRadius: Double?
    @Option(name: .customLong("min-size"), help: ArgumentHelp("Smallest CONTIN size in nm.", valueName: "nm"))
    var minimumSize: Double?
    @Option(name: .customLong("max-size"), help: ArgumentHelp("Largest CONTIN size in nm.", valueName: "nm"))
    var maximumSize: Double?
    @Option(name: .customLong("to-file"), help: ArgumentHelp("Write the recipe to this .json file instead of the library.", valueName: "path"))
    var toFile: String?
    @OptionGroup var library: RecipeLibraryOptions

    func validate() throws {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw ValidationError("Recipe name cannot be blank.")
        }
        if steps.isEmpty { throw ValidationError("Give at least one --step.") }
        if steps.first?.step.input == .previousStep {
            throw ValidationError("The first step has no previous step to analyse.")
        }
        if dispersant.useWater { throw ValidationError("--use-water applies when a recipe runs; enter the dispersant's values with --viscosity and --dispersant-ri instead.") }
        try SampleOptionValidation.check(dielectricConstant, .dielectricConstant, "--dielectric-constant")
        try SampleOptionValidation.check(ionicStrength, .ionicStrength, "--ionic-strength")
        try SampleOptionValidation.check(particleRadius, .particleRadius, "--particle-radius")
        try SampleOptionValidation.check(minimumSize, .minimumDiameter, "--min-size")
        try SampleOptionValidation.check(maximumSize, .maximumDiameter, "--max-size")
        let sizeRange = SampleProperties(minimumDiameterNanometers: minimumSize, maximumDiameterNanometers: maximumSize)
        if let problem = SampleSettingsResolver.sizeRangeProblem(sizeRange) {
            throw ValidationError(problem)
        }
    }

    func execute(in context: CLIContext) throws {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var settings = SampleProperties()
        dispersant.apply(to: &settings)
        material.apply(to: &settings)
        settings.materialName = materialName
        settings.dielectricConstant = dielectricConstant
        settings.zetaModel = zetaModel?.model
        settings.ionicStrengthMolesPerLiter = ionicStrength.map { $0 / SampleSetting.ionicStrength.displayScale }
        settings.particleRadiusNanometers = particleRadius
        settings.minimumDiameterNanometers = minimumSize
        settings.maximumDiameterNanometers = maximumSize
        var recipe = AnalysisRecipe(name: trimmedName, notes: notes, settings: settings, steps: steps.map(\.step))
        if let problem = recipe.problems.first { throw CLIError(problem) }
        if let toFile {
            var data = try recipe.encoded()
            data.append(0x0A)
            try FileWriting.write(data, to: context.url(for: toFile))
            return
        }
        let url = library.url(in: context)
        try RecipeLibraryLocation.modify(url) { file in
            let caseMatches = file.recipes.filter { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }
            let exactMatches = caseMatches.filter { $0.name == trimmedName }
            if exactMatches.count > 1 || caseMatches.count > 1 {
                throw RecipeLookupError.ambiguous(trimmedName, max(exactMatches.count, caseMatches.count))
            }
            if let conflict = caseMatches.first, conflict.name != trimmedName {
                throw CLIError("A recipe named \"\(conflict.name)\" already exists (names are compared ignoring case). Use that exact name to update it, or choose another name.")
            }
            if let existing = exactMatches.first {
                recipe.id = existing.id
                recipe.version = existing.version
            }
            file.save(recipe)
            recipe = file.recipes.first { $0.id == recipe.id } ?? recipe
        }
        context.note("saved \"\(recipe.name)\" v\(recipe.version) to \(url.path)")
    }
}

// MARK: - check

struct RecipeCheckCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "check",
        abstract: "Say what a recipe would do to each step's records, without fitting anything."
    )

    @Argument(help: ArgumentHelp("The recipe: a saved recipe's name or id, or a .json file.", valueName: "recipe"))
    var recipe: String
    @OptionGroup var input: InputOptions
    @OptionGroup var library: RecipeLibraryOptions
    @OptionGroup var output: OutputOptions

    struct Report: Encodable {
        struct Step: Encodable {
            var step: Int
            var analysis: String
            var ready: Int
            var skipped: [String: Int]
            var missing: [String: Int]
        }

        var recipe: String
        var fingerprint: String
        var problems: [String]
        var steps: [Step]
    }

    func execute(in context: CLIContext) throws {
        let recipe = try RecipeLibraryLocation.recipe(self.recipe, library: library.url(in: context), in: context)
        let loaded = try input.load(in: context)
        let check = RecipeRunner.check(recipe, on: loaded.selected.map { RecipeInput(measurement: $0) })
        let report = Report(
            recipe: recipe.name,
            fingerprint: recipe.fingerprint,
            problems: check.problems,
            steps: check.steps.enumerated().map { index, step in
                Report.Step(
                    step: index + 1,
                    analysis: step.step.summary,
                    ready: step.ready,
                    skipped: step.skipped,
                    missing: Dictionary(uniqueKeysWithValues: step.missing.map { ($0.key.longName, $0.value) })
                )
            }
        )
        let rows = report.steps.map { step -> [String] in
            [
                String(step.step), step.analysis, String(step.ready),
                step.skipped.sorted { $0.key < $1.key }.map { "\($0.value): \($0.key)" }.joined(separator: "; "),
                step.missing.sorted { $0.key < $1.key }.map { "\($0.value) lack \($0.key)" }.joined(separator: "; "),
            ]
        }
        for problem in check.problems { context.warn(problem) }
        try output.emit(report, tables: [TextTable(header: ["Step", "Analysis", "Ready", "Skipped", "Missing"], numericColumns: [0, 2], rows: rows)], in: context)
    }
}

// MARK: - run

struct RecipeRunCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "run",
        abstract: "Run a recipe on the selected records and print the new records.",
        discussion: """
        Every step of the recipe runs on every selected record it applies to (a zeta \
        step skips size records, fits skip vendor averages) and appends a new record \
        marked with the recipe. One record's failure does not stop the others; failures \
        are listed on standard error. The recipe's settings win over the file's \
        values; empty fields keep each record's own.
        """
    )

    @Argument(help: ArgumentHelp("The recipe: a saved recipe's name or id, or a .json file.", valueName: "recipe"))
    var recipe: String
    @OptionGroup var input: InputOptions
    @OptionGroup var library: RecipeLibraryOptions
    @OptionGroup var analysis: AnalysisOutputOptions
    @OptionGroup var output: OutputOptions

    func execute(in context: CLIContext) throws {
        let recipe = try RecipeLibraryLocation.recipe(self.recipe, library: library.url(in: context), in: context)
        let loaded = try input.load(in: context)
        let run = try RecipeRunner.run(recipe, on: loaded.selected.map { RecipeInput(measurement: $0) })
        var failures: [String] = []
        for (index, summary) in run.stepSummaries.enumerated() {
            for failure in summary.failed {
                failures.append("step \(index + 1) (\(summary.step.analysis.title)) failed on \(failure.count) record\(failure.count == 1 ? "" : "s"): \(failure.reason)")
            }
        }
        if run.results.isEmpty || (analysis.strict && !failures.isEmpty) {
            throw CLIError(failures.isEmpty ? "\(recipe.name) made no records: no step applies to the selected records." : failures.joined(separator: "\n"))
        }
        for failure in failures { context.warn(failure) }
        let f = output.format
        // Every result, chained ones included, labelled by the input record it came from.
        var sourceOf: [DLSMeasurement.ID: DLSMeasurement.ID] = [:]
        for item in run.items {
            for outcome in item.steps { if let record = outcome.record { sourceOf[record.id] = item.measurementID } }
        }
        let rows = run.results.map { r -> [String] in
            let original = sourceOf[r.id].flatMap { id in loaded.all.first { $0.id == id } }
            let step = (r.reanalysis?.recipe?.stepIndex ?? 0) + 1
            return [
                original.map { "\(RecordText.label($0, among: loaded.all)), step \(step)" } ?? "step \(step)",
                r.sampleName,
                r.reanalysis?.method ?? "",
                Cell.value(r.temperatureCelsius, digits: 1, format: f),
                Cell.value(r.size?.zAverageNanometers, digits: 2, format: f),
                Cell.value(r.size?.polydispersityIndex, digits: 3, format: f),
                r.size?.intensityPeaks.first.map { Cell.value($0.meanNanometers, digits: 1, format: f) } ?? "",
                Cell.value(r.zeta?.zetaPotentialMillivolts, digits: 2, format: f),
            ]
        }
        let records = analysis.withOriginals ? loaded.all + run.results : run.results
        try output.emit(
            RecordsDocument(records: records),
            tables: [TextTable(
                title: "\(recipe.name) v\(recipe.version)",
                header: ["Record", "Sample", "Analysis", "T (°C)", "Z-Ave (d.nm)", "PdI", "Peak 1 (d.nm)", "ZP (mV)"],
                numericColumns: [3, 4, 5, 6, 7],
                rows: rows
            )],
            in: context
        )
    }
}

// MARK: - remove

struct RecipeRemoveCommand: ContextCommand {
    static let configuration = CommandConfiguration(commandName: "remove", abstract: "Delete a saved recipe from the library.")

    @Argument(help: ArgumentHelp("The saved recipe's name or id.", valueName: "recipe"))
    var recipe: String
    @OptionGroup var library: RecipeLibraryOptions

    func execute(in context: CLIContext) throws {
        let url = library.url(in: context)
        var removed = ""
        try RecipeLibraryLocation.modify(url) { file in
            let match = try file.recipe(named: recipe)
            file.recipes.removeAll { $0.id == match.id }
            removed = match.name
        }
        context.note("removed \"\(removed)\" from \(url.path)")
    }
}
