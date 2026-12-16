import DLSAnalysis
import DLSParser
import Foundation

/// The detector traces of one flow-mode run (SEC-DLS): DLS slices against elution
/// time, with a concentration detector when the table has one. Slices the
/// instrument could not size (too little light) keep a nil size.
public struct FlowTrace: Sendable, Hashable, Codable {
    public var timesMinutes: [Double]
    /// Count rate of each slice, in kcps.
    public var countRate: [Double?]
    /// The count-rate column as the table names it ("Derived Count Rate (kcps)").
    public var countRateName: String
    /// Z-average of each slice, in nm.
    public var zAverageNanometers: [Double?]?
    public var polydispersity: [Double?]?
    /// A concentration detector (UV, RI), in the table's own unit.
    public var concentration: [Double?]?
    /// That column as the table names it ("UV 280 nm (mAU)").
    public var concentrationName: String?

    public init(
        timesMinutes: [Double],
        countRate: [Double?],
        countRateName: String = "Count rate (kcps)",
        zAverageNanometers: [Double?]? = nil,
        polydispersity: [Double?]? = nil,
        concentration: [Double?]? = nil,
        concentrationName: String? = nil
    ) {
        self.timesMinutes = timesMinutes
        self.countRate = countRate
        self.countRateName = countRateName
        self.zAverageNanometers = zAverageNanometers
        self.polydispersity = polydispersity
        self.concentration = concentration
        self.concentrationName = concentrationName
    }
}

/// One peak of a flow run, as the chromatogram summary lists it.
public struct FlowPeak: Sendable, Equatable, Identifiable {
    /// 1, 2, 3… in elution order.
    public var number: Int
    public var id: Int { number }
    public var apexMinutes: Double
    public var startMinutes: Double
    public var endMinutes: Double
    /// Share of the summed peak area of the trace the peaks were picked on.
    public var areaPercent: Double
    /// The pooled Z-average of the slices above half the peak height
    /// (`FlowSlices.pooledZAverage`); nil when none of them has a size.
    public var zAverageNanometers: Double?
    /// Scattering-weighted mean of the same slices' PdI; nil without a PdI column.
    public var meanSlicePolydispersity: Double?
    /// The largest peak by area.
    public var isMain: Bool
}

public extension FlowPeak {
    /// The volume eluted at the apex, in mL, for a flow rate in mL/min; nil
    /// without a usable flow rate. The traces are taken as aligned, so this is
    /// the volume at the DLS detector.
    func apexVolumeMilliliters(flowRate: Double?) -> Double? {
        guard let flowRate, flowRate > 0, flowRate.isFinite else { return nil }
        return apexMinutes * flowRate
    }

    /// The molar mass a compact globular protein of the peak's size would have, in
    /// g/mol (`ProteinMassFromSize`, Rh = d/2). An estimate from size, not a
    /// measured mass: that needs a static light-scattering detector.
    var globularProteinMolarMass: Double? {
        zAverageNanometers.flatMap { ProteinMassFromSize.molarMass(hydrodynamicRadiusNanometers: $0 / 2) }
    }
}

/// The chromatogram summary of a flow run (Figma DLS Kit macOS 35; manual p. 4-18).
public struct FlowSummary: Sendable, Equatable {
    /// The trace the peaks were picked on and their areas measured from.
    public var basisName: String
    /// True when that trace is a concentration detector, so area % is a share of
    /// mass (for species with one extinction coefficient or dn/dc); false when it is
    /// the count rate, so area % is a share of scattered light.
    public var areaIsConcentration: Bool
    public var peaks: [FlowPeak]
    /// Plain notes on what the numbers mean and what is missing.
    public var notes: [String]
    /// Why there are no peaks, when there are none.
    public var problem: String?
}

