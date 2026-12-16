import DLSParser
import Foundation

/// Turns one file's bytes into workspace measurements.
///
/// The workspace codes against this protocol so the format readers can change
/// underneath it, and new instrument exports join as new importers.
public protocol MeasurementImporter: Sendable {
    func canImport(_ data: Data, fileName: String) -> Bool
    func measurements(from data: Data, fileName: String) throws -> [DLSMeasurement]
}

public enum MeasurementImportError: Error, LocalizedError, Sendable, Equatable {
    case unrecognized(String)
    case empty(String)

    public var errorDescription: String? {
        switch self {
        case .unrecognized(let name): "\(name) is not a Zetasizer .dts file, a ZS XPLORER .zmes file or a Malvern text export."
        case .empty(let name): "\(name) has no measurement records."
        }
    }
}

/// The importers the app uses, tried in order.
public enum MeasurementImport {
    // A flow table is tried before the text exports: it has no Record or Type
    // column, so the text-export reader would not take it anyway.
    public static let importers: [any MeasurementImporter] = [DTSImporter(), ZMESImporter(), FlowTableImporter(), TextExportImporter()]

    public static func measurements(from data: Data, fileName: String) throws -> [DLSMeasurement] {
        guard let importer = importers.first(where: { $0.canImport(data, fileName: fileName) }) else {
            throw MeasurementImportError.unrecognized(fileName)
        }
        let measurements = try importer.measurements(from: data, fileName: fileName)
        guard !measurements.isEmpty else { throw MeasurementImportError.empty(fileName) }
        return measurements
    }
}

// MARK: - .dts

/// Reads `.dts` files record by record with `DTSRecordDecoder` (layout and evidence in
/// docs/dts-format-spec.md). A record the decoder rejects, such as an unsupported
/// schema or measurement kind, is still listed by its stream name with the reason,
/// so nothing the user opened vanishes.
public struct DTSImporter: MeasurementImporter {
    public init() {}

    public func canImport(_ data: Data, fileName: String) -> Bool {
        data.starts(with: CompoundFile.signature)
    }

    public func measurements(from data: Data, fileName: String) throws -> [DLSMeasurement] {
        let file = try DTSMeasurementFile(data: data)
        let decoded = file.records.map { record -> (DTSRecord?, DLSMeasurement) in
            do {
                let decoded = try DTSRecordDecoder.decode(raw: record.raw, streamName: record.name)
                return (decoded, Self.measurement(decoded, fileName: fileName))
            } catch {
                var reason = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
                if let layout = DTSRecordDecoder.unmappedLayoutDescription(raw: record.raw) {
                    reason += " It was written by \(layout), a layout DLSKit has not mapped yet; sending in the file lets it be added."
                }
                return (nil, Self.unread(record.name, fileName: fileName, reason: reason))
            }
        }
        return Self.linkingEdits(decoded)
    }

    static let editedMethod = "Edited in the Zetasizer software"

    /// When a result is edited in the Zetasizer software, the file keeps the original
    /// record and gains a second one whose audit action is "Edited", with the same
    /// sample name, measurement time and correlogram. `water.dts` holds 24 records
    /// and an edited copy of each (REC25–48 of REC1–24). The copies stay in the list,
    /// marked as re-analyses of their originals, so replicate statistics count each
    /// measurement once.
    static func linkingEdits(_ records: [(DTSRecord?, DLSMeasurement)]) -> [DLSMeasurement] {
        var result = records.map(\.1)
        var linked = Set<Int>()
        for (index, (record, _)) in records.enumerated() {
            guard let record, record.metadataStrings["fileAuditAction"] == "Edited" else { continue }
            func matchesOriginal(_ candidate: Int) -> Bool {
                guard let other = records[candidate].0 else { return false }
                return other.metadataStrings["fileAuditAction"] != "Edited"
                    && other.recordType == record.recordType
                    && result[candidate].kind == result[index].kind
                    && other.sampleName == record.sampleName
                    && other.headerTimestamp == record.headerTimestamp
                    && other.operationKind == record.operationKind
                    && other.correlogram?.values == record.correlogram?.values
            }
            // Prefer an unlinked original when identical unedited records exist, but allow
            // 2nd and subsequent edits of the same acquisition to link to the same original.
            let original = records.indices.first { !linked.contains($0) && matchesOriginal($0) }
                ?? records.indices.first(where: matchesOriginal)
            if let original {
                linked.insert(original)
                // Same acquisition: the edited copy's subruns are the original's.
                result[index].subruns = result[original].subruns
            }
            result[index].reanalysis = Reanalysis(originalID: original.map { result[$0].id }, method: editedMethod)
            result[index].displayName = "\(result[index].sampleName) (edited)"
        }
        return result
    }

