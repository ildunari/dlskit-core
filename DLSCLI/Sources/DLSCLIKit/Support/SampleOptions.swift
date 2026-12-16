import ArgumentParser
import DLSAnalysis
import DLSWorkspace
import Foundation

// Sample settings from the command line. They play the role of the app's Sample
// Settings panel: each value given here is a workspace override over what the file
// stored (`Workspace.setSampleSettings`), and `SampleSettingsResolver` turns the
// result into the analyzers' inputs exactly as the app does. Nothing here has a
// default, so a value neither the file nor the command line gives stays missing,
// and the analyzer decides, as in the app, whether it may use water's.

/// Temperature, dispersant and optics, shared by every analysis command.
struct DispersantOptions: ParsableArguments {
    @Option(help: ArgumentHelp("Temperature in °C, used instead of the measured one.", valueName: "°C"))
    var temperature: Double?

    @Option(help: ArgumentHelp("Dispersant viscosity in mPa·s (the same number as cP).", valueName: "mPa·s"))
    var viscosity: Double?

    @Option(name: .customLong("dispersant-ri"), help: ArgumentHelp("Dispersant refractive index.", valueName: "n"))
    var dispersantRefractiveIndex: Double?

    @Option(name: .customLong("dispersant"), help: ArgumentHelp(
        "Dispersant name, used instead of the stored one. Only a pure-water name (\"Water\") lets DLSKit fill in water's reference values.",
        valueName: "name"
    ))
    var dispersantName: String?

    @Option(help: ArgumentHelp("Laser wavelength in nm (default: the stored value, else 633).", valueName: "nm"))
    var wavelength: Double?

    @Option(help: ArgumentHelp("Detector angle in degrees (default: the stored value, else 173).", valueName: "degrees"))
    var angle: Double?

    @Flag(help: "Fill a missing dispersant refractive index, viscosity and dielectric constant with water's values at the record's temperature, like the app's \"Use Water at T °C\" button. Never applied unless asked.")
    var useWater = false

    func validate() throws {
        try SampleOptionValidation.check(temperature, .temperature, "--temperature")
        try SampleOptionValidation.check(viscosity, .viscosity, "--viscosity")
        try SampleOptionValidation.check(dispersantRefractiveIndex, .dispersantRefractiveIndex, "--dispersant-ri")
        try SampleOptionValidation.check(wavelength, .wavelength, "--wavelength")
        try SampleOptionValidation.check(angle, .scatteringAngle, "--angle")
    }

    /// The override these options make, before `--use-water`.
    func apply(to properties: inout SampleProperties) {
        properties.temperatureCelsius = temperature ?? properties.temperatureCelsius
        properties.viscosityMillipascalSeconds = viscosity ?? properties.viscosityMillipascalSeconds
        properties.dispersantRefractiveIndex = dispersantRefractiveIndex ?? properties.dispersantRefractiveIndex
        properties.dispersantName = dispersantName ?? properties.dispersantName
        properties.wavelengthNanometers = wavelength ?? properties.wavelengthNanometers
        properties.scatteringAngleDegrees = angle ?? properties.scatteringAngleDegrees
    }
}

/// Material optics for Mie conversion.
struct MaterialOptions: ParsableArguments {
    @Option(name: .customLong("material-ri"), help: ArgumentHelp("Material (particle) refractive index, real part.", valueName: "n"))
    var materialRefractiveIndex: Double?

    @Option(name: .customLong("absorption"), help: ArgumentHelp("Material absorption, the imaginary part of its refractive index (0 for a clear material).", valueName: "k"))
    var materialAbsorption: Double?

    func validate() throws {
        try SampleOptionValidation.check(materialRefractiveIndex, .materialRefractiveIndex, "--material-ri")
        try SampleOptionValidation.check(materialAbsorption, .materialAbsorption, "--absorption")
    }

    func apply(to properties: inout SampleProperties) {
        properties.materialRefractiveIndex = materialRefractiveIndex ?? properties.materialRefractiveIndex
        properties.materialAbsorption = materialAbsorption ?? properties.materialAbsorption
    }
}

