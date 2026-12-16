import DLSParser
import Foundation

/// Reads ZS XPLORER `.zmes` files (a SQLite database per file, `ZMESFile`) into
/// size and zeta measurements. Values are the instrument's stored results; nothing
/// is refitted. Parameter names are ZS XPLORER 4.1's; docs/zmes-format.md lists them.
public struct ZMESImporter: MeasurementImporter {
    public init() {}

    public func canImport(_ data: Data, fileName: String) -> Bool {
        ZMESFile.isZMES(data)
    }

    public func measurements(from data: Data, fileName: String) throws -> [DLSMeasurement] {
        try ZMESFile(data: data).records.map { Self.measurement($0, fileName: fileName) }
    }

    static let sizeAnalysis = ["Size Analysis Result", "Size Analysis Result"]
    static let cumulants = sizeAnalysis + ["Cumulants Result", "Cumulants Result"]
    static let zetaAnalysis = ["Zeta Analysis Result", "Zeta Analysis Result"]
    static let instrument = ["Actual Instrument Settings", "Actual Instrument Settings"]
    static let sample = ["Sample Settings", "Sample Settings"]

    static func measurement(_ record: ZMESFile.Record, fileName: String) -> DLSMeasurement {
        func number(_ path: [String]) -> Double? { record.parameters.first { $0.path == path }?.values.first?.number }
        func numbers(_ path: [String]) -> [Double] {
            (record.parameters.first { $0.path == path }?.values ?? []).compactMap(\.number)
        }
        func text(_ path: [String]) -> String? {
            record.parameters.first { $0.path == path }?.values.first?.text.flatMap(nonEmpty)
        }
        func doubles(_ path: [String]) -> [Double]? { record.parameters.first { $0.path == path }?.values.first?.doubles }
        func flag(_ path: [String]) -> Bool { record.parameters.first { $0.path == path }?.values.first?.boolean ?? false }

        let type = text(["Measurement Type"]) ?? ""
        let kind: MeasurementKind = type.contains("SizeMeasurementResult") ? .size
            : type.contains("ZetaMeasurementResult") ? .zeta
            : .other(record.resultType.replacingOccurrences(of: " Measurement Result", with: ""))
        var warnings: [String] = []
        let undecoded = record.parameters.filter { parameter in
            parameter.values.contains { if case .undecodedBlob = $0 { return true } else { return false } }
        }
        if !undecoded.isEmpty {
            warnings.append("\(undecoded.count) stored arrays use an encoding DLSKit does not read; they were left out.")
        }
        let temperature = number(instrument + ["Temperature (°C)"])
        let dispersant = sample + ["Dispersant", "Dispersant Settings"]
        var measurement = DLSMeasurement(
            sampleName: text(sample + ["Sample Name"]) ?? "Record \(record.id)",
            kind: kind,
            source: MeasurementSource(fileName: fileName, record: "Record \(record.id)"),
            // ZS XPLORER writes UTC with a Z suffix, unlike the .dts wall clock.
            measuredAtLocal: text(["Measurement Start Date And Time"]).map(Self.toSecond),
            temperatureCelsius: temperature,
            sampleProperties: SampleProperties(
                materialName: text(sample + ["Material", "Material Settings", "Name"]),
                materialRefractiveIndex: number(sample + ["Material", "Material Settings", "Material RI"]),
                materialAbsorption: number(sample + ["Material", "Material Settings", "Material Absorption"]),
                dispersantName: text(dispersant + ["Name"]),
                dispersantRefractiveIndex: number(instrument + ["Dispersant RI"]),
                viscosityMillipascalSeconds: number(instrument + ["Dispersant Viscosity (cP)"]),
                dielectricConstant: dielectricConstant(record, dispersant: dispersant, temperature: temperature),
                wavelengthNanometers: number(instrument + ["Laser Wavelength (nm)"]),
                // ZS XPLORER computes q with the collection angle (174.964° on the test
                // files, against a nominal 173° detector), so refits use the same q.
                scatteringAngleDegrees: number(instrument + ["Scattering Collection Angle (°)"])
                    ?? number(instrument + ["Detector Angle (°)"])
            ),
            importWarnings: warnings,
            origin: flag(["Result Source", "Result Source", "Is Averaged Result"]) ? .average(of: []) : .imported
        )

        if kind == .size {
            func peaks(_ name: String) -> [SizeResults.Peak] {
                let base = sizeAnalysis + [name, "Size Peak"]
                let means = numbers(base + ["Mean"])
                let areas = numbers(base + ["Area"])
                let widths = numbers(base + ["Standard Deviation"])
                return means.indices.filter { means[$0] > 0 }.map {
                    SizeResults.Peak(meanNanometers: means[$0], areaPercent: areas[safe: $0], widthNanometers: widths[safe: $0])
                }
            }
            let size = SizeResults(
                zAverageNanometers: number(cumulants + ["Z-Average (nm)"]),
                polydispersityIndex: number(cumulants + ["Polydispersity Index (PI)"]),
                intercept: number(cumulants + ["Intercept"]),
                meanCountRateKilocountsPerSecond: number(
                    ["Size Data", "Size Data", "Summary Information", "Size Run Summary Information", "Mean Count Rate (kcps)"]),
                intensityPeaks: peaks("Particle Size Intensity Distribution Peaks ordered by area")
            )
            if size != SizeResults() { measurement.size = size }
            if let sizes = doubles(sizeAnalysis + ["Sizes"]), !sizes.isEmpty {
                func weighting(_ name: String) -> [Double]? {
                    guard let values = doubles(sizeAnalysis + [name]) else { return nil }
                    guard values.count == sizes.count else {
                        measurement.importWarnings.append("The \(name) has \(values.count) values for \(sizes.count) sizes, so it was left out.")
                        return nil
                    }
                    return values
                }
                measurement.distribution = SizeDistribution(
                    diametersNanometers: sizes,
                    intensityPercent: weighting("Particle Size Intensity Distribution"),
                    volumePercent: weighting("Particle Size Volume Distribution (%)"),
                    numberPercent: weighting("Particle Size Number Distribution")
                )
            }
            if let lags = doubles(sizeAnalysis + ["Times"]), let values = doubles(sizeAnalysis + ["g2-1 correlation coefficients"]) {
                if lags.count == values.count, let last = values.lastIndex(where: { $0 != 0 }) {
                    // The correlator array is padded with zeros past its last channel.
                    measurement.correlogram = Correlogram(
                        lagMicroseconds: Array(lags[...last]),
                        values: Array(values[...last]),
                        interpretation: ".zmes g2 − 1 against lag in µs (trailing zero channels dropped).",
                        // µs: the stored first cumulant (per µs) times 10⁶ equals D q² from
                        // the stored diffusion coefficient and optics (ZMESImporterTests).
                        isValidated: true
                    )
                } else if lags.count != values.count {
                    measurement.importWarnings.append("The correlogram has \(values.count) values for \(lags.count) lag times, so it was left out.")
                }
            }
        } else if kind == .zeta {
            let zetaPeaks = zetaAnalysis + ["Zeta Peaks", "Size Peak"]
            let means = numbers(zetaPeaks + ["Mean"])
            let areas = numbers(zetaPeaks + ["Area"])
            let widths = numbers(zetaPeaks + ["Standard Deviation"])
            var zeta = ZetaResults(
                zetaPotentialMillivolts: number(zetaAnalysis + ["Zeta Potential (mV)"]),
                mobility: number(zetaAnalysis + ["Mobility (µmcm/VS)"]),
                conductivityMilliSiemensPerCentimeter: number(zetaAnalysis + ["Conductivity (mS/cm)"]),
                dispersantViscosityCentipoise: measurement.sampleProperties.viscosityMillipascalSeconds,
                dispersantDielectricConstant: measurement.sampleProperties.dielectricConstant,
                zetaDeviationMillivolts: number(zetaAnalysis + ["Zeta Deviation (mV)"]),
                peaks: means.isEmpty ? nil : means.indices.map {
                    ZetaPeak(meanMillivolts: means[$0], areaPercent: areas[safe: $0], widthMillivolts: widths[safe: $0])
                }
            )
            if let potentials = doubles(zetaAnalysis + ["Zeta Potentials"]),
               let intensities = doubles(zetaAnalysis + ["Zeta Potential Distribution Intensities (kcps)"]),
               !potentials.isEmpty {
                if potentials.count == intensities.count {
                    let mobilities = doubles(zetaAnalysis + ["Mobility Distribution Values (µmcm/VS)"])
                    zeta.distribution = ZetaDistribution(
                        zetaPotentialsMillivolts: potentials,
                        intensities: intensities,
                        intensityUnit: "kcps",
                        mobilities: mobilities?.count == potentials.count ? mobilities : nil
                    )
                } else {
                    measurement.importWarnings.append("The zeta distribution has \(intensities.count) values for \(potentials.count) potentials, so it was left out.")
                }
            }
            if let times = doubles(zetaAnalysis + ["Times"]), let phases = doubles(zetaAnalysis + ["Phase Values (rad)"]),
               !times.isEmpty {
                if times.count == phases.count {
                    let voltages = doubles(zetaAnalysis + ["Voltage Values (V)"])
                    zeta.phasePlot = PhasePlot(
                        timesSeconds: times,
                        phasesRadians: phases,
                        voltages: voltages?.count == times.count ? voltages : nil,
                        interpretation: ".zmes phase plot: Times (s), Phase Values (rad), Voltage Values (V), as stored.",
                        isValidated: true
                    )
                } else {
                    measurement.importWarnings.append("The phase plot has \(phases.count) phases for \(times.count) times, so it was left out.")
                }
            }
            if zeta != ZetaResults() { measurement.zeta = zeta }
        }
        return measurement
    }