    /// A kind-6 record: no measurement, only the numbers of the records that follow
    /// it (a temperature sweep in the trend test file). Listed so nothing in the file
    /// vanishes, with the members named in its comment and kept in `sequenceMembers`
    /// for the records table's outline.
    static func sequence(_ record: DTSRecord, fileName: String) -> DLSMeasurement {
        let members = record.sequenceMemberRecordNumbers ?? []
        let list: String
        // Contiguous when each number is one more than the one before; checked
        // pairwise so a descending or sparse list from a damaged file can't trap
        // or build a huge range.
        if let first = members.first, let last = members.last, members.count > 2,
           zip(members, members.dropFirst()).allSatisfy({ $0 < $1 && $1 - $0 == 1 }) {
            list = "REC\(first)–REC\(last)"
        } else {
            list = members.map { "REC\($0)" }.joined(separator: ", ")
        }
        return DLSMeasurement(
            sampleName: record.sampleName.flatMap(Self.nonEmpty) ?? record.name,
            kind: .other("Sequence"),
            source: MeasurementSource(fileName: fileName, record: record.name),
            measuredAtLocal: record.headerTimestamp?.localWallTimeToSecond,
            importWarnings: record.warnings,
            comment: members.isEmpty ? "A sequence record with no members."
                : "Groups the \(members.count) measurements \(list) (a sequence such as a temperature trend).",
            sequenceMembers: members.map { "REC\($0)" }
        )
    }

    static func unread(_ stream: String, fileName: String, reason: String) -> DLSMeasurement {
        DLSMeasurement(
            // The string inventory is in byte order (the software version comes
            // before the sample name), so the stream name is the honest label.
            sampleName: stream,
            kind: .other("Unread"),
            source: MeasurementSource(fileName: fileName, record: stream),
            importWarnings: ["This record could not be decoded: \(reason)"]
        )
    }

    static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// The SOP and run settings the decoder read, for the inspector and Extract SOP.
    static func instrumentSettings(_ record: DTSRecord) -> InstrumentSettings? {
        let settings = InstrumentSettings(
            sopPath: record.sopPath.flatMap(Self.nonEmpty),
            cellType: record.cellType.flatMap(Self.nonEmpty),
            targetTemperatureCelsius: record.targetTemperatureCelsius,
            runCount: record.runCount.map(Int.init),
            runDurationSeconds: record.runDurationSeconds.map(Double.init),
            totalDurationSeconds: record.totalDurationSeconds.map(Double.init),
            subrunRejectionPercent: record.subrunRejectionPercent.map(Double.init),
            attenuator: record.attenuator.map(Int.init),
            attenuatorTransmission: record.attenuationTransmissionFactor,
            measurementPositionMillimeters: record.measurementPositionMillimeters,
            instrumentSerial: record.instrumentSerial.flatMap(Self.nonEmpty),
            softwareVersion: (record.resultSoftwareVersion ?? record.softwareVersion).flatMap(Self.nonEmpty)
        )
        return settings.isEmpty ? nil : settings
    }

