import DLSAnalysis
import Foundation

// Molecular weight by static light scattering (Debye plot) from the derived count
// rates of size records, a solvent and a standard, with the concentrations of the
// concentration series. The science is in DLSAnalysis/StaticLightScattering.swift;
// method, sources and limits in docs/molecular-weight.md.

/// A refractive index increment with where it comes from. dn/dc is never assumed:
/// the user types one or picks a named value.
public struct RefractiveIndexIncrementPreset: Sendable, Hashable, Codable, Identifiable {
    public var name: String
    /// mL/g.
    public var value: Double
    public var source: String

    public var id: String { name }

    public init(name: String, value: Double, source: String) {
        self.name = name
        self.value = value
        self.source = source
    }

    /// The values Malvern's application note AN060922 uses at 633 nm.
    public static let all: [RefractiveIndexIncrementPreset] = [
        RefractiveIndexIncrementPreset(name: "Protein in aqueous buffer", value: 0.185, source: "Malvern AN060922 (globular proteins)"),
        RefractiveIndexIncrementPreset(name: "Dextran in water", value: 0.140, source: "Malvern AN060922"),
        RefractiveIndexIncrementPreset(name: "Polystyrene in toluene", value: 0.110, source: "Malvern AN060922"),
    ]
}

/// Where the solvent's or the standard's count rate comes from.
public enum CountRateInput: Sendable, Hashable, Codable {
    /// Not chosen yet.
    case none
    /// A record's derived count rate.
    case record(DLSMeasurement.ID)
    /// A derived count rate in kcps the user typed.
    case typed(Double)
}

/// Everything a Debye plot needs besides the records and their concentrations.
public struct MolecularWeightSettings: Sendable, Hashable, Codable {
    /// mL/g. Required; nil refuses the analysis.
    public var refractiveIndexIncrement: Double?
    /// The preset `refractiveIndexIncrement` came from, if any, for its source.
    public var refractiveIndexIncrementPreset: String?
    public var standard: ScatteringStandard
    public var standardCountRate: CountRateInput
    public var solventCountRate: CountRateInput
    /// nil takes the records' dispersant index (user settings over the file's).
    public var solventRefractiveIndex: Double?
    /// nil takes the records' wavelength.
    public var wavelengthNanometers: Double?
    /// nil takes the records' detector angle. Used only by the shape correction.
    public var scatteringAngleDegrees: Double?
    public var shape: ParticleShapeModel

    public init(
        refractiveIndexIncrement: Double? = nil,
        refractiveIndexIncrementPreset: String? = nil,
        standard: ScatteringStandard = .toluene633,
        standardCountRate: CountRateInput = .none,
        solventCountRate: CountRateInput = .none,
        solventRefractiveIndex: Double? = nil,
        wavelengthNanometers: Double? = nil,
        scatteringAngleDegrees: Double? = nil,
        shape: ParticleShapeModel = .none
    ) {
        self.refractiveIndexIncrement = refractiveIndexIncrement
        self.refractiveIndexIncrementPreset = refractiveIndexIncrementPreset
        self.standard = standard
        self.standardCountRate = standardCountRate
        self.solventCountRate = solventCountRate
        self.solventRefractiveIndex = solventRefractiveIndex
        self.wavelengthNanometers = wavelengthNanometers
        self.scatteringAngleDegrees = scatteringAngleDegrees
        self.shape = shape
    }

    /// The record IDs used as solvent or standard, which are never sample points.
    public var referenceRecordIDs: Set<DLSMeasurement.ID> {
        var ids: Set<DLSMeasurement.ID> = []
        if case .record(let id) = standardCountRate { ids.insert(id) }
        if case .record(let id) = solventCountRate { ids.insert(id) }
        return ids
    }
}

/// One row of the Debye table.
public struct DebyeRow: Sendable, Hashable, Identifiable {
    public var recordID: DLSMeasurement.ID
    public var name: String
    /// mg/mL (g/L).
    public var concentrationMilligramsPerMilliliter: Double
    /// Derived count rate, kcps.
    public var countRate: Double
    /// Excess Rayleigh ratio, cm⁻¹.
    public var rayleighRatio: Double
    /// K·C/Rθ, mol/g.
    public var kcOverR: Double

    public var id: DLSMeasurement.ID { recordID }
}