    /// The dispersant's dielectric constant at the measurement temperature, from the
    /// polynomial the file stores (coefficients keyed by power of °C). nil when the
    /// file stores no polynomial or no temperature.
    static func dielectricConstant(_ record: ZMESFile.Record, dispersant: [String], temperature: Double?) -> Double? {
        let base = dispersant + ["Dielectric Constant Polynomial Definition", "Polynomial", "Coefficients"]
        let coefficients = (record.parameters.first { $0.path == base + ["System Double"] }?.values ?? []).compactMap(\.number)
        guard let temperature, !coefficients.isEmpty else { return nil }
        let keys = record.parameters.first { $0.path == base + ["Dictionary Keys"] }?.values.first?.text?
            .split(separator: ",").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
        let powers = keys?.count == coefficients.count ? keys! : Array(coefficients.indices)
        return zip(powers, coefficients).reduce(0) { $0 + $1.1 * pow(temperature, Double($1.0)) }
    }

    /// "2026-02-25T08:33:17.2828726Z" → "2026-02-25T08:33:17Z", rounded to the second.
    static func toSecond(_ text: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // ISO8601DateFormatter reads at most milliseconds; ZS XPLORER writes 7 digits.
        var trimmed = text
        if let dot = text.firstIndex(of: "."), let zone = text[dot...].firstIndex(where: { $0 == "Z" || $0 == "+" || $0 == "-" }) {
            let fraction = text[text.index(after: dot)..<zone].prefix(3)
            trimmed = String(text[..<dot]) + "." + fraction + String(text[zone...])
        }
        guard let date = formatter.date(from: trimmed) else { return text }
        let rounded = Date(timeIntervalSince1970: date.timeIntervalSince1970.rounded())
        let output = ISO8601DateFormatter()
        output.formatOptions = [.withInternetDateTime]
        return output.string(from: rounded)
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