    static func measurement(_ record: DTSRecord, fileName: String) -> DLSMeasurement {
        if record.recordType == .zeta { return zetaMeasurement(record, fileName: fileName) }
        if record.recordType == .sequence { return sequence(record, fileName: fileName) }
        guard record.recordType == .size else {
            // Size (kind 1) and zeta (kind 2) records are mapped; others keep their raw bytes.
            var unread = unread(record.name, fileName: fileName, reason: record.warnings.joined(separator: " "))
            unread.kind = .other("Kind \(record.measurementKindRaw.map(String.init) ?? "?")")
            return unread
        }
        func peaks(_ stored: DTSDistributionPeaks?) -> [SizeResults.Peak] {
            stored.map { stored in
                stored.meansNanometers.indices.compactMap { index -> SizeResults.Peak? in
                    let mean = stored.meansNanometers[index]
                    guard mean > 0 else { return nil }
                    return SizeResults.Peak(
                        meanNanometers: mean,
                        areaPercent: stored.percentages[safe: index],
                        widthNanometers: stored.standardDeviationsNanometers[safe: index]
                    )
                }
            } ?? []
        }
        // A vendor average stores its own Z-average, PdI and distributions, but its
        // curve and mean count rate are the first source record's, so the intercept
        // computed from that curve and the count rate are left out.
        let isAverage = record.operationKind == .average
        let size = SizeResults(
            zAverageNanometers: record.zAverageNanometers,
            polydispersityIndex: record.polydispersityIndex,
            // Malvern's "Intercept" is the linear intercept of sqrt(g2 − 1 − δ) over
            // channels 3..<11; the cheminfo text export reproduces it from its own
            // Correlation Data (DTSFormatEvidenceTests). "Measured Intercept" is the raw one.
            intercept: isAverage ? nil : record.g1LinearIntercept,
            meanCountRateKilocountsPerSecond: isAverage ? nil : record.meanCountRateKilocountsPerSecond,
            intensityPeaks: peaks(record.intensityPeaks),
            volumePeaks: peaks(record.volumePeaks),
            numberPeaks: peaks(record.numberPeaks),
            // Unlike the mean rate, an average's derived rate is the mean of its
            // sources' (DTSRecordDecoderTests checks both), so averages keep it.
            derivedCountRateKilocountsPerSecond: record.derivedCountRateKilocountsPerSecond
        )
        let distribution = record.distributions.map {
            SizeDistribution(
                diametersNanometers: $0.diametersNanometers,
                intensityPercent: $0.intensityPercent,
                volumePercent: $0.volumePercent,
                numberPercent: $0.numberPercent
            )
        }
        let correlogram = record.correlogram.map {
            Correlogram(
                lagMicroseconds: $0.lagValues,
                values: $0.values,
                interpretation: ".dts full correlogram: lag in µs, g2 − 1 with the residual baseline δ kept.",
                // µs and g2 − 1 are confirmed: refitting sqrt(g2 − 1 − δ) on these lags
                // reproduces the stored Z-average of all 222 individual records within
                // 0.05%, and the text export uses the same 192-channel µs grid.
                isValidated: $0.lagUnit == "microseconds",
                baseline: record.correlationBaseline
            )
        }
        return DLSMeasurement(
            sampleName: record.sampleName ?? record.name,
            kind: .size,
            source: MeasurementSource(fileName: fileName, record: record.name),
            measuredAtLocal: record.headerTimestamp?.localWallTimeToSecond,
            temperatureCelsius: record.temperatureCelsius,
            size: size,
            distribution: distribution,
            correlogram: correlogram,
            sampleProperties: SampleProperties(
                materialName: record.materialName.flatMap(Self.nonEmpty),
                materialRefractiveIndex: record.materialRefractiveIndex,
                materialAbsorption: record.materialAbsorption,
                dispersantName: record.dispersantName.flatMap(Self.nonEmpty),
                dispersantRefractiveIndex: record.dispersantRefractiveIndex,
                viscosityMillipascalSeconds: record.viscosityMilliPascalSeconds,
                wavelengthNanometers: record.wavelengthNanometers,
                scatteringAngleDegrees: record.scatteringAngleDegrees
            ),
            instrument: Self.instrumentSettings(record),
            importWarnings: record.warnings,
            // An instrument-made average. Its source records are named in the sample
            // comments, not linked, so the member list is empty; it is still kept out
            // of new averages like any other average.
            origin: record.operationKind == .average ? .average(of: []) : .imported,
            subruns: isAverage ? nil : subruns(record)
        )
    }

    /// The record's subruns in acquisition order, with the ones the stored
    /// correlogram was built from marked when the reconstruction succeeds.
    static func subruns(_ record: DTSRecord) -> [Subrun]? {
        guard let stored = record.subruns, !stored.isEmpty else { return nil }
        let selection = record.correlogram.flatMap { full in
            SubrunSelection.recover(
                curves: stored.map(\.correlationValues),
                countRates: stored.map(\.meanCountRateCountsPerSecond),
                storedCurve: full.values
            )
        }
        let first = stored[0].timestamp.oleValue
        return stored.enumerated().map { position, run in
            Subrun(
                index: position + 1,
                timestampLocal: run.timestamp.localWallTime,
                elapsedSeconds: (run.timestamp.oleValue - first) * 86_400,
                durationSeconds: run.durationSeconds,
                meanCountRateKilocountsPerSecond: run.meanCountRateCountsPerSecond / 1000,
                selected: selection.map { $0.contains(position) },
                correlation: run.correlationValues
            )
        }
    }
}

