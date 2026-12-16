import DLSParser
import Foundation

extension DTSImporter {
    /// A kind-2 `.dts` record as a zeta measurement. Zeta potential, mobility and
    /// conductivity match the paired vendor exports (PairedZetaExportTests); the
    /// distribution and phase plot are kept as stored, with their units marked as
    /// inferred.
    static func zetaMeasurement(_ record: DTSRecord, fileName: String) -> DLSMeasurement {
        let temperature = record.temperatureCelsius
        // Highest power first, in °C (water's four coefficients give 78.5 at 25 °C).
        let dielectric = record.dispersantDielectricConstantCoefficients.flatMap { coefficients -> Double? in
            guard let temperature, !coefficients.isEmpty else { return nil }
            return coefficients.reduce(0) { $0 * temperature + $1 }
        }
        var zeta = ZetaResults(
            zetaPotentialMillivolts: record.zeta?.zetaPotentialMillivolts,
            mobility: record.zeta?.mobility,
            conductivityMilliSiemensPerCentimeter: record.zeta?.conductivityMilliSiemensPerCentimeter,
            dispersantViscosityCentipoise: record.viscosityMilliPascalSeconds,
            dispersantDielectricConstant: dielectric,
            zetaDeviationMillivolts: record.zeta?.zetaDeviationMillivolts,
            peaks: record.zeta.map { stored in
                stored.zetaPeaks.means.indices.map {
                    ZetaPeak(meanMillivolts: stored.zetaPeaks.means[$0],
                             areaPercent: stored.zetaPeaks.percentages[$0],
                             widthMillivolts: stored.zetaPeaks.standardDeviations[$0])
                }
            }
        )
        if let stored = record.zetaDistribution {
            zeta.distribution = ZetaDistribution(
                zetaPotentialsMillivolts: stored.zetaPotentialsMillivolts,
                intensities: stored.intensities,
                intensityUnit: nil,
                mobilities: stored.mobilities
            )
        }
        if let stored = record.phasePlot {
            zeta.phasePlot = PhasePlot(
                timesSeconds: stored.times,
                phasesRadians: stored.phases,
                voltages: stored.voltages,
                auxiliary: stored.auxiliary,
                interpretation: ".dts phase plot; seconds, radians and volts are inferred from the values, not stored. The auxiliary channel is unassigned.",
                isValidated: false
            )
        }
        return DLSMeasurement(
            sampleName: record.sampleName ?? record.name,
            kind: .zeta,
            source: MeasurementSource(fileName: fileName, record: record.name),
            measuredAtLocal: record.headerTimestamp?.localWallTimeToSecond,
            temperatureCelsius: temperature,
            zeta: zeta == ZetaResults() ? nil : zeta,
            sampleProperties: SampleProperties(
                materialName: record.materialName.flatMap(Self.nonEmpty),
                materialRefractiveIndex: record.materialRefractiveIndex,
                materialAbsorption: record.materialAbsorption,
                dispersantName: record.dispersantName.flatMap(Self.nonEmpty),
                dispersantRefractiveIndex: record.dispersantRefractiveIndex,
                viscosityMillipascalSeconds: record.viscosityMilliPascalSeconds,
                dielectricConstant: dielectric,
                wavelengthNanometers: record.wavelengthNanometers,
                scatteringAngleDegrees: record.scatteringAngleDegrees
            ),
            instrument: Self.instrumentSettings(record),
            importWarnings: record.warnings,
            origin: record.operationKind == .average ? .average(of: []) : .imported
        )
    }
}
