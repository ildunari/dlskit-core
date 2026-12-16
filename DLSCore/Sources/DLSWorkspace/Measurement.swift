import DLSAnalysis
import Foundation

/// What a record measured. Only size and zeta are read today; other Zetasizer
/// record types (MW, trend, titration) arrive as `.other` with their type name.
public enum MeasurementKind: Sendable, Hashable, Codable {
    case size
    case zeta
    case other(String)

    public var displayName: String {
        switch self {
        case .size: "Size"
        case .zeta: "Zeta"
        case .other(let name): name.isEmpty ? "Record" : name
        }
    }

    /// Maps the Zetasizer "Type" column ("Size", "Zeta", "Molecular Weight").
    public init(typeName: String?) {
        let name = (typeName ?? "").trimmingCharacters(in: .whitespaces)
        switch name.lowercased() {
        case "size", "": self = .size
        case "zeta", "zeta potential": self = .zeta
        default: self = .other(name)
        }
    }
}

/// Where a measurement came from: the file and the record inside it.
public struct MeasurementSource: Sendable, Hashable, Codable {
    public var fileName: String
    /// The record label inside the file: a `.dts` stream ("REC3") or a text-export
    /// record number or row.
    public var record: String

    public init(fileName: String, record: String) {
        self.fileName = fileName
        self.record = record
    }
}

/// Stored size results. These are the instrument's own numbers, not a new fit.
public struct SizeResults: Sendable, Hashable, Codable {
    public var zAverageNanometers: Double?
    public var polydispersityIndex: Double?
    public var intercept: Double?
    public var meanCountRateKilocountsPerSecond: Double?
    /// Up to three intensity peaks: mean diameter (nm), area (%) and width (nm).
    public var intensityPeaks: [Peak]
    /// The instrument's peaks of the volume and number distributions, in the same
    /// form. Empty when the file doesn't store them; projects saved before these
    /// existed decode with empty lists.
    public var volumePeaks: [Peak]
    public var numberPeaks: [Peak]
    /// The derived count rate: the mean count rate divided by the attenuator's
    /// transmission, so it compares across attenuator settings. nil when the file
    /// doesn't store it.
    public var derivedCountRateKilocountsPerSecond: Double?

    public struct Peak: Sendable, Hashable, Codable {
        public var meanNanometers: Double
        public var areaPercent: Double?
        public var widthNanometers: Double?

        public init(meanNanometers: Double, areaPercent: Double? = nil, widthNanometers: Double? = nil) {
            self.meanNanometers = meanNanometers
            self.areaPercent = areaPercent
            self.widthNanometers = widthNanometers
        }
    }

    public init(
        zAverageNanometers: Double? = nil,
        polydispersityIndex: Double? = nil,
        intercept: Double? = nil,
        meanCountRateKilocountsPerSecond: Double? = nil,
        intensityPeaks: [Peak] = [],
        volumePeaks: [Peak] = [],
        numberPeaks: [Peak] = [],
        derivedCountRateKilocountsPerSecond: Double? = nil
    ) {
        self.zAverageNanometers = zAverageNanometers
        self.polydispersityIndex = polydispersityIndex
        self.intercept = intercept
        self.meanCountRateKilocountsPerSecond = meanCountRateKilocountsPerSecond
        self.intensityPeaks = intensityPeaks
        self.volumePeaks = volumePeaks
        self.numberPeaks = numberPeaks
        self.derivedCountRateKilocountsPerSecond = derivedCountRateKilocountsPerSecond
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        zAverageNanometers = try c.decodeIfPresent(Double.self, forKey: .zAverageNanometers)
        polydispersityIndex = try c.decodeIfPresent(Double.self, forKey: .polydispersityIndex)
        intercept = try c.decodeIfPresent(Double.self, forKey: .intercept)
        meanCountRateKilocountsPerSecond = try c.decodeIfPresent(Double.self, forKey: .meanCountRateKilocountsPerSecond)
        intensityPeaks = try c.decodeIfPresent([Peak].self, forKey: .intensityPeaks) ?? []
        volumePeaks = try c.decodeIfPresent([Peak].self, forKey: .volumePeaks) ?? []
        numberPeaks = try c.decodeIfPresent([Peak].self, forKey: .numberPeaks) ?? []
        derivedCountRateKilocountsPerSecond = try c.decodeIfPresent(Double.self, forKey: .derivedCountRateKilocountsPerSecond)
    }

