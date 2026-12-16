import ArgumentParser
import DLSAnalysis
import DLSWorkspace
import Foundation

/// The record a re-analysis came from, for "stored" columns next to the new values.
private func original(of result: DLSMeasurement, in workspace: Workspace) -> DLSMeasurement? {
    result.reanalysis?.originalID.flatMap { workspace[id: $0] }
}

// MARK: - cumulants

enum CumulantsOrderArgument: String, ExpressibleByArgument, CaseIterable {
    case second, third

    var order: CumulantsOrder { self == .second ? .second : .third }
}

enum CumulantsFitArgument: String, ExpressibleByArgument, CaseIterable {
    case nonlinear
    case logLinear = "log-linear"

    var method: CumulantsFitMethod { self == .nonlinear ? .nonlinear : .logarithmic }
}

/// `dlskit cumulants`: Z-average, PdI and intercept refitted from the correlogram.
struct CumulantsCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "cumulants",
        abstract: "Refit Z-average, PdI and intercept from each record's correlogram (ISO 22412 cumulants).",
        discussion: """
        Runs the app's CumulantsAnalyzer on each selected record and prints the new \
        records (the originals are unchanged; each result names its original in \
        reanalysis.originalID). The fit is g2 − 1 = β exp(−2Γτ + μ2τ² …) over the \
        channels down to 10% of the intercept; PdI = μ2/Γ². The intercept is √β, on \
        the scale of the Zetasizer's stored "Intercept".

        Inputs come from the options, then the file. Water's viscosity and refractive \
        index 1.330 stand in only when nothing names another dispersant, exactly as in \
        the app, and the record's comment says what was assumed. Averages are skipped: \
        their curve belongs to one source record.

          dlskit cumulants water.dts -f table
          dlskit cumulants export.txt --viscosity 0.8872 --dispersant-ri 1.330 --order third
        """
    )

    @OptionGroup var input: InputOptions
    @Option(help: "Cumulant order.")
    var order: CumulantsOrderArgument = .second
    @Option(help: "Fit in g2 − 1 (nonlinear) or in ln g1 (log-linear).")
    var fit: CumulantsFitArgument = .nonlinear
    @OptionGroup(title: "Sample settings") var dispersant: DispersantOptions
    @OptionGroup var analysis: AnalysisOutputOptions
    @OptionGroup var output: OutputOptions

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        var override = SampleProperties()
        dispersant.apply(to: &override)
        var options = CumulantsOptions()
        options.order = order.order
        options.method = fit.method
        // CumulantsAnalyzer.reanalyze stores Z-average, PdI and intercept, not
        // bootstrap uncertainty, so skip the 200 bootstrap resamples per record.
        options.bootstrapReplicates = 0
        let run = try AnalysisRunner.run(
            CumulantsAnalyzer(options: options), loaded: loaded, override: override,
            useWater: dispersant.useWater, waterNeeds: .size, strict: analysis.strict, in: context
        )
        let f = output.format
        let rows = run.results.map { r -> [String] in
            let o = original(of: r, in: run.workspace)
            return [
                o.flatMap { loaded.index(of: $0.id) }.map(String.init) ?? "",
                o.map { RecordText.label($0, among: loaded.all) } ?? r.source.record,
                r.sampleName,
                Cell.value(r.temperatureCelsius, digits: 1, format: f),
                Cell.value(r.size?.zAverageNanometers, digits: 2, format: f),
                Cell.value(r.size?.polydispersityIndex, digits: 3, format: f),
                Cell.value(r.size?.intercept, digits: 3, format: f),
                Cell.value(o?.size?.zAverageNanometers, digits: 2, format: f),
                Cell.value(o?.size?.polydispersityIndex, digits: 3, format: f),
                Cell.value(o?.size?.intercept, digits: 3, format: f),
            ]
        }
        try output.emit(
            RecordsDocument(records: AnalysisRunner.output(run, loaded: loaded, options: analysis)),
            tables: [TextTable(
                header: ["#", "Record", "Sample", "T (°C)", "Z-Ave (d.nm)", "PdI", "Intercept", "Stored Z-Ave", "Stored PdI", "Stored intercept"],
                numericColumns: [0, 3, 4, 5, 6, 7, 8, 9],
                rows: rows
            )],
            in: context
        )
    }
}

// MARK: - contin

enum ContinPresetArgument: String, ExpressibleByArgument, CaseIterable {
    case generalPurpose = "general-purpose"
    case narrowModes = "narrow-modes"
    case protein

