import Foundation

/// The stored zeta results of a kind-2 record. Zeta potential, mobility and
/// conductivity match the paired vendor exports (Bizmut_DMSO.dts, the CNF file).
public struct DTSZetaResults: Sendable, Equatable {
    public var zetaPotentialMillivolts: Double
    public var zetaDeviationMillivolts: Double
    /// µm·cm/(V·s).
    public var mobility: Double
    public var mobilityDeviation: Double
    /// mS/cm.
    public var conductivityMilliSiemensPerCentimeter: Double
    public var zetaPeaks: DTSZetaPeaks
    public var mobilityPeaks: DTSZetaPeaks
}

/// Up to five stored peaks; unused slots are zero and are dropped.
public struct DTSZetaPeaks: Sendable, Equatable {
    public var means: [Double]
    public var percentages: [Double]
    public var standardDeviations: [Double]
}

/// The stored zeta distribution: one intensity per zeta bin, and the same bins as
/// mobility. The intensity unit is not stored.
public struct DTSZetaDistribution: Sendable, Equatable {
    public var zetaPotentialsMillivolts: [Double]
    public var mobilities: [Double]
    public var intensities: [Double]
}

/// The stored frequency spectrum: 151 values on a 0–500 axis.
public struct DTSFrequencySpectrum: Sendable, Equatable {
    public var frequencies: [Double]
    public var values: [Double]
}

/// The M3-PALS phase plot channels on one time axis. Units are inferred, not stored:
/// the times run 0 to about 2.7 in steps of 0.001 (seconds), the voltage channel is a
/// ±150 square wave (volts), and the phase starts at 0 and drifts by tens during the
/// slow field reversal (radians).
public struct DTSPhasePlot: Sendable, Equatable {
    public var times: [Double]
    public var voltages: [Double]
    /// A small third channel whose meaning is unknown; kept as stored.
    public var auxiliary: [Double]
    public var phases: [Double]
}