public struct MolecularWeightResult: Sendable, Hashable {
    public struct Exclusion: Sendable, Hashable {
        public var recordID: DLSMeasurement.ID
        public var reason: String
    }

    /// The optical inputs as used, for display.
    public struct Inputs: Sendable, Hashable {
        public var refractiveIndexIncrement: Double?
        public var solventRefractiveIndex: Double?
        public var wavelengthNanometers: Double?
        public var scatteringAngleDegrees: Double?
        public var solventCountRate: Double?
        public var standardCountRate: Double?
        /// K in mol·cm²/g².
        public var opticalConstant: Double?
        /// The mean hydrodynamic radius of the plotted records, nm (Z-average / 2).
        public var hydrodynamicRadiusNanometers: Double?
        /// q in nm⁻¹.
        public var scatteringVector: Double?
    }

    public var rows: [DebyeRow]
    public var excluded: [Exclusion]
    public var inputs: Inputs
    public var fit: DebyeFit?
    /// Why there is no fit, as a sentence.
    public var error: String?
    /// Things to know about a fit that did run.
    public var notes: [String]
    /// Mw estimated from the mean hydrodynamic radius for a folded globular protein
    /// (`ProteinMassFromSize`), g/mol.
    public var massFromSize: Double?

    public var isEmpty: Bool { rows.isEmpty }
}