    var mode: ContinAnalyzer.Mode {
        switch self {
        case .generalPurpose: .generalPurpose
        case .narrowModes: .multipleNarrowModes
        case .protein: .proteinAnalysis
        }
    }

    init(_ mode: ContinAnalyzer.Mode) {
        switch mode {
        case .generalPurpose: self = .generalPurpose
        case .multipleNarrowModes: self = .narrowModes
        case .proteinAnalysis: self = .protein
        }
    }
}

/// `dlskit contin`: the CONTIN-style intensity size distribution.
struct ContinCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "contin",
        abstract: "Fit an intensity size distribution and its peaks to each record's correlogram (CONTIN-style).",
        discussion: """
        Runs the app's ContinAnalyzer: a regularized non-negative fit of g2 − 1 with a \
        diameter kernel. general-purpose chooses the regularization by generalized \
        cross-validation; narrow-modes uses 0.05 times that, for well separated narrow \
        peaks; protein fits 300 size classes and picks the L-curve corner over 20 \
        trials (docs/protein.md). These are Malvern's names; the mapping is DLSKit's \
        own inference (docs/size-inversion.md). The new record carries the intensity \
        distribution and up to three peaks; Z-average, PdI and intercept stay the \
        stored values.

        The fit needs the temperature, the dispersant viscosity and its refractive \
        index. The file's values are used, and water's reference viscosity when the \
        stored dispersant is pure water; otherwise pass --viscosity and \
        --dispersant-ri (or --use-water). Nothing else is assumed.

          dlskit contin water.dts --record REC1 -f table
          dlskit contin export.txt --preset narrow-modes --min-size 1 --max-size 5000 --viscosity 0.8872 --dispersant-ri 1.33
          dlskit contin export.txt --preset protein -f table
        """
    )

    @OptionGroup var input: InputOptions
    @Option(help: "Regularization: cross-validated (general-purpose), 0.05 times that (narrow-modes), or L-curve over 300 bins (protein).")
    var preset: ContinPresetArgument = .generalPurpose
    @Option(name: .customLong("min-size"), help: ArgumentHelp("Smallest diameter of the size grid in nm (default 0.3).", valueName: "nm"))
    var minimumSize: Double?
    @Option(name: .customLong("max-size"), help: ArgumentHelp("Largest diameter of the size grid in nm (default 10000).", valueName: "nm"))
    var maximumSize: Double?
    @OptionGroup(title: "Sample settings") var dispersant: DispersantOptions
    @OptionGroup var analysis: AnalysisOutputOptions
    @OptionGroup var output: OutputOptions

    func validate() throws {
        try SampleOptionValidation.check(minimumSize, .minimumDiameter, "--min-size")
        try SampleOptionValidation.check(maximumSize, .maximumDiameter, "--max-size")
        if let problem = SampleSettingsResolver.sizeRangeProblem(sizeRange) { throw ValidationError(problem) }
    }

    private var sizeRange: SampleProperties {
        SampleProperties(minimumDiameterNanometers: minimumSize, maximumDiameterNanometers: maximumSize)
    }

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        var override = sizeRange
        dispersant.apply(to: &override)
        let run = try AnalysisRunner.run(
            ContinAnalyzer(mode: preset.mode), loaded: loaded, override: override,
            useWater: dispersant.useWater, waterNeeds: .size, strict: analysis.strict, in: context
        )
        let f = output.format
        let rows = run.results.map { r -> [String] in
            let o = original(of: r, in: run.workspace)
            let peaks = r.size?.intensityPeaks ?? []
            var row = [
                o.flatMap { loaded.index(of: $0.id) }.map(String.init) ?? "",
                o.map { RecordText.label($0, among: loaded.all) } ?? r.source.record,
                r.sampleName,
                Cell.value(r.size?.zAverageNanometers, digits: 2, format: f),
            ]
            for n in 0..<3 {
                let peak = peaks.indices.contains(n) ? peaks[n] : nil
                row += [
                    Cell.value(peak?.meanNanometers, digits: 2, format: f),
                    Cell.value(peak?.areaPercent, digits: 1, format: f),
                    Cell.value(peak?.widthNanometers, digits: 2, format: f),
                ]
            }
            return row
        }
        try output.emit(
            RecordsDocument(records: AnalysisRunner.output(run, loaded: loaded, options: analysis)),
            tables: [TextTable(
                header: ["#", "Record", "Sample", "Stored Z-Ave (d.nm)",
                         "Peak 1 (d.nm)", "Area 1 (%)", "Width 1 (d.nm)",
                         "Peak 2 (d.nm)", "Area 2 (%)", "Width 2 (d.nm)",
                         "Peak 3 (d.nm)", "Area 3 (%)", "Width 3 (d.nm)"],
                numericColumns: Set([0] + Array(3...12)),
                rows: rows
            )],
            in: context
        )
    }
}