    /// Up to three peaks of one weighting's curve, largest area first, as the
    /// Zetasizer reports them. For records whose curve DLSKit computed (CONTIN,
    /// Mie, averages); imported records keep the instrument's own peaks.
    public static func peaks(of distribution: SizeDistribution, _ weighting: DistributionWeighting) -> [Peak] {
        guard let percent = distribution.values(weighting) else { return [] }
        return SizeInversion.peaks(diametersNanometers: distribution.diametersNanometers, percent: percent)
            .sorted { $0.intensityPercent > $1.intensityPercent }
            .prefix(3)
            .map { Peak(meanNanometers: $0.meanDiameterNanometers, areaPercent: $0.intensityPercent, widthNanometers: $0.standardDeviationNanometers) }
    }

    /// The stored peaks of one weighting.
    public func peaks(_ weighting: DistributionWeighting) -> [Peak] {
        switch weighting {
        case .intensity: intensityPeaks
        case .volume: volumePeaks
        case .number: numberPeaks
        }
    }
}

/// Stored zeta results.
public struct ZetaResults: Sendable, Hashable, Codable {
    public var zetaPotentialMillivolts: Double?
    /// Electrophoretic mobility in µm·cm/(V·s), Malvern's unit.
    public var mobility: Double?
    public var conductivityMilliSiemensPerCentimeter: Double?
    /// The dispersant properties the instrument used for this record, when stored.
    public var dispersantViscosityCentipoise: Double?
    public var dispersantDielectricConstant: Double?
    /// How DLSKit converted mobility to zeta. nil for the instrument's own value.
    public var conversion: ZetaConversion?
    /// The instrument's zeta deviation (width of the whole distribution), in mV.
    public var zetaDeviationMillivolts: Double?
    /// Peaks of the zeta distribution, largest area first, as the instrument stored them.
    public var peaks: [ZetaPeak]?
    /// The stored zeta potential distribution. Absent from older project files.
    public var distribution: ZetaDistribution?
    /// The stored phase plot (M3-PALS). Absent from older project files.
    public var phasePlot: PhasePlot?

    public init(
        zetaPotentialMillivolts: Double? = nil,
        mobility: Double? = nil,
        conductivityMilliSiemensPerCentimeter: Double? = nil,
        dispersantViscosityCentipoise: Double? = nil,
        dispersantDielectricConstant: Double? = nil,
        conversion: ZetaConversion? = nil,
        zetaDeviationMillivolts: Double? = nil,
        peaks: [ZetaPeak]? = nil,
        distribution: ZetaDistribution? = nil,
        phasePlot: PhasePlot? = nil
    ) {
        self.zetaPotentialMillivolts = zetaPotentialMillivolts
        self.mobility = mobility
        self.conductivityMilliSiemensPerCentimeter = conductivityMilliSiemensPerCentimeter
        self.dispersantViscosityCentipoise = dispersantViscosityCentipoise
        self.dispersantDielectricConstant = dispersantDielectricConstant
        self.conversion = conversion
        self.zetaDeviationMillivolts = zetaDeviationMillivolts
        self.peaks = peaks
        self.distribution = distribution
        self.phasePlot = phasePlot
    }
}

/// The model and inputs behind a zeta potential DLSKit computed from mobility.
public struct ZetaConversion: Sendable, Hashable, Codable {
    public var model: ZetaPotentialModel
    /// f(κa) in Malvern's normalization: 1 (Hückel) to 1.5 (Smoluchowski).
    public var henryFactor: Double
    public var kappaA: Double?
    public var debyeLengthNanometers: Double?
    /// The ionic strength in mol/L behind the Debye length, for Henry models.
    public var ionicStrengthMolesPerLiter: Double?
    public var particleRadiusNanometers: Double?
    public var temperatureCelsius: Double
    public var viscosityCentipoise: Double
    public var dielectricConstant: Double

    public init(
        model: ZetaPotentialModel,
        henryFactor: Double,
        kappaA: Double? = nil,
        debyeLengthNanometers: Double? = nil,
        ionicStrengthMolesPerLiter: Double? = nil,
        particleRadiusNanometers: Double? = nil,
        temperatureCelsius: Double,
        viscosityCentipoise: Double,
        dielectricConstant: Double
    ) {
        self.model = model
        self.henryFactor = henryFactor
        self.kappaA = kappaA
        self.debyeLengthNanometers = debyeLengthNanometers
        self.ionicStrengthMolesPerLiter = ionicStrengthMolesPerLiter
        self.particleRadiusNanometers = particleRadiusNanometers
        self.temperatureCelsius = temperatureCelsius
        self.viscosityCentipoise = viscosityCentipoise
        self.dielectricConstant = dielectricConstant
    }
}

