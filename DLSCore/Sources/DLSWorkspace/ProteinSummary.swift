import DLSAnalysis
import Foundation

/// What the inspector's Protein section shows for one size record (Figma DLS Kit
/// macOS 36): the mass distribution, its main peak, and the dual-angle Aggregation
/// Index when the same sample was also measured at the other angle.
/// docs/protein.md has the method and limits.
public struct ProteinSummary: Sendable, Equatable {
    /// Mass % on the record's diameters, zero outside `range`.
    public var massPercents: [Double]
    public var diametersNanometers: [Double]
    public var range: ClosedRange<Double>
    public var mainPeak: ProteinAnalysis.MainPeak?
    /// Intensity outside `range`, left out of the mass percentages.
    public var intensityOutsideRangePercent: Double
    /// Intensity (inside the range) in classes larger than 1/q, where the mass is
    /// understated; nil when q is unknown because the dispersant index is missing.
    public var intensityBeyondRayleighPercent: Double?

    /// The summary of a record's intensity distribution, or nil when it has none.
    /// `properties` are the record's effective sample settings; the wavelength and
    /// angle fall back to 633 nm and 173° as everywhere else in the app.
    public static func make(
        _ measurement: DLSMeasurement,
        properties: SampleProperties,
        range: ClosedRange<Double> = ProteinAnalysis.defaultDisplayRange
    ) -> ProteinSummary? {
        guard let distribution = measurement.distribution,
              let intensity = distribution.intensityPercent,
              intensity.count == distribution.diametersNanometers.count,
              let mass = ProteinAnalysis.massPercents(
                  diametersNanometers: distribution.diametersNanometers,
                  intensityPercents: intensity,
                  range: range
              ) else { return nil }
        let q = properties.dispersantRefractiveIndex.map {
            ProteinAnalysis.scatteringVector(
                wavelengthNanometers: properties.wavelengthNanometers ?? 633,
                angleDegrees: properties.scatteringAngleDegrees ?? 173,
                refractiveIndex: $0
            )
        }
        return ProteinSummary(
            massPercents: mass,
            diametersNanometers: distribution.diametersNanometers,
            range: range,
            mainPeak: ProteinAnalysis.mainPeak(diametersNanometers: distribution.diametersNanometers, massPercents: mass),
            intensityOutsideRangePercent: ProteinAnalysis.intensityOutside(
                diametersNanometers: distribution.diametersNanometers, intensityPercents: intensity, range: range
            ),
            intensityBeyondRayleighPercent: q.map {
                ProteinAnalysis.intensityBeyondRayleigh(
                    diametersNanometers: distribution.diametersNanometers, intensityPercents: intensity,
                    scatteringVectorPerNanometer: $0, range: range
                )
            }
        )
    }
}

/// A back-scatter and a forward-scatter size record of one sample, and the
/// Aggregation Index between them (`ProteinAnalysis.aggregationIndex`).
public struct AggregationIndexPair: Sendable, Equatable {
    public var backward: DLSMeasurement
    public var forward: DLSMeasurement
    public var index: Double

    /// Back-scatter detection: 150° and above (173° on a Zetasizer Nano).
    public static func isBackward(_ angle: Double) -> Bool { angle >= 150 }
    /// Forward detection: 30° and below (12.8° or 13°).
    public static func isForward(_ angle: Double) -> Bool { angle <= 30 }

    /// The pair `measurement` belongs to: the nearest record in `records` (workspace
    /// order) from the same file with the same sample name, a stored angle on the
    /// other side, and a Z-average. Both angles must be stored in the files; a
    /// missing angle is not assumed, since a default of 173° would pair a record
    /// with itself. Averages are never paired, on either side.
    public static func find(for measurement: DLSMeasurement, in records: [DLSMeasurement]) -> AggregationIndexPair? {
        guard measurement.kind == .size, !measurement.origin.isAverage, let angle = measurement.sampleProperties.scatteringAngleDegrees,
              measurement.size?.zAverageNanometers != nil else { return nil }
        let wantForward: Bool
        if isBackward(angle) { wantForward = true } else if isForward(angle) { wantForward = false } else { return nil }
        let name = measurement.sampleName.trimmingCharacters(in: .whitespaces).lowercased()
        let position = records.firstIndex { $0.id == measurement.id } ?? 0
        let partners = records.enumerated().filter { _, other in
            guard other.id != measurement.id, other.kind == .size,
                  other.source.fileName == measurement.source.fileName,
                  other.sampleName.trimmingCharacters(in: .whitespaces).lowercased() == name,
                  other.size?.zAverageNanometers != nil,
                  !other.origin.isAverage,
                  let otherAngle = other.sampleProperties.scatteringAngleDegrees else { return false }
            return wantForward ? isForward(otherAngle) : isBackward(otherAngle)
        }
        guard let partner = partners.min(by: { abs($0.offset - position) < abs($1.offset - position) })?.element else { return nil }
        let backward = wantForward ? measurement : partner
        let forward = wantForward ? partner : measurement
        guard let zb = backward.size?.zAverageNanometers, let zf = forward.size?.zAverageNanometers,
              let index = ProteinAnalysis.aggregationIndex(forwardZAverage: zf, backwardZAverage: zb) else { return nil }
        return AggregationIndexPair(backward: backward, forward: forward, index: index)
    }
}