// MARK: - Text exports

/// Reads Malvern tab- or comma-separated exports. One file can hold several
/// tables for the same records (a summary table, then a detail table with the
/// distributions); rows describing the same record are merged.
public struct TextExportImporter: MeasurementImporter {
    public init() {}

    public func canImport(_ data: Data, fileName: String) -> Bool {
        (try? TextExport(data: data)) != nil
    }

    public func measurements(from data: Data, fileName: String) throws -> [DLSMeasurement] {
        let export = try TextExport(data: data)
        var records: [DLSMeasurement] = []
        var byRecordAndSample: [String: [Int]] = [:]
        var recordNumberForIndex: [Int: String] = [:]
        var tablesContainingIndex: [Int: Set<Int>] = [:]
        var bySampleOccurrence: [String: Int] = [:]
        for (tableIndex, table) in export.tables.enumerated() {
            let columns = ColumnLookup(table.headers)
            var occurrences: [String: Int] = [:]
            for row in table.rows.indices {
                let cells = table.rows[row]
                guard cells.contains(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { continue }
                let reader = RowReader(cells: cells, columns: columns)
                let sample = reader.string("Sample Name") ?? "Row \(row + 1)"
                let recordNumber = reader.string("Record") ?? reader.string("Record Number")
                // Merge by Record number ONLY across different tables and ONLY when the
                // sample name matches, so appended multi-file exports with repeated
                // Record 1, 2, 1, 2 never overwrite earlier distinct samples.
                let occurrence = occurrences[sample, default: 0]
                occurrences[sample] = occurrence + 1
                let sampleKey = "\(sample)|\(occurrence)"
                let existingIndex: Int?
                if let recordNumber {
                    let recordKey = "\(recordNumber)|\(sample)"
                    if let idx = byRecordAndSample[recordKey]?.first(where: { !(tablesContainingIndex[$0]?.contains(tableIndex) ?? false) }) {
                        existingIndex = idx
                    } else if let idx = bySampleOccurrence[sampleKey],
                              recordNumberForIndex[idx] == nil,
                              !(tablesContainingIndex[idx]?.contains(tableIndex) ?? false) {
                        existingIndex = idx
                    } else {
                        existingIndex = nil
                    }
                } else if let idx = bySampleOccurrence[sampleKey],
                          !(tablesContainingIndex[idx]?.contains(tableIndex) ?? false) {
                    existingIndex = idx
                } else {
                    existingIndex = nil
                }
                let index: Int
                if let existingIndex {
                    index = existingIndex
                    tablesContainingIndex[index, default: []].insert(tableIndex)
                    if let recordNumber, recordNumberForIndex[index] == nil {
                        let recordKey = "\(recordNumber)|\(sample)"
                        byRecordAndSample[recordKey, default: []].append(index)
                        recordNumberForIndex[index] = recordNumber
                        records[index].source.record = "Record \(recordNumber)"
                    }
                } else {
                    index = records.count
                    records.append(DLSMeasurement(
                        sampleName: sample,
                        kind: MeasurementKind(typeName: reader.string("Type")),
                        source: MeasurementSource(
                            fileName: fileName,
                            record: recordNumber.map { "Record \($0)" } ?? "Table \(tableIndex + 1), row \(row + 1)"
                        )
                    ))
                    tablesContainingIndex[index] = [tableIndex]
                    if let recordNumber {
                        let recordKey = "\(recordNumber)|\(sample)"
                        byRecordAndSample[recordKey, default: []].append(index)
                        recordNumberForIndex[index] = recordNumber
                    }
                    if bySampleOccurrence[sampleKey] == nil {
                        bySampleOccurrence[sampleKey] = index
                    }
                }
                Self.fill(&records[index], from: reader)
            }
        }
        return records
    }

    private static func fill(_ m: inout DLSMeasurement, from row: RowReader) {
        if let type = row.string("Type") {
            let parsedKind = MeasurementKind(typeName: type)
            if !(m.kind == .zeta && parsedKind == .size) {
                m.kind = parsedKind
            }
        }
        m.measuredAtLocal = m.measuredAtLocal ?? row.string("Measurement Date and Time")
        if m.temperatureCelsius == nil,
           let temp = row.doubleWithHeader(prefix: "T (") ?? row.doubleWithHeader(prefix: "Temperature (") {
            if let celsius = Self.temperatureCelsius(temp.value, header: temp.header) {
                m.temperatureCelsius = celsius
            } else {
                m.importWarnings.append("Temperature column \"\(temp.header)\" uses an unrecognized unit, so it was left out.")
            }
        }

        var size = m.size ?? SizeResults()
        size.zAverageNanometers = size.zAverageNanometers ?? row.double("Z-Ave (d.nm)") ?? row.double("Z-Average (d.nm)")
        size.polydispersityIndex = size.polydispersityIndex ?? row.double("PdI")
        size.intercept = size.intercept ?? row.double("Intercept") ?? row.double("Measured Intercept")
        size.meanCountRateKilocountsPerSecond = size.meanCountRateKilocountsPerSecond ?? row.double("Mean Count Rate (kcps)")
        size.derivedCountRateKilocountsPerSecond = size.derivedCountRateKilocountsPerSecond ?? row.double("Derived Count Rate (kcps)")
        // "Intensity Peak 1 (d.nm)", "Volume Peak 1 Area (Percent)", "Number Width
        // Peak 1 (d.nm)": the same three columns for each weighting.
        func peaks(_ weighting: String) -> [SizeResults.Peak] {
            (1...3).compactMap { n in
                guard let mean = row.double("\(weighting) Peak \(n) (d.nm)"), mean > 0 else { return nil }
                return SizeResults.Peak(
                    meanNanometers: mean,
                    areaPercent: row.double("\(weighting) Peak \(n) Area (Percent)"),
                    widthNanometers: row.double("\(weighting) Width Peak \(n) (d.nm)")
                )
            }
        }
        if size.intensityPeaks.isEmpty { size.intensityPeaks = peaks("Intensity") }
        if size.volumePeaks.isEmpty { size.volumePeaks = peaks("Volume") }
        if size.numberPeaks.isEmpty { size.numberPeaks = peaks("Number") }
        if size != SizeResults() { m.size = size }

        var zeta = m.zeta ?? ZetaResults()
        zeta.zetaPotentialMillivolts = zeta.zetaPotentialMillivolts ?? row.double("ZP (mV)") ?? row.double("Zeta Potential (mV)")
        zeta.zetaDeviationMillivolts = zeta.zetaDeviationMillivolts ?? row.double("Zeta Deviation (mV)") ?? row.double("ZD (mV)")
        if zeta.mobility == nil,
           let mob = row.doubleWithHeader(prefix: "Mob (") ?? row.doubleWithHeader(prefix: "Mobility (") {
            if let normalized = Self.mobilityMicrometerCmPerVoltSecond(mob.value, header: mob.header) {
                zeta.mobility = normalized
            } else {
                m.importWarnings.append("Mobility column \"\(mob.header)\" uses an unrecognized unit, so it was left out.")
            }
        }
        zeta.conductivityMilliSiemensPerCentimeter = zeta.conductivityMilliSiemensPerCentimeter
            ?? row.double("Cond (mS/cm)") ?? row.double("Conductivity (mS/cm)")
        // Every record also keeps the viscosity in `sampleProperties` (below); a zeta
        // result keeps its own copy with the dispersant values its conversion used.
        if m.kind == .zeta {
            zeta.dispersantViscosityCentipoise = zeta.dispersantViscosityCentipoise
                ?? row.double("Dispersant Viscosity (cP)") ?? row.double("Viscosity (cP)")
            zeta.dispersantDielectricConstant = zeta.dispersantDielectricConstant
                ?? row.double("Dispersant Dielectric Constant")
        }
        if zeta.distribution == nil,
           let potentials = row.array("Zeta Potentials[", warnings: &m.importWarnings),
           let intensities = row.array("Intensities[", warnings: &m.importWarnings)
        {
            if potentials.count == intensities.count {
                let mobilities = row.array("Mobilities[", warnings: &m.importWarnings)
                zeta.distribution = ZetaDistribution(
                    zetaPotentialsMillivolts: potentials,
                    intensities: intensities,
                    intensityUnit: row.arrayUnit(prefix: "Intensities["),
                    mobilities: mobilities?.count == potentials.count ? mobilities : nil
                )
            } else {
                m.importWarnings.append("The zeta distribution has \(intensities.count) values for \(potentials.count) potentials, so it was left out.")
            }
        }
        if zeta.phasePlot == nil,
           let times = row.array("Times[", warnings: &m.importWarnings),
           let phases = row.array("Phases[", warnings: &m.importWarnings)
        {
            if times.count == phases.count {
                let voltages = row.array("Voltages[", warnings: &m.importWarnings)
                let timeUnit = row.arrayUnit(prefix: "Times[")?.lowercased()
                let phaseUnit = row.arrayUnit(prefix: "Phases[")?.lowercased()
                let unitsValidated = timeUnit == "s" && phaseUnit == "rad"
                zeta.phasePlot = PhasePlot(
                    timesSeconds: times,
                    phasesRadians: phases,
                    voltages: voltages?.count == times.count ? voltages : nil,
                    interpretation: "Malvern text export: Times (s), Phases (rad), as exported.",
                    isValidated: unitsValidated
                )
            } else {
                m.importWarnings.append("The phase plot has \(phases.count) phases for \(times.count) times, so it was left out.")
            }
        }
        if zeta != ZetaResults() { m.zeta = zeta }

        // Sample settings, when the export template included them. Malvern spells
        // the absorption column "Absorbtion".
        var properties = m.sampleProperties
        properties.materialName = properties.materialName ?? row.string("Material Name")
        properties.materialRefractiveIndex = properties.materialRefractiveIndex ?? row.double("Material RI")
        properties.materialAbsorption = properties.materialAbsorption
            ?? row.double("Material Absorbtion") ?? row.double("Material Absorption")
        properties.dispersantName = properties.dispersantName ?? row.string("Dispersant Name")
        properties.dispersantRefractiveIndex = properties.dispersantRefractiveIndex ?? row.double("Dispersant RI")
        properties.viscosityMillipascalSeconds = properties.viscosityMillipascalSeconds
            ?? row.double("Dispersant Viscosity (cP)") ?? row.double("Viscosity (cP)")
        properties.dielectricConstant = properties.dielectricConstant ?? row.double("Dispersant Dielectric Constant")
        // The titrator's reading (MPT-2), in the Summary template's "pH" column.
        properties.pH = properties.pH ?? row.double("pH").flatMap { (0...14).contains($0) ? $0 : nil }
        m.sampleProperties = properties

        if m.distribution == nil, let diameters = row.array("Sizes[", warnings: &m.importWarnings) {
            func weighting(_ prefix: String, _ name: String) -> [Double]? {
                guard let values = row.array(prefix, warnings: &m.importWarnings) else { return nil }
                guard values.count == diameters.count else {
                    m.importWarnings.append("The \(name) distribution has \(values.count) values for \(diameters.count) sizes, so it was left out.")
                    return nil
                }
                return values
            }
            m.distribution = SizeDistribution(
                diametersNanometers: diameters,
                intensityPercent: weighting("Intensities[", "intensity"),
                volumePercent: weighting("Volumes[", "volume"),
                numberPercent: weighting("Numbers[", "number")
            )
        }
        if m.correlogram == nil,
           let lags = row.array("Correlation Delay Times[", warnings: &m.importWarnings),
           let values = row.array("Correlation Data[", warnings: &m.importWarnings)
        {
            if lags.count == values.count {
                m.correlogram = Correlogram(
                    lagMicroseconds: lags,
                    values: values,
                    interpretation: "Malvern text export: delay times in µs, correlation data as exported (g2 − 1).",
                    isValidated: true
                )
            } else {
                m.importWarnings.append("The correlogram has \(values.count) values for \(lags.count) delay times, so it was left out.")
            }
        }
    }
    static func headerUnit(from header: String) -> String? {
        guard let open = header.firstIndex(of: "("),
              let close = header.lastIndex(of: ")"),
              open < close else { return nil }
        let unit = header[header.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
        return unit.isEmpty ? nil : unit
    }

    static func temperatureCelsius(_ value: Double, header: String) -> Double? {
        guard let unit = headerUnit(from: header)?.lowercased() else { return nil }
        switch unit {
        case "°c", "c", "deg c", "degc", "celsius":
            return value
        case "k", "kelvin":
            return value - 273.15
        case "°f", "f", "deg f", "degf", "fahrenheit":
            return (value - 32) * 5 / 9
        default:
            return nil
        }
    }

    static func mobilityMicrometerCmPerVoltSecond(_ value: Double, header: String) -> Double? {
        guard let rawUnit = headerUnit(from: header) else { return nil }
        let normalized = rawUnit.lowercased()
            .replacingOccurrences(of: "\u{00B5}", with: "u")
            .replacingOccurrences(of: "\u{03BC}", with: "u")
            .replacingOccurrences(of: "²", with: "2")
            .filter { !" .·⋅∙*()-^".contains($0) }
        switch normalized {
        case "umcm/vs":
            return value
        case "m2/vs":
            return value * 1e8
        case "cm2/vs":
            return value * 1e4
        default:
            return nil
        }
    }
}

/// Case-insensitive header lookup, plus the numbered array columns ("Sizes[12] (d.nm)").
struct ColumnLookup: Sendable {
    private var byName: [String: Int] = [:]
    private var headers: [String]

    init(_ headers: [String]) {
        self.headers = headers
        for (index, header) in headers.enumerated() {
            let key = header.trimmingCharacters(in: .whitespaces).lowercased()
            if byName[key] == nil { byName[key] = index }
        }
    }

    func header(at index: Int) -> String {
        headers[index]
    }

    func index(_ name: String) -> Int? {
        byName[name.lowercased()]
    }

    func index(prefix: String) -> Int? {
        let prefix = prefix.lowercased()
        return headers.firstIndex { $0.lowercased().hasPrefix(prefix) }
    }

    /// Indices of `prefix[n]…` columns, ordered by n.
    func arrayIndices(prefix: String) -> [Int] {
        let prefix = prefix.lowercased()
        return headers.enumerated()
            .compactMap { index, header -> (Int, Int)? in
                let lower = header.lowercased()
                guard lower.hasPrefix(prefix) else { return nil }
                let rest = lower.dropFirst(prefix.count)
                guard let close = rest.firstIndex(of: "]"), let n = Int(rest[..<close]) else { return nil }
                return (n, index)
            }
            .sorted { $0.0 < $1.0 }
            .map(\.1)
    }
}

struct RowReader {
    var cells: [String]
    var columns: ColumnLookup

    func string(_ name: String) -> String? {
        value(at: columns.index(name))
    }

    func double(_ name: String) -> Double? {
        string(name).flatMap(parseMalvernNumber)
    }

    func double(prefix: String) -> Double? {
        value(at: columns.index(prefix: prefix)).flatMap(parseMalvernNumber)
    }

    func doubleWithHeader(prefix: String) -> (value: Double, header: String)? {
        guard let index = columns.index(prefix: prefix),
              let value = value(at: index).flatMap(parseMalvernNumber) else { return nil }
        return (value, columns.header(at: index))
    }

    func arrayUnit(prefix: String) -> String? {
        guard let firstIndex = columns.arrayIndices(prefix: prefix).first else { return nil }
        return TextExportImporter.headerUnit(from: columns.header(at: firstIndex))
    }

    /// The numbers in `prefix[n]` columns, in column order, or nil when the row has none.
    /// Empty cells at the end are trimmed (exports pad to the longest row). A gap or
    /// an unreadable cell in the middle would shift every later value against its
    /// size or lag, so the whole array is dropped with a warning instead.
    func array(_ prefix: String, warnings: inout [String]) -> [Double]? {
        var values = columns.arrayIndices(prefix: prefix).map { value(at: $0).flatMap(parseMalvernNumber) }
        while let last = values.last, last == nil {
            values.removeLast()
        }
        guard !values.isEmpty else { return nil }
        let present = values.compactMap { $0 }
        guard present.count == values.count else {
            let name = prefix.trimmingCharacters(in: CharacterSet(charactersIn: "["))
            warnings.append("\(name) has empty or unreadable cells, so it was left out.")
            return nil
        }
        return present
    }

    private func value(at index: Int?) -> String? {
        guard let index, cells.indices.contains(index) else { return nil }
        let value = cells[index].trimmingCharacters(in: .whitespaces)
        return value.isEmpty ? nil : value
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