public enum FlowAnalysis {
    /// Picks and integrates peaks on the concentration trace when there is one, else
    /// on the count rate, then sizes each peak from the DLS slices. docs/flow.md.
    public static func summary(_ trace: FlowTrace, options: Chromatogram.Options = .init()) -> FlowSummary {
        let times = trace.timesMinutes
        let rate = trace.countRate.map { $0 ?? .nan }
        let concentration = trace.concentration.flatMap { values -> [Double]? in
            values.contains { $0 != nil } ? values.map { $0 ?? .nan } : nil
        }
        let basis = concentration ?? rate
        let basisName = concentration != nil ? (trace.concentrationName ?? "Concentration") : trace.countRateName
        var notes: [String] = []
        if concentration != nil {
            notes.append("Peaks and areas are from \(basisName). Area % is a share of mass when every species has the same extinction coefficient, as a protein and its oligomers do.")
        } else {
            notes.append("No concentration detector in this table, so area % is a share of scattered light, which favors large species (roughly as their mass). It is not a mass share.")
        }
        notes.append("The traces are taken as already aligned in time: no inter-detector delay is corrected.")
        let peaks: [Chromatogram.Peak]
        do {
            peaks = try Chromatogram.peaks(times: times, values: basis, options: options)
        } catch Chromatogram.Failure.timesNotIncreasing {
            return FlowSummary(basisName: basisName, areaIsConcentration: concentration != nil, peaks: [], notes: notes,
                               problem: "The elution times do not increase from row to row.")
        } catch {
            return FlowSummary(basisName: basisName, areaIsConcentration: concentration != nil, peaks: [], notes: notes,
                               problem: "The run has too few slices to find peaks.")
        }
        // Slice weights for sizing: scattered light above the count-rate baseline.
        let rateBaseline = Chromatogram.baseline(times: times, values: rate, edgeFraction: options.edgeFraction)
        let weights = times.indices.map { i -> Double in
            guard i < rate.count, rate[i].isFinite, let rateBaseline else { return 0 }
            return rate[i] - rateBaseline.value(at: times[i])
        }
        let mainIndex = peaks.indices.max { peaks[$0].area < peaks[$1].area }
        let summaryPeaks = peaks.enumerated().map { index, peak -> FlowPeak in
            let window = peak.halfHeightStartIndex...peak.halfHeightEndIndex
            let w = window.map { weights.indices.contains($0) ? weights[$0] : 0 }
            let sizes = trace.zAverageNanometers.map { z in window.map { z.indices.contains($0) ? z[$0] : nil } }
            let pdis = trace.polydispersity.map { p in window.map { p.indices.contains($0) ? p[$0] : nil } }
            return FlowPeak(
                number: index + 1,
                apexMinutes: peak.apexTime,
                startMinutes: peak.startTime,
                endMinutes: peak.endTime,
                areaPercent: peak.areaPercent,
                zAverageNanometers: sizes.flatMap { FlowSlices.pooledZAverage(sizes: $0, weights: w) },
                meanSlicePolydispersity: pdis.flatMap { FlowSlices.weightedMean($0, weights: w) },
                isMain: index == mainIndex
            )
        }
        if trace.zAverageNanometers == nil {
            notes.append("This table has no slice sizes, so the peaks have no size.")
        }
        if trace.polydispersity == nil {
            notes.append("This table has no slice PdI, so the PdI column is empty.")
        }
        return FlowSummary(
            basisName: basisName,
            areaIsConcentration: concentration != nil,
            peaks: summaryPeaks,
            notes: notes,
            problem: summaryPeaks.isEmpty ? "No peak stands clear of the baseline noise." : nil
        )
    }
}

// MARK: - Import

/// Reads a flow-mode run exported as a plain table (comma- or tab-separated): one
/// row per slice with an elution time column ("Time (min)" or "Time (s)"), a
/// count-rate column, and the slice Z-average ("Z-Ave (d.nm)") or a concentration
/// detector (a column starting "UV" or "RI", or in mAU) or both; PdI when present.
///
/// Malvern's own flow-mode export layout and the `.dts` flow record are not known
/// (docs/test-data.md), so this reads the columns by name rather than claiming a
/// vendor format. The record is listed as a "Flow" record named after the file.
public struct FlowTableImporter: MeasurementImporter {
    public init() {}

    struct Columns {
        var time: Int
        var timeInSeconds: Bool
        var countRate: Int
        var size: Int?
        var pdi: Int?
        var concentration: Int?
    }

    public func canImport(_ data: Data, fileName: String) -> Bool {
        let text = TextExport.decode(data)
        guard let header = Self.headerLine(text) else { return false }
        return Self.columns(Self.cells(header, separator: Self.separator(header))) != nil
    }