// MARK: - mie

enum PolarizationArgument: String, ExpressibleByArgument, CaseIterable {
    case perpendicular, parallel, unpolarized

    var polarization: MiePolarization {
        switch self {
        case .perpendicular: .perpendicular
        case .parallel: .parallel
        case .unpolarized: .unpolarized
        }
    }
}

/// `dlskit mie`: volume and number distributions from the intensity distribution.
struct MieCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "mie",
        abstract: "Convert each record's intensity distribution to volume and number with Mie theory.",
        discussion: """
        Runs the app's MieConversionAnalyzer: the intensity in each size bin is divided \
        by the scattering of one homogeneous sphere of that size at the detector angle. \
        It needs the material refractive index and absorption and the dispersant \
        refractive index; none has a default, because a guessed value changes every \
        volume and number value. The file's stored values are used when it has them. \
        Wavelength and angle come from the file, else 633 nm and 173°.

        The input can be a record with a stored intensity distribution, or the output \
        of `dlskit contin`:

          dlskit mie latex.dts --material-ri 1.59 --absorption 0.001 --dispersant-ri 1.33 -f table
          dlskit contin export.txt --use-water | dlskit mie - --material-ri 1.59 --absorption 0 --dispersant-ri 1.33
        """
    )

    @OptionGroup var input: InputOptions
    @OptionGroup(title: "Material") var material: MaterialOptions
    @Option(help: "Polarization relative to the scattering plane; perpendicular is a vertically polarized laser with a horizontal detection plane.")
    var polarization: PolarizationArgument = .perpendicular
    @OptionGroup(title: "Sample settings") var dispersant: DispersantOptions
    @OptionGroup var analysis: AnalysisOutputOptions
    @OptionGroup var output: OutputOptions

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        var override = SampleProperties()
        dispersant.apply(to: &override)
        material.apply(to: &override)
        let run = try AnalysisRunner.run(
            MieConversionAnalyzer(polarization: polarization.polarization), loaded: loaded, override: override,
            useWater: dispersant.useWater, waterNeeds: .mie, strict: analysis.strict, in: context
        )
        let f = output.format
        /// The diameter of the tallest bin.
        func mode(_ d: SizeDistribution?, _ w: DistributionWeighting) -> Double? {
            guard let d, let values = d.values(w), let top = values.indices.max(by: { values[$0] < values[$1] }),
                  d.diametersNanometers.indices.contains(top) else { return nil }
            return d.diametersNanometers[top]
        }
        let rows = run.results.map { r -> [String] in
            let o = original(of: r, in: run.workspace)
            return [
                o.flatMap { loaded.index(of: $0.id) }.map(String.init) ?? "",
                o.map { RecordText.label($0, among: loaded.all) } ?? r.source.record,
                r.sampleName,
                String(r.distribution?.diametersNanometers.count ?? 0),
                Cell.value(mode(r.distribution, .intensity), digits: 2, format: f),
                Cell.value(mode(r.distribution, .volume), digits: 2, format: f),
                Cell.value(mode(r.distribution, .number), digits: 2, format: f),
            ]
        }
        try output.emit(
            RecordsDocument(records: AnalysisRunner.output(run, loaded: loaded, options: analysis)),
            tables: [TextTable(
                header: ["#", "Record", "Sample", "Bins", "Intensity mode (d.nm)", "Volume mode (d.nm)", "Number mode (d.nm)"],
                numericColumns: [0, 3, 4, 5, 6],
                rows: rows
            )],
            in: context
        )
    }
}

// MARK: - zeta

enum ZetaModelArgument: String, ExpressibleByArgument, CaseIterable {
    case smoluchowski, huckel, henry
    case henryExact = "henry-exact"

    var model: ZetaPotentialModel {
        switch self {
        case .smoluchowski: .smoluchowski
        case .huckel: .huckel
        case .henry: .henryOhshima
        case .henryExact: .henryNumerical
        }
    }
}

