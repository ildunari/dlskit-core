import Foundation

/// The re-analysis sheet's fit (iOS Figma 15): a CONTIN size distribution and a
/// cumulants Z-average and PdI from the same correlogram and the same settings,
/// in one derived record. Run alone, CONTIN keeps the source record's Z-average,
/// which no longer matches once the viscosity or temperature changes; here both
/// come from the new settings. If the cumulants fit fails, the Z-average, PdI
/// and intercept are left empty rather than kept from the source.
public struct SizeRefitAnalyzer: MeasurementAnalyzer {
    public var mode: ContinAnalyzer.Mode
    public var cumulants: CumulantsAnalyzer

    public init(mode: ContinAnalyzer.Mode = .generalPurpose, cumulants: CumulantsAnalyzer = CumulantsAnalyzer()) {
        self.mode = mode
        self.cumulants = cumulants
    }

    public var name: String { "Re-fit, \(mode.displayName)" }

    public var algorithmVersion: String { "size-refit-1" }

    public func relevantFingerprint(for entered: SampleProperties, settings: AnalysisSettings) -> String {
        struct Inputs: Encodable {
            var mode: String
            var cumulantsOrder: String
            var cumulantsMethod: String
            var dispersantName: String?
            var temperatureCelsius: Double?
            var viscosity: Double?
            var dispersantRI: Double?
            var wavelength: Double?
            var angle: Double?
            var minimumDiameter: Double?
            var maximumDiameter: Double?
        }
        let payload = Inputs(
            mode: mode.rawValue,
            cumulantsOrder: cumulants.options.order == .third ? "3" : "2",
            cumulantsMethod: cumulants.options.method == .logarithmic ? "log" : "nonlinear",
            dispersantName: entered.dispersantName,
            temperatureCelsius: entered.temperatureCelsius,
            viscosity: entered.viscosityMillipascalSeconds,
            dispersantRI: entered.dispersantRefractiveIndex,
            wavelength: entered.wavelengthNanometers,
            angle: entered.scatteringAngleDegrees,
            minimumDiameter: entered.minimumDiameterNanometers,
            maximumDiameter: entered.maximumDiameterNanometers
        )
        return "v2:\(AnalysisRecipe.hash(payload))"
    }

    public func reanalyze(_ measurement: DLSMeasurement, settings: AnalysisSettings) throws -> DLSMeasurement {
        let contin = ContinAnalyzer(mode: mode)
        var record = try contin.reanalyze(measurement, settings: settings)
        record.displayName = "\(measurement.displayName) (\(name))"
        var size = record.size ?? SizeResults()
        // CONTIN's first line says the Z-average, PdI and intercept are the stored
        // instrument values; here they come from the cumulants fit, so keep only
        // CONTIN's inputs and warnings.
        var notes = ["\(contin.name) size fit and cumulants fit of the stored correlogram, with the same settings."]
        if let continNotes = record.comment?.split(separator: "\n").dropFirst(), !continNotes.isEmpty {
            notes.append(contentsOf: continNotes.map(String.init))
        }
        do {
            let fit = try cumulants.fit(measurement, settings: settings)
            size.zAverageNanometers = fit.result.zAverageNanometers
            size.polydispersityIndex = fit.result.polydispersityIndex
            // √β, as the importers and the cumulants re-analysis store it.
            size.intercept = fit.result.intercept.squareRoot()
            if !fit.assumed.isEmpty {
                notes.append("Z-average, PdI and intercept are from the cumulants fit, which assumed " + fit.assumed.joined(separator: ", ") + ".")
            } else {
                notes.append("Z-average, PdI and intercept are from the cumulants fit.")
            }
        } catch {
            size.zAverageNanometers = nil
            size.polydispersityIndex = nil
            size.intercept = nil
            notes.append("No cumulants Z-average: " + ((error as? LocalizedError)?.errorDescription ?? String(describing: error)))
        }
        record.size = size
        record.comment = notes.joined(separator: "\n")
        return record
    }
}