enum SampleOptionValidation {
    /// The app's own rule for the setting (`SampleSetting.problem(with:)`).
    static func check(_ value: Double?, _ setting: SampleSetting, _ option: String) throws {
        guard let value else { return }
        if let problem = setting.problem(with: value) {
            throw ValidationError("\(option) \(value): \(problem)")
        }
    }
}

/// The workspace with the command line's override applied to the selected records.
enum SampleOverrides {
    /// Which water properties a command needs when `--use-water` is set.
    struct WaterNeeds: OptionSet {
        let rawValue: Int
        static let refractiveIndex = WaterNeeds(rawValue: 1 << 0)
        static let viscosity = WaterNeeds(rawValue: 1 << 1)
        static let dielectric = WaterNeeds(rawValue: 1 << 2)

        static let size: WaterNeeds = [.refractiveIndex, .viscosity]
        static let mie: WaterNeeds = [.refractiveIndex]
        static let zeta: WaterNeeds = [.viscosity, .dielectric]
        static let diffusion: WaterNeeds = [.viscosity]
    }

    /// Whether `--use-water` applies to `measurement`. Unread, sequence, flow,
    /// `.other`, and wrong-kind records are left untouched so the command's own
    /// per-record skip/exclusion handling runs instead of aborting the batch.
    static func isWaterApplicable(_ measurement: DLSMeasurement, needs: WaterNeeds) -> Bool {
        guard measurement.flow == nil, measurement.sequenceMembers == nil else { return false }
        if needs.contains(.dielectric) {
            return measurement.kind == .zeta
        }
        return measurement.kind == .size
    }

    /// Applies `override` (and optional `--use-water`) to a single record in
    /// `workspace`. Mirrors the app's "Use Water at T °C" button
    /// (`SampleSettingsView.swift`): fills only missing properties needed by the
    /// command, skips RI on `.zeta`, allows `mie` without a temperature using
    /// `WaterProperties.refractiveIndex` (1.330), and sets `dispersantName = "Water"`
    /// when unnamed.
    static func apply(
        _ override: SampleProperties,
        useWater: Bool,
        waterNeeds: WaterNeeds,
        to id: DLSMeasurement.ID,
        in workspace: inout Workspace
    ) throws {
        guard let measurement = workspace[id: id] else { return }
        var settings = override
        if useWater, isWaterApplicable(measurement, needs: waterNeeds) {
            let effective = SampleSettingsResolver.effective(measurement, override: override)
            let isZeta = measurement.kind == .zeta
            let lacksIndex = !isZeta && waterNeeds.contains(.refractiveIndex) && effective.dispersantRefractiveIndex == nil
            let lacksViscosity = waterNeeds.contains(.viscosity) && effective.viscosityMillipascalSeconds == nil
            let lacksDielectric = isZeta && waterNeeds.contains(.dielectric) && effective.dielectricConstant == nil
            if lacksViscosity || lacksDielectric {
                guard let temperature = effective.temperatureCelsius else {
                    throw CLIError("\(measurement.source.record) (\(measurement.displayName)) has no temperature, so --use-water cannot pick water's values. Pass --temperature.")
                }
                guard let water = SampleSettingsResolver.waterEntry(at: temperature) else {
                    throw CLIError("\(measurement.source.record) is at \(temperature) °C, outside water's 0–100 °C tables, so --use-water has no values for it.")
                }
                if lacksIndex { settings.dispersantRefractiveIndex = water.dispersantRefractiveIndex }
                if lacksViscosity { settings.viscosityMillipascalSeconds = water.viscosityMillipascalSeconds }
                if lacksDielectric { settings.dielectricConstant = water.dielectricConstant }
                if effective.dispersantName == nil { settings.dispersantName = "Water" }
            } else if lacksIndex {
                settings.dispersantRefractiveIndex = WaterProperties.refractiveIndex
                if effective.dispersantName == nil { settings.dispersantName = "Water" }
            }
        }
        workspace.setSampleSettings(settings, for: [id])
    }
}