/// `dlskit zeta`: zeta potential recalculated from the stored mobility.
struct ZetaCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "zeta",
        abstract: "Recalculate zeta potential from each record's stored electrophoretic mobility.",
        discussion: """
        Runs the app's ZetaAnalyzer: ζ = 3ημ / (2ε f(κa)) with f(κa) = 1.5 \
        (smoluchowski, Malvern's aqueous default), 1 (huckel), Ohshima's approximation \
        of Henry's function (henry) or the exact function (henry-exact). Henry models \
        need --ionic-strength (mM) and a particle radius (--particle-radius, or half \
        the record's Z-average).

        Viscosity and dielectric constant come from the options, then the record. \
        Malvern's water values (0.8872 cP, εr 78.5) are used only at 25 °C, for a \
        record that is not an average and whose dispersant is not named as something \
        else; otherwise a missing value is an error.

          dlskit zeta zeta_export.txt -f table
          dlskit zeta zeta_export.txt --model henry --ionic-strength 1 --particle-radius 50
          dlskit zeta zeta_export.txt --temperature 22 --viscosity 0.9544 --dielectric-constant 79.4
        """
    )

    @OptionGroup var input: InputOptions
    @Option(help: "smoluchowski (the default), huckel, henry (Ohshima) or henry-exact.")
    var model: ZetaModelArgument?
    @Option(name: .customLong("dielectric-constant"), help: ArgumentHelp("Relative permittivity εr of the dispersant.", valueName: "εr"))
    var dielectricConstant: Double?
    @Option(name: .customLong("ionic-strength"), help: ArgumentHelp("Ionic strength in mM, for Henry models.", valueName: "mM"))
    var ionicStrength: Double?
    @Option(name: .customLong("particle-radius"), help: ArgumentHelp("Particle radius in nm, for Henry models (default: half the Z-average).", valueName: "nm"))
    var particleRadius: Double?
    @OptionGroup(title: "Sample settings") var dispersant: DispersantOptions
    @OptionGroup var analysis: AnalysisOutputOptions
    @OptionGroup var output: OutputOptions

    func validate() throws {
        try SampleOptionValidation.check(dielectricConstant, .dielectricConstant, "--dielectric-constant")
        try SampleOptionValidation.check(ionicStrength, .ionicStrength, "--ionic-strength")
        try SampleOptionValidation.check(particleRadius, .particleRadius, "--particle-radius")
    }

    func execute(in context: CLIContext) throws {
        let loaded = try input.load(in: context)
        var override = SampleProperties(
            dielectricConstant: dielectricConstant,
            zetaModel: model?.model,
            // Typed in mM like the app's field, stored in mol/L.
            ionicStrengthMolesPerLiter: ionicStrength.map { $0 / SampleSetting.ionicStrength.displayScale },
            particleRadiusNanometers: particleRadius
        )
        dispersant.apply(to: &override)
        let run = try AnalysisRunner.run(
            ZetaAnalyzer(), loaded: loaded, override: override,
            useWater: dispersant.useWater, waterNeeds: .zeta, strict: analysis.strict, in: context
        )
        let f = output.format
        let rows = run.results.map { r -> [String] in
            let o = original(of: r, in: run.workspace)
            let conversion = r.zeta?.conversion
            return [
                o.flatMap { loaded.index(of: $0.id) }.map(String.init) ?? "",
                o.map { RecordText.label($0, among: loaded.all) } ?? r.source.record,
                r.sampleName,
                Cell.value(conversion?.temperatureCelsius, digits: 1, format: f),
                Cell.value(r.zeta?.mobility, digits: 4, format: f),
                Cell.value(o?.zeta?.zetaPotentialMillivolts, digits: 2, format: f),
                Cell.value(r.zeta?.zetaPotentialMillivolts, digits: 2, format: f),
                conversion?.model.displayName ?? "",
                Cell.value(conversion?.henryFactor, digits: 4, format: f),
                Cell.value(conversion?.viscosityCentipoise, digits: 4, format: f),
                Cell.value(conversion?.dielectricConstant, digits: 2, format: f),
            ]
        }
        try output.emit(
            RecordsDocument(records: AnalysisRunner.output(run, loaded: loaded, options: analysis)),
            tables: [TextTable(
                header: ["#", "Record", "Sample", "T (°C)", "Mobility (µmcm/Vs)", "Stored ZP (mV)", "ZP (mV)", "Model", "f(κa)", "Viscosity (cP)", "εr"],
                numericColumns: [0, 3, 4, 5, 6, 8, 9, 10],
                rows: rows
            )],
            in: context
        )
    }
}