    public func measurements(from data: Data, fileName: String) throws -> [DLSMeasurement] {
        let text = TextExport.decode(data)
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: true).map(String.init)
            .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("#") }
        guard let header = lines.first else { throw MeasurementImportError.empty(fileName) }
        let separator = Self.separator(header)
        let headers = Self.cells(header, separator: separator)
        guard let columns = Self.columns(headers) else { throw MeasurementImportError.unrecognized(fileName) }
        var times: [Double] = [], rates: [Double?] = [], sizes: [Double?] = [], pdis: [Double?] = [], conc: [Double?] = []
        var skipped = 0
        for line in lines.dropFirst() {
            let cells = Self.cells(line, separator: separator)
            func number(_ index: Int?) -> Double? {
                guard let index, cells.indices.contains(index) else { return nil }
                return parseMalvernNumber(cells[index].trimmingCharacters(in: .whitespaces))
            }
            guard let time = number(columns.time), time.isFinite else {
                skipped += 1
                continue
            }
            times.append(columns.timeInSeconds ? time / 60 : time)
            rates.append(number(columns.countRate))
            sizes.append(number(columns.size))
            pdis.append(number(columns.pdi))
            conc.append(number(columns.concentration))
        }
        guard !times.isEmpty else { throw MeasurementImportError.empty(fileName) }
        var warnings: [String] = []
        if skipped > 0 {
            warnings.append(skipped == 1 ? "1 row without a readable time was skipped." : "\(skipped) rows without a readable time were skipped.")
        }
        let trace = FlowTrace(
            timesMinutes: times,
            countRate: rates,
            countRateName: headers[columns.countRate].trimmingCharacters(in: .whitespaces),
            zAverageNanometers: columns.size == nil ? nil : sizes,
            polydispersity: columns.pdi == nil ? nil : pdis,
            concentration: columns.concentration == nil ? nil : conc,
            concentrationName: columns.concentration.map { headers[$0].trimmingCharacters(in: .whitespaces) }
        )
        let name = (fileName as NSString).deletingPathExtension
        return [DLSMeasurement(
            sampleName: name.isEmpty ? fileName : name,
            kind: .other("Flow"),
            source: MeasurementSource(fileName: fileName, record: "Flow run, \(times.count) slices"),
            importWarnings: warnings,
            flow: trace
        )]
    }

    /// The first line that is not empty or a # comment.
    static func headerLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).lazy.map(String.init).first {
            let trimmed = $0.trimmingCharacters(in: .whitespaces)
            return !trimmed.isEmpty && !trimmed.hasPrefix("#")
        }
    }

    static func separator(_ header: String) -> Character {
        header.contains("\t") ? "\t" : ","
    }

    static func cells(_ line: String, separator: Character) -> [String] {
        line.split(separator: separator, omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
        }
    }

    /// The columns of a flow table, or nil when the header lacks a time or a count rate.
    static func columns(_ headers: [String]) -> Columns? {
        let lower = headers.map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let timeIndex = lower.firstIndex { h in
            ["time (", "elution time (", "retention time ("].contains { h.hasPrefix($0) }
                && (h.contains("(min)") || h.contains("(s)"))
        }
        guard let time = timeIndex else { return nil }
        let rates = lower.indices.filter { lower[$0].contains("count rate") }
        guard let countRate = rates.first(where: { lower[$0].contains("derived") }) ?? rates.first else { return nil }
        let size = lower.firstIndex { $0.hasPrefix("z-ave") || $0.hasPrefix("z-average") }
        let pdi = lower.firstIndex { $0 == "pdi" || $0 == "pdi (slice)" }
        let concentration = lower.firstIndex { h in
            h.hasPrefix("uv") || h.hasPrefix("ri ") || h.hasPrefix("ri (") || h.contains("(mau)") || h.hasPrefix("concentration")
        }
        // A time and a count rate alone could be a batch measurement's count-rate
        // trace; a flow run also has slice sizes or a concentration detector.
        guard size != nil || concentration != nil else { return nil }
        return Columns(time: time, timeInSeconds: lower[time].contains("(s)"), countRate: countRate,
                       size: size, pdi: pdi, concentration: concentration)
    }
}