/// A size distribution on one diameter grid. Any weighting may be missing:
/// many exports carry intensity only, and volume and number need Mie inputs.
public struct SizeDistribution: Sendable, Hashable, Codable {
    public var diametersNanometers: [Double]
    public var intensityPercent: [Double]?
    public var volumePercent: [Double]?
    public var numberPercent: [Double]?

    public init(
        diametersNanometers: [Double],
        intensityPercent: [Double]? = nil,
        volumePercent: [Double]? = nil,
        numberPercent: [Double]? = nil
    ) {
        self.diametersNanometers = diametersNanometers
        self.intensityPercent = intensityPercent
        self.volumePercent = volumePercent
        self.numberPercent = numberPercent
    }

    public func values(_ weighting: DistributionWeighting) -> [Double]? {
        switch weighting {
        case .intensity: intensityPercent
        case .volume: volumePercent
        case .number: numberPercent
        }
    }

    /// D10, D50 and D90 of one weighting: the diameters below which 10, 50 and 90 %
    /// of the distribution lies. Computed here from the stored curve, not read from
    /// the file. The curve is a set of size classes, so the cumulative sum is taken
    /// at each class and interpolated linearly in log(diameter) between classes, the
    /// axis the classes are spaced on. Nil when the curve is missing, empty or does
    /// not match the diameters.
    /// Note: the bin-center convention is held pending a Malvern Dv(10/50/90) reference export.
    public func percentiles(_ weighting: DistributionWeighting) -> SizePercentiles? {
        guard let values = values(weighting), values.count == diametersNanometers.count, !values.isEmpty else {
            return nil
        }
        let pairs = zip(diametersNanometers, values)
            .filter { $0.0 > 0 && $0.0.isFinite && $0.1.isFinite }
            .map { ($0.0, max(0, $0.1)) }
            .sorted { $0.0 < $1.0 }
        let total = pairs.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return nil }
        var cumulative: [(logDiameter: Double, fraction: Double)] = []
        var running = 0.0
        for (diameter, value) in pairs {
            running += value
            cumulative.append((log(diameter), running / total))
        }
        func diameter(at fraction: Double) -> Double {
            if let first = cumulative.first, fraction <= first.fraction { return exp(first.logDiameter) }
            for i in 1..<cumulative.count where cumulative[i].fraction >= fraction {
                let lo = cumulative[i - 1], hi = cumulative[i]
                let t = hi.fraction > lo.fraction ? (fraction - lo.fraction) / (hi.fraction - lo.fraction) : 0
                return exp(lo.logDiameter + t * (hi.logDiameter - lo.logDiameter))
            }
            return exp(cumulative[cumulative.count - 1].logDiameter)
        }
        return SizePercentiles(d10: diameter(at: 0.1), d50: diameter(at: 0.5), d90: diameter(at: 0.9))
    }
}

/// Percentile diameters of a size distribution, in nm.
public struct SizePercentiles: Sendable, Hashable {
    public var d10: Double
    public var d50: Double
    public var d90: Double

    public init(d10: Double, d50: Double, d90: Double) {
        self.d10 = d10
        self.d50 = d50
        self.d90 = d90
    }

    /// (D90 − D10) / D50, the relative width of the distribution.
    public var span: Double? { d50 > 0 ? (d90 - d10) / d50 : nil }
}

public enum DistributionWeighting: String, Sendable, Hashable, Codable, CaseIterable {
    case intensity, volume, number

    public var displayName: String { rawValue.capitalized }
}

/// A correlation curve as stored. `interpretation` says what the importer knows
/// about the lag unit and the g2 − 1 / g1 convention.
public struct Correlogram: Sendable, Hashable, Codable {
    public var lagMicroseconds: [Double]
    public var values: [Double]
    public var interpretation: String
    /// True when the importer has confirmed that `lagMicroseconds` is in µs and
    /// `values` is the intensity autocorrelation g2 − 1. Only confirmed curves are fitted.
    public var isValidated: Bool
    /// The residual baseline δ the instrument measured at long lags, when the file stores
    /// it. The field correlation is `sqrt(values − δ)`; nil means the file has no
    /// stored baseline, not that it is zero.
    public var baseline: Double?

    public init(
        lagMicroseconds: [Double],
        values: [Double],
        interpretation: String,
        isValidated: Bool = false,
        baseline: Double? = nil
    ) {
        self.lagMicroseconds = lagMicroseconds
        self.values = values
        self.interpretation = interpretation
        self.isValidated = isValidated
        self.baseline = baseline
    }