extension DTSRecordDecoder {
    /// Sequential parser for the zeta body that follows tag 24. Ported from the
    /// layout the first native reader found by search (PR #16, informed by
    /// OpenReadout), but read in order like the size body.
    static func decodeZetaBody(_ bytes: DTSRECBytes, at start: Int, into record: inout DTSRecord) throws {
        var cursor = start
        let times = try array(bytes, at: &cursor, field: "phasePlot.times", into: &record,
            confidence: .medium, evidence: "Starts at 0 and rises by 0.001; seconds inferred from the M3-PALS run length.")
        guard times.count >= 10, times[0] == 0, zip(times, times.dropFirst()).allSatisfy({ $1 > $0 }) else {
            throw DTSRecordDecodingError.malformed(offset: start, reason: "phase-plot times do not start at 0 and increase")
        }
        let voltages = try array(bytes, at: &cursor, field: "phasePlot.voltages", into: &record,
            expectedCount: times.count, confidence: .low,
            evidence: "±150 square wave, the applied field reversal; volts inferred.")
        let auxiliary = try array(bytes, at: &cursor, field: "phasePlot.auxiliary", into: &record,
            expectedCount: times.count, confidence: .low, evidence: "Unassigned third channel on the phase-plot times.")
        let spectrum = try array(bytes, at: &cursor, field: "frequencySpectrum.values", into: &record,
            confidence: .low, evidence: "Same length as the 0–500 frequency axis that follows the distribution.")
        cursor = try bytes.floatArrayEnd(cursor) // An unassigned array, empty in the corpus.
        let potentials = try array(bytes, at: &cursor, field: "zetaDistribution.zetaPotentialsMillivolts", into: &record,
            confidence: .high,
            evidence: "Intensity-weighted mean over these bins equals the stored peak mean on all 37 one-peak paired records.")
        guard potentials.count >= 2, potentials.count <= 1000,
              zip(potentials, potentials.dropFirst()).allSatisfy({ $1 > $0 }) else {
            throw DTSRecordDecodingError.malformed(offset: cursor, reason: "zeta axis is not increasing")
        }
        let mobilities = try array(bytes, at: &cursor, field: "zetaDistribution.mobilities", into: &record,
            expectedCount: potentials.count, confidence: .high,
            evidence: "The zeta axis times the stored mobility-to-zeta ratio on all 39 paired records.")
        let frequencies = try array(bytes, at: &cursor, field: "frequencySpectrum.frequencies", into: &record,
            expectedCount: spectrum.count, confidence: .low, evidence: "Even 0–500 axis; unit not stored.")
        let intensities = try array(bytes, at: &cursor, field: "zetaDistribution.intensities", into: &record,
            expectedCount: potentials.count, confidence: .medium,
            evidence: "Nonnegative intensity per zeta bin; unit not stored.")
        let phases = try array(bytes, at: &cursor, field: "phasePlot.phases", into: &record,
            expectedCount: times.count, confidence: .low,
            evidence: "Starts at 0 and drifts during the slow field reversal; radians inferred.")

        func peaks(_ prefix: String, readsConductivity: Bool) throws -> (DTSZetaPeaks, Int?) {
            let percentages = try array(bytes, at: &cursor, field: "\(prefix).percentages", into: &record,
                confidence: .medium, evidence: "Five peak areas in percent, largest first.")
            guard percentages.count <= 10 else {
                throw DTSRecordDecodingError.malformed(offset: cursor, reason: "too many zeta peaks")
            }
            let means = try array(bytes, at: &cursor, field: "\(prefix).means", into: &record,
                expectedCount: percentages.count, confidence: .medium, evidence: "Peak means beside the areas.")
            var results: Int?
            if readsConductivity {
                results = cursor
                try skip(bytes, at: &cursor, count: 48)
            }
            let deviations = try array(bytes, at: &cursor, field: "\(prefix).standardDeviations", into: &record,
                expectedCount: percentages.count, confidence: .medium, evidence: "Peak standard deviations.")
            let used = percentages.indices.filter { percentages[$0] > 0 }
            return (DTSZetaPeaks(means: used.map { means[$0] }, percentages: used.map { percentages[$0] },
                                 standardDeviations: used.map { deviations[$0] }), results)
        }
        let (zetaPeaks, resultsOffset) = try peaks("zeta.zetaPeaks", readsConductivity: true)
        let (mobilityPeaks, _) = try peaks("zeta.mobilityPeaks", readsConductivity: false)
        // A third peak group (areas, means, widths) whose coordinate is unassigned.
        for _ in 0..<3 { cursor = try bytes.floatArrayEnd(cursor) }

        let r = resultsOffset!
        let conductivity = try bytes.finiteF64(r)
        record.mark("zeta.conductivityMilliSiemensPerCentimeter", r..<(r + 8), "float64 LE", .high,
                    "Matches the CNF spreadsheet's conductivity (mS/cm) on all 36 records.")
        // Ten float32 values; the first is unassigned (about 150 in the corpus) and the
        // last five are unassigned.
        let zetaPotential = try bytes.finiteF32(r + 12)
        record.mark("zeta.zetaPotentialMillivolts", (r + 12)..<(r + 16), "float32 LE", .high,
                    "Matches the vendor exports' Zeta Potential (mV) on all 39 paired records; Smoluchowski on the stored mobility, viscosity and dielectric constant agrees within 0.2%.")
        let deviation = try bytes.finiteF32(r + 16)
        record.mark("zeta.zetaDeviationMillivolts", (r + 16)..<(r + 20), "float32 LE", .medium,
                    "Beside the zeta potential; not in the paired exports.")
        let mobility = try bytes.finiteF32(r + 20)
        record.mark("zeta.mobility", (r + 20)..<(r + 24), "float32 LE", .high,
                    "Matches the CNF spreadsheet's mobility (µm·cm/V·s) on all 36 records.")
        let mobilityDeviation = try bytes.finiteF32(r + 24)
        record.mark("zeta.mobilityDeviation", (r + 24)..<(r + 28), "float32 LE", .medium,
                    "Beside the mobility; not in the paired exports.")

        record.zeta = DTSZetaResults(
            zetaPotentialMillivolts: zetaPotential, zetaDeviationMillivolts: deviation,
            mobility: mobility, mobilityDeviation: mobilityDeviation,
            conductivityMilliSiemensPerCentimeter: conductivity,
            zetaPeaks: zetaPeaks, mobilityPeaks: mobilityPeaks)
        record.zetaDistribution = DTSZetaDistribution(
            zetaPotentialsMillivolts: potentials, mobilities: mobilities, intensities: intensities)
        record.frequencySpectrum = DTSFrequencySpectrum(frequencies: frequencies, values: spectrum)
        record.phasePlot = DTSPhasePlot(times: times, voltages: voltages, auxiliary: auxiliary, phases: phases)

        if intensities.contains(where: { $0 < 0 }) {
            record.warnings.append("The zeta distribution contains negative stored values; they have been kept.")
        }
        // The mobility axis is the zeta axis times one constant, the same constant that
        // links the stored zeta potential and mobility. A mismatch means a misread.
        if let index = potentials.indices.max(by: { abs(potentials[$0]) < abs(potentials[$1]) }),
           potentials[index] != 0, zetaPotential != 0, mobility != 0 {
            let axisRatio = mobilities[index] / potentials[index]
            let resultRatio = mobility / zetaPotential
            if abs(axisRatio / resultRatio - 1) > 0.01 {
                record.warnings.append("The zeta and mobility axes do not match the stored zeta potential and mobility.")
            }
        }
        // The bytes after the third peak group are unassigned and stay in unknownRanges.
    }
}