public enum MolecularWeightAnalysis {
    /// The Debye plot of the records `recordIDs`, each at its confirmed mass
    /// concentration in `concentrations`.
    ///
    /// Records used as solvent or standard are left out of the points. Re-analyses
    /// repeat a measurement already in the workspace and are left out; averages are
    /// left out when the set also has individual records, so no acquisition counts
    /// twice. Every point needs a derived count rate: the mean count rate depends
    /// on the attenuator and can't be compared across records.
    public static func analyze(
        _ recordIDs: [DLSMeasurement.ID],
        in workspace: Workspace,
        concentrations: ConcentrationSeries,
        settings: MolecularWeightSettings
    ) -> MolecularWeightResult {
        var excluded: [MolecularWeightResult.Exclusion] = []
        var notes: [String] = []
        let references = settings.referenceRecordIDs
        let members = workspace.measurements(recordIDs).filter { !references.contains($0.id) }
        // Records that scatter no more than the solvent can't be points, so they leave
        // before duplicates are judged and before the optics are compared.
        let solvent = countRate(settings.solventCountRate, in: workspace)
        let standard = countRate(settings.standardCountRate, in: workspace)

        // The measurements a record stands for. A re-analysis stands for the record
        // its chain of re-analyses starts from, and an average for its sources'. A
        // Zetasizer average names no sources, so it stands for its file and sample.
        let byID = Dictionary(workspace.measurements.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func root(_ id: DLSMeasurement.ID) -> DLSMeasurement.ID {
            var id = id
            var seen: Set<DLSMeasurement.ID> = []
            while seen.insert(id).inserted, let parent = byID[id]?.reanalysis?.originalID { id = parent }
            return id
        }
        func fileSampleKey(_ m: DLSMeasurement) -> String { "average:\(m.source.fileName)|\(m.sampleName)" }
        func acquisitions(_ m: DLSMeasurement) -> Set<String> {
            guard case .average(let sources) = m.origin else { return [root(m.id).uuidString] }
            if sources.isEmpty { return [fileSampleKey(m)] }
            return Set(sources.map { id in byID[id].map(acquisitions) ?? [root(id).uuidString] }.joined())
        }
        // A Zetasizer average and the records of its file and sample stand for the same
        // measurements, so each side also carries the other's key for this check.
        func referenceKeys(_ m: DLSMeasurement) -> Set<String> {
            m.origin.isAverage ? acquisitions(m) : acquisitions(m).union(["record:\(m.source.fileName)|\(m.sampleName)"])
        }
        func sampleKeys(_ m: DLSMeasurement) -> Set<String> {
            var keys = acquisitions(m)
            if case .average(let sources) = m.origin, sources.isEmpty {
                keys.insert("record:\(m.source.fileName)|\(m.sampleName)")
            } else if !m.origin.isAverage {
                keys.insert(fileSampleKey(m))
            }
            return keys
        }
        let referenceAcquisitions = Set(workspace.measurements(Array(references)).map(referenceKeys).joined())

        // First the records that could be points at all, then each measurement once.
        var eligible: [(m: DLSMeasurement, mgPerMl: Double, rate: Double)] = []
        for m in members {
            func exclude(_ reason: String) { excluded.append(.init(recordID: m.id, reason: reason)) }
            guard m.size != nil else { exclude("Not a size record."); continue }
            guard sampleKeys(m).isDisjoint(with: referenceAcquisitions) else {
                exclude("The same measurement as the solvent or standard record.")
                continue
            }
            guard let entry = concentrations[m.id] else { exclude("No concentration entered."); continue }
            guard entry.isConfirmed else { exclude("Concentration suggested from the name, not confirmed."); continue }
            guard let factor = entry.unit.factor(to: .milligramsPerMilliliter) else {
                exclude("Concentration in \(entry.unit.symbol). A Debye plot needs a mass concentration (mg/mL or % w/v).")
                continue
            }
            let c = entry.value * factor
            guard c.isFinite, c > 0 else { exclude("Concentration must be above zero. Use a solvent record for zero."); continue }
            guard let rate = m.size?.derivedCountRateKilocountsPerSecond, rate.isFinite, rate > 0 else {
                exclude("No derived count rate. The mean count rate depends on the attenuator, so it can't be compared with the solvent and standard.")
                continue
            }
            if let solventRate = solvent.value, rate <= solventRate {
                exclude("Scatters no more than the solvent (\(format(rate)) vs \(format(solventRate)) kcps).")
                continue
            }
            eligible.append((m, Double(String(format: "%.12g", c)) ?? c, rate))
        }

        // Each measurement counts once. Originals are preferred, then re-analyses,
        // then averages; within each, the selection order decides.
        func priority(_ m: DLSMeasurement) -> Int { m.origin.isAverage ? 2 : (m.reanalysis == nil ? 0 : 1) }
        var counted: Set<String> = []
        var accepted: Set<DLSMeasurement.ID> = []
        var reasons: [DLSMeasurement.ID: String] = [:]
        for m in eligible.map(\.m).enumerated().sorted(by: { (priority($0.element), $0.offset) < (priority($1.element), $1.offset) }).map(\.element) {
            let keys = acquisitions(m)
            if keys.isDisjoint(with: counted) {
                counted.formUnion(keys)
                // An individual record also stands in for a Zetasizer average of its file and sample.
                if !m.origin.isAverage { counted.insert(fileSampleKey(m)) }
                accepted.insert(m.id)
            } else if m.origin.isAverage {
                reasons[m.id] = "An average repeats records already counted."
            } else if let r = m.reanalysis, priority(m) == 1,
                      eligible.contains(where: { $0.m.reanalysis == nil && !$0.m.origin.isAverage && keys.contains(root($0.m.id).uuidString) }) {
                reasons[m.id] = "A re-analysis (\(r.method)) repeats a measurement already counted."
            } else {
                reasons[m.id] = "Another result of the same measurement is already counted."
            }
        }
        var candidates: [(m: DLSMeasurement, mgPerMl: Double, rate: Double)] = []
        for candidate in eligible {
            if accepted.contains(candidate.m.id) {
                candidates.append(candidate)
            } else {
                excluded.append(.init(recordID: candidate.m.id, reason: reasons[candidate.m.id] ?? "Repeats a measurement already counted."))
            }
        }

        // Optics from the records unless the user set them.
        let properties = candidates.map { workspace.effectiveProperties(of: $0.m) }
        let sharedIndex = settings.solventRefractiveIndex ?? common(properties.map(\.dispersantRefractiveIndex), tolerance: 1e-3)
        let sharedWavelength = settings.wavelengthNanometers ?? common(properties.map(\.wavelengthNanometers), tolerance: 0.5)
        let angle = settings.scatteringAngleDegrees ?? common(properties.map(\.scatteringAngleDegrees), tolerance: 0.5)
        var rh = meanRadius(candidates.map(\.m))

        var inputs = MolecularWeightResult.Inputs(
            refractiveIndexIncrement: settings.refractiveIndexIncrement,
            solventRefractiveIndex: sharedIndex,
            wavelengthNanometers: sharedWavelength,
            scatteringAngleDegrees: angle,
            solventCountRate: solvent.value,
            standardCountRate: standard.value,
            hydrodynamicRadiusNanometers: rh
        )
        var massFromSize = rh.flatMap { ProteinMassFromSize.molarMass(hydrodynamicRadiusNanometers: $0) }

        func refuse(_ message: String) -> MolecularWeightResult {
            MolecularWeightResult(rows: [], excluded: excluded, inputs: inputs, fit: nil, error: message, notes: notes, massFromSize: massFromSize)
        }
        guard let dndc = settings.refractiveIndexIncrement, dndc.isFinite, dndc != 0 else {
            return refuse("Enter dn/dc for the sample in this solvent, or choose a named value.")
        }
        guard let n0 = sharedIndex, n0 >= 1, n0.isFinite else {
            return refuse(settings.solventRefractiveIndex == nil && !properties.isEmpty
                ? "The records disagree on the dispersant refractive index or don't store one. Enter the solvent's index."
                : "Enter the solvent's refractive index.")
        }
        guard let lambda = sharedWavelength, lambda > 0, lambda.isFinite else {
            return refuse("The records don't share a laser wavelength. Enter it.")
        }
        // No stored angle at all is allowed (it only matters for the shape correction),
        // but records that disagree, or only some of which store one, need an entry.
        if angle == nil, properties.contains(where: { $0.scatteringAngleDegrees != nil }) {
            return refuse("The records disagree on the detector angle or don't all store one. Enter it, or plot records measured at one angle.")
        }
        if let angle, !(angle > 0 && angle < 180) {
            return refuse("The detector angle must be between 0° and 180°.")
        }
        guard let solventRate = solvent.value else { return refuse(solvent.problem ?? "Choose the solvent's count rate.") }
        guard let standardRate = standard.value else { return refuse(standard.problem ?? "Choose the standard's count rate.") }
        // Count rates compare only on one instrument, cell and measurement position: the
        // derived rate corrects for the attenuator, not for detector gain or geometry.
        let instruments = candidates.compactMap { $0.m.instrument }
        let serials = Set(instruments.compactMap(\.instrumentSerial))
        if serials.count > 1 {
            return refuse("The records come from more than one instrument (\(serials.sorted().joined(separator: ", "))). Plot one instrument's records.")
        }
        let cells = Set(instruments.compactMap(\.cellType))
        if cells.count > 1 {
            return refuse("The records were measured in different cell types (\(cells.sorted().joined(separator: ", "))). Plot one cell type's records.")
        }
        let positions = instruments.compactMap(\.measurementPositionMillimeters)
        if let low = positions.min(), let high = positions.max(), high - low > 0.01 {
            return refuse("The records were measured at different positions (\(format(low)) to \(format(high)) mm). Plot records from one position.")
        }
        // A Debye plot assumes one temperature: dn/dc, the solvent's index and the
        // count rates all move with it. Records a few degrees apart still plot, with a note.
        let sampleTemperatures = candidates.compactMap { $0.m.temperatureCelsius }.filter(\.isFinite)
        if let low = sampleTemperatures.min(), let high = sampleTemperatures.max(), high - low > 1 {
            notes.append("The samples were measured at \(format(low)) to \(format(high)) °C. dn/dc and the scattering change with temperature, so plot records from one temperature.")
        }
        let overriddenSamples = candidates.filter { c in
            guard let entered = workspace.sampleSettings(for: c.m.id).temperatureCelsius, entered.isFinite,
                  let stored = c.m.temperatureCelsius, stored.isFinite else { return false }
            return abs(entered - stored) > 0.05
        }
        if !overriddenSamples.isEmpty {
            notes.append("Sample Settings override the measured temperature on \(overriddenSamples.count == 1 ? "1 sample record" : "\(overriddenSamples.count) sample records"); the Debye plot compares the stored count rates as measured.")
        }
        // One measurement can't be both references, whichever of its results was chosen.
        if let a = solvent.record, let b = standard.record,
           !referenceKeys(a).isDisjoint(with: sampleKeys(b)) || !referenceKeys(b).isDisjoint(with: sampleKeys(a)) {
            return refuse("The solvent and the standard are the same measurement. Choose a record for each.")
        }
        // A reference record measured with other optics gives the wrong Rayleigh ratio.
        // Its stored index must also be the liquid the calculation assumes: the solvent's
        // n0, or the standard's own index (0.005 allows for dispersion between lines).
        let expectedIndex = ["solvent": n0, "standard": settings.standard.refractiveIndex]
        for (role, reference) in [("solvent", solvent.record), ("standard", standard.record)] {
            guard let reference else { continue }
            let optics = workspace.effectiveProperties(of: reference)
            if let n = optics.dispersantRefractiveIndex, let expected = expectedIndex[role], abs(n - expected) > 0.005 {
                return refuse("The \(role) record stores a refractive index of \(format(n)) but the \(role) here is \(format(expected)). Choose a \(role) record of the same liquid, or correct the index.")
            }
            if let w = optics.wavelengthNanometers, abs(w - lambda) > 0.5 {
                return refuse("The \(role) record was measured at \(format(w)) nm but the samples at \(format(lambda)) nm. Choose a \(role) measured with the same laser, or type its count rate.")
            }
            if let a = optics.scatteringAngleDegrees, let angle, abs(a - angle) > 0.5 {
                return refuse("The \(role) record was measured at \(format(a))° but the samples at \(format(angle))°. Choose a \(role) measured at the same angle, or type its count rate.")
            }
            // The references must match the samples' instrument, cell and position too.
            let samples = candidates.map(\.m)
            if let serial = reference.instrument?.instrumentSerial,
               let other = samples.compactMap({ $0.instrument?.instrumentSerial }).first(where: { $0 != serial }) {
                return refuse("The \(role) record comes from instrument \(serial) but samples from \(other). Choose a \(role) measured on the same instrument, or type its count rate.")
            }
            if let cell = reference.instrument?.cellType,
               let other = samples.compactMap({ $0.instrument?.cellType }).first(where: { $0 != cell }) {
                return refuse("The \(role) record was measured in \(cell) but samples in \(other). Choose a \(role) measured in the same cell type, or type its count rate.")
            }
            if let position = reference.instrument?.measurementPositionMillimeters,
               let other = samples.compactMap({ $0.instrument?.measurementPositionMillimeters }).first(where: { abs($0 - position) > 0.01 }) {
                return refuse("The \(role) record was measured at position \(format(position)) mm but samples at \(format(other)) mm. Choose a \(role) measured at the same position, or type its count rate.")
            }
            if let t = reference.temperatureCelsius,
               let other = samples.compactMap(\.temperatureCelsius).first(where: { abs($0 - t) > 1 }) {
                notes.append("The \(role) record was measured at \(format(t)) °C but samples at \(format(other)) °C. Scattering of the \(role) changes with temperature.")
            }
            if let entered = workspace.sampleSettings(for: reference.id).temperatureCelsius, entered.isFinite,
               let stored = reference.temperatureCelsius, stored.isFinite, abs(entered - stored) > 0.05 {
                notes.append("Sample Settings override the \(role) record's temperature (\(format(stored)) → \(format(entered)) °C); its stored count rate was measured at \(format(stored)) °C.")
            }
        }
        guard standardRate > 0 else { return refuse("The standard's count rate must be above zero.") }
        let r = settings.standard
        guard r.rayleighRatioPerCentimeter > 0, r.refractiveIndex >= 1 else {
            return refuse("The standard needs a positive Rayleigh ratio and a refractive index of 1 or more.")
        }
        if abs(r.wavelengthNanometers - lambda) > 1 {
            notes.append("The standard's Rayleigh ratio is for \(format(r.wavelengthNanometers)) nm but the laser is \(format(lambda)) nm. Enter the standard's value at \(format(lambda)) nm.")
        }

        let k = StaticLightScattering.opticalConstant(solventRefractiveIndex: n0, refractiveIndexIncrement: dndc, wavelengthNanometers: lambda)
        inputs.opticalConstant = k
        var rows: [DebyeRow] = []
        for candidate in candidates {
            let rTheta = StaticLightScattering.rayleighRatio(
                sampleCountRate: candidate.rate, solventCountRate: solventRate, standardCountRate: standardRate,
                standard: r, solventRefractiveIndex: n0
            )
            guard rTheta > 0 else {
                excluded.append(.init(recordID: candidate.m.id, reason: "Scatters no more than the solvent (\(format(candidate.rate)) vs \(format(solventRate)) kcps)."))
                continue
            }
            let c = candidate.mgPerMl / 1000
            rows.append(DebyeRow(
                recordID: candidate.m.id,
                name: candidate.m.displayName,
                concentrationMilligramsPerMilliliter: candidate.mgPerMl,
                countRate: candidate.rate,
                rayleighRatio: rTheta,
                kcOverR: k * c / rTheta
            ))
        }
        rows.sort { $0.concentrationMilligramsPerMilliliter < $1.concentrationMilligramsPerMilliliter }

        // The size comes only from the records left on the plot.
        let plotted = Set(rows.map(\.recordID))
        rh = meanRadius(candidates.map(\.m).filter { plotted.contains($0.id) })
        inputs.hydrodynamicRadiusNanometers = rh
        massFromSize = rh.flatMap { ProteinMassFromSize.molarMass(hydrodynamicRadiusNanometers: $0) }

        // P(θ) from the DLS size, when a shape is chosen.
        var formFactor = 1.0
        let theta = angle ?? 173
        let q = StaticLightScattering.scatteringVector(refractiveIndex: n0, wavelengthNanometers: lambda, angleDegrees: theta)
        inputs.scatteringVector = q
        if settings.shape != .none {
            if let rh {
                formFactor = settings.shape.formFactor(hydrodynamicRadius: rh, scatteringVector: q)
                if angle == nil {
                    notes.append("The records don't store a detector angle, so the shape correction assumes 173°.")
                }
                if formFactor < 0.9 {
                    notes.append("The shape correction changes Mw by \(format((1 / formFactor - 1) * 100)) %. A single angle can't confirm the shape, so treat Mw as an estimate.")
                }
            } else {
                notes.append("No Z-average to estimate the shape correction from, so P(θ) = 1.")
            }
        } else if let rh, rh > 15 {
            notes.append("The mean hydrodynamic radius is \(format(rh)) nm. Above about 15 nm the scattering depends on angle, so P(θ) = 1 underestimates Mw; choose a shape.")
        }

        let points = rows.map { DebyePoint(concentrationGramsPerMilliliter: $0.concentrationMilligramsPerMilliliter / 1000, kcOverR: $0.kcOverR) }
        do {
            let fit = try DebyeAnalysis.fit(points, formFactor: formFactor)
            return MolecularWeightResult(rows: rows, excluded: excluded, inputs: inputs, fit: fit, error: nil, notes: notes, massFromSize: massFromSize)
        } catch {
            return MolecularWeightResult(rows: rows, excluded: excluded, inputs: inputs, fit: nil,
                                         error: (error as? LocalizedError)?.errorDescription ?? "The Debye plot could not be fitted.",
                                         notes: notes, massFromSize: massFromSize)
        }
    }

    /// A count rate and, when it can't be had, why.
    private static func countRate(_ input: CountRateInput, in workspace: Workspace) -> (value: Double?, problem: String?, record: DLSMeasurement?) {
        switch input {
        case .none:
            return (nil, nil, nil)
        case .typed(let value):
            guard value.isFinite, value >= 0 else { return (nil, "A typed count rate must be 0 or more.", nil) }
            return (value, nil, nil)
        case .record(let id):
            guard let m = workspace[id: id] else { return (nil, "The chosen record is no longer in the workspace.", nil) }
            guard let rate = m.size?.derivedCountRateKilocountsPerSecond, rate.isFinite else {
                return (nil, "\(m.displayName) has no derived count rate. Type its count rate instead.", m)
            }
            guard rate >= 0 else { return (nil, "\(m.displayName) has a negative derived count rate.", m) }
            return (rate, nil, m)
        }
    }

    /// The value every record shares, or nil when one lacks it or they disagree,
    /// so one record's optics are never applied to another.
    private static func common(_ values: [Double?], tolerance: Double) -> Double? {
        guard let first = values.first ?? nil,
              values.allSatisfy({ $0.map { abs($0 - first) <= tolerance } ?? false }) else { return nil }
        return first
    }

    /// Half the mean Z-average of `records`, in nm.
    private static func meanRadius(_ records: [DLSMeasurement]) -> Double? {
        let radii = records.compactMap { $0.size?.zAverageNanometers }.filter { $0 > 0 && $0.isFinite }.map { $0 / 2 }
        return radii.isEmpty ? nil : radii.reduce(0, +) / Double(radii.count)
    }

    private static func format(_ value: Double) -> String {
        let rounded = Double(String(format: "%.3g", value)) ?? value
        return rounded == rounded.rounded() && abs(rounded) < 1e15 ? String(Int(rounded)) : String(rounded)
    }
}