    /// The channels whose lag lies in `first...last` µs, in order. A nil end is open.
    public func channelIndices(fromLag first: Double?, toLag last: Double?) -> [Int] {
        let low = first ?? -.infinity, high = last ?? .infinity
        return lagMicroseconds.indices.filter { index in
            let lag = lagMicroseconds[index]
            return lag >= low && lag <= high && index < values.count && values[index].isFinite
        }
    }
}

/// How a measurement entered the workspace.
public enum MeasurementOrigin: Sendable, Hashable, Codable {
    /// Read from a file.
    case imported
    /// A "Create Average Result" record built from other measurements (manual p. 9-12).
    /// The list is empty for an average the instrument software saved in a `.dts` file.
    case average(of: [DLSMeasurement.ID])

    public var isAverage: Bool {
        if case .average = self { return true }
        return false
    }
}

/// Marks a record as another analysis of measured data that is already in the
/// workspace, so replicate statistics count each measurement once.
public struct Reanalysis: Sendable, Hashable, Codable {
    /// The record whose data this analyzes again; nil when that record is not in the
    /// workspace (an edited `.dts` record whose original is not in the file).
    public var originalID: DLSMeasurement.ID?
    /// How it was made: an analyzer name, or an edit saved by the instrument software.
    public var method: String
    /// The recipe step that made this record, when a recipe ran it.
    public var recipe: RecipeProvenance?
    /// The settings and model Edit Result made this record with, when it made it.
    /// Absent from older project files.
    public var edit: ResultEditProvenance?
    /// Version-prefixed hash (e.g. "v2:<hex>") of the analyzer-relevant inputs used
    /// to compute a plain re-analysis. Nil on legacy v1 re-analyses.
    public var settingsFingerprint: String?
    /// Analyzer/algorithm revision identifier (e.g. "cumulants-1", "zeta-1").
    /// Absent from pre-versioned v1 project files.
    public var algorithmVersion: String?
    /// DLSKit version that produced this derived record.
    public var softwareVersion: String?
    /// Refined model key when `method` alone does not distinguish models (e.g.
    /// Zeta conversion model: "smoluchowski", "huckel", "henry").
    public var modelKey: String?

    public init(
        originalID: DLSMeasurement.ID?,
        method: String,
        recipe: RecipeProvenance? = nil,
        edit: ResultEditProvenance? = nil,
        settingsFingerprint: String? = nil,
        algorithmVersion: String? = nil,
        softwareVersion: String? = nil,
        modelKey: String? = nil
    ) {
        self.originalID = originalID
        self.method = method
        self.recipe = recipe
        self.edit = edit
        self.settingsFingerprint = settingsFingerprint
        self.algorithmVersion = algorithmVersion
        self.softwareVersion = softwareVersion
        self.modelKey = modelKey
    }

    /// True when this derived record carries stamped provenance fields introduced
    /// in ProjectFile format v2.
    public var hasStampedProvenance: Bool {
        settingsFingerprint != nil || algorithmVersion != nil || softwareVersion != nil || modelKey != nil
    }

    /// Re-analyses with the same key are comparable replicates: the same analyzer,
    /// model, algorithm version, and analyzer-relevant settings. Legacy unstamped
    /// plain re-analyses keep the bare `method` key so they never silently pool with
    /// newly stamped records.
    public var replicateKey: String {
        let alg = algorithmVersion.map { "|alg \($0)" } ?? ""
        if let recipe {
            let settings = recipe.settingsFingerprint.map { "|settings \($0)" } ?? ""
            return "\(method)|recipe \(recipe.fingerprint)|step \(recipe.stepIndex)\(settings)\(alg)"
        }
        if let edit {
            return "\(method)|edit \(edit.settingsFingerprint)\(alg)"
        }
        if hasStampedProvenance {
            let model = modelKey.map { "|model \($0)" } ?? ""
            let settings = settingsFingerprint.map { "|settings \($0)" } ?? ""
            return "\(method)\(model)\(settings)\(alg)"
        }
        return method
    }

    /// The method in a group title: "Cumulants" or "Cumulants, log-linear, PS latex v2".
    public var replicateTitle: String {
        if let recipe {
            let steps = recipe.recipe.steps
            let step = steps.indices.contains(recipe.stepIndex) ? steps[recipe.stepIndex].analysis.title : method
            return "\(step), \(recipe.recipe.name) v\(recipe.recipe.version)"
        }
        if let modelKey, !modelKey.isEmpty {
            return "\(method) (\(modelKey))"
        }
        return method
    }
}

/// One measurement record in the workspace, independent of the file format it came from.
///
/// Importers fill what their format carries and leave the rest nil. Nothing here
/// computes science: values are the instrument's stored numbers, or arithmetic
/// means for an average record.
public struct DLSMeasurement: Sendable, Hashable, Codable, Identifiable {
    public var id: UUID
    /// The name shown in the sidebar. Starts as the sample name and can be renamed;
    /// renaming never changes `sampleName`, which is what the instrument stored.
    public var displayName: String
    public var sampleName: String
    public var kind: MeasurementKind
    public var source: MeasurementSource
    /// DLSMeasurement time as the instrument wrote it, without a known time zone.
    public var measuredAtLocal: String?
    public var temperatureCelsius: Double?
    public var size: SizeResults?
    public var zeta: ZetaResults?
    public var distribution: SizeDistribution?
    public var correlogram: Correlogram?
    /// The sample and optics settings the file stored (refractive indices, viscosity,
    /// wavelength, angle). Edits the user makes are kept by the workspace as
    /// overrides, so these stay as imported.
    public var sampleProperties: SampleProperties
    /// How the instrument ran the measurement (SOP, cell, runs, attenuator), when
    /// the file stores it. nil for text exports and records made in the app.
    public var instrument: InstrumentSettings?
    /// Import notes the reader produced for this record (unsupported blocks and the like).
    public var importWarnings: [String]
    public var origin: MeasurementOrigin
    /// Set on a re-analysis: one made in the app, or a record the instrument software
    /// saved again with edited settings. Nil for a measurement as first recorded.
    public var reanalysis: Reanalysis?
    /// A note, such as the comment the manual asks for when creating an average.
    public var comment: String?
    /// The subruns of the acquisition behind this record, in acquisition order, when
    /// the file stores them (`.dts` size records). Nil for text exports and for
    /// averages: an instrument average inherits its first source's subruns, which
    /// do not describe the average. A re-analysis keeps its original's subruns,
    /// since it analyses the same acquisition. Absent from older project files.
    public var subruns: [Subrun]?
    /// The detector traces of a flow-mode (SEC-DLS) run, for a record read from a
    /// flow table (`FlowTableImporter`). Nil for batch measurements and in older
    /// project files.
    public var flow: FlowTrace?
    /// A sequence record only (a `.dts` kind-6 record, such as a temperature trend):
    /// the record labels of its members in the same file, in the order the file
    /// lists them ("REC5", "REC6"). The records table shows them under it
    /// (`RecordOutline`). Nil for every other record, and for sequence records in
    /// project files saved before it was kept; re-importing the file fills it.
    public var sequenceMembers: [String]?

    public init(
        id: UUID = UUID(),
        displayName: String? = nil,
        sampleName: String,
        kind: MeasurementKind = .size,
        source: MeasurementSource,
        measuredAtLocal: String? = nil,
        temperatureCelsius: Double? = nil,
        size: SizeResults? = nil,
        zeta: ZetaResults? = nil,
        distribution: SizeDistribution? = nil,
        correlogram: Correlogram? = nil,
        sampleProperties: SampleProperties = SampleProperties(),
        instrument: InstrumentSettings? = nil,
        importWarnings: [String] = [],
        origin: MeasurementOrigin = .imported,
        reanalysis: Reanalysis? = nil,
        comment: String? = nil,
        subruns: [Subrun]? = nil,
        flow: FlowTrace? = nil,
        sequenceMembers: [String]? = nil
    ) {
        self.id = id
        self.displayName = displayName ?? sampleName
        self.sampleName = sampleName
        self.kind = kind
        self.source = source
        self.measuredAtLocal = measuredAtLocal
        self.temperatureCelsius = temperatureCelsius
        self.size = size
        self.zeta = zeta
        self.distribution = distribution
        self.correlogram = correlogram
        self.sampleProperties = sampleProperties
        self.instrument = instrument
        self.importWarnings = importWarnings
        self.origin = origin
        self.reanalysis = reanalysis
        self.comment = comment
        self.subruns = subruns
        self.flow = flow
        self.sequenceMembers = sequenceMembers
    }

    /// Stable content-derived identity key across separate imports of the same file
    /// (since each import generates a fresh UUID).
    public var sourceIdentityKey: String {
        let base = "\(source.fileName)|\(source.record)|\(measuredAtLocal ?? "")|\(sampleName)"
        if let reanalysis {
            return "\(base)|\(reanalysis.replicateKey)"
        }
        return base
    }
}
