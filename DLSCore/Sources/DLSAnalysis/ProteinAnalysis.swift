import Foundation

/// Mass weighting of a protein size distribution and the dual-angle Aggregation
/// Index. docs/protein.md has the derivations, sources and limits.
public enum ProteinAnalysis {
    /// The display range of the Protein preset: the sizes its mass percentages are
    /// taken over. 0.4 nm is the Zetasizer's smallest size class; the upper end
    /// comes from the design (Figma DLS Kit macOS 36), not from a Malvern document.
    /// The manual says only that the display range limits the volume and number
    /// transforms (p. 8-26).
    public static let defaultDisplayRange: ClosedRange<Double> = 0.4...1000

    /// The mass distribution of an intensity distribution of one protein and its
    /// oligomers and aggregates.
    ///
    /// In the Rayleigh–Gans–Debye limit the light a species scatters is
    /// `Iᵢ ∝ K cᵢ Mᵢ P(q, dᵢ)` (Zimm 1948): K holds dn/dc, which is the same for
    /// every species of one protein, cᵢ is the mass concentration, Mᵢ the molar mass
    /// and P the particle form factor. With P = 1 (particles much smaller than 1/q)
    /// and compact species of equal density, Mᵢ ∝ dᵢ³, so `cᵢ ∝ Iᵢ / dᵢ³`. Classes
    /// outside `range` are left out and the rest is normalized to 100 %.
    ///
    /// P = 1 overstates the light from species comparable to 1/q (about 76 nm in
    /// diameter at 173°, 633 nm, n = 1.33), so their mass is understated and the
    /// main peak's share is an upper bound when such species are present;
    /// `intensityBeyondRayleigh` measures how much of the intensity that concerns.
    /// No refractive index is needed, unlike the Mie volume transform, because K
    /// cancels between species of one protein.
    public static func massPercents(
        diametersNanometers: [Double],
        intensityPercents: [Double],
        range: ClosedRange<Double> = defaultDisplayRange
    ) -> [Double]? {
        guard diametersNanometers.count == intensityPercents.count, !diametersNanometers.isEmpty else { return nil }
        let raw = zip(diametersNanometers, intensityPercents).map { d, i -> Double in
            guard d > 0, d.isFinite, i.isFinite, i > 0, range.contains(d) else { return 0 }
            return i / (d * d * d)
        }
        let total = raw.reduce(0, +)
        guard total > 0, total.isFinite else { return nil }
        return raw.map { 100 * $0 / total }
    }

    /// The scattering vector magnitude in 1/nm: `q = 4πn/λ · sin(θ/2)`.
    public static func scatteringVector(wavelengthNanometers: Double, angleDegrees: Double, refractiveIndex: Double) -> Double {
        4 * Double.pi * refractiveIndex / wavelengthNanometers * sin(angleDegrees * Double.pi / 360)
    }

    /// The share of intensity, in percent of the intensity inside `range`, in size
    /// classes with q·d/2 > 1, where the form factor is clearly below 1 and the
    /// mass weighting above understates mass.
    public static func intensityBeyondRayleigh(
        diametersNanometers: [Double],
        intensityPercents: [Double],
        scatteringVectorPerNanometer q: Double,
        range: ClosedRange<Double> = defaultDisplayRange
    ) -> Double {
        var inside = 0.0, beyond = 0.0
        for (d, i) in zip(diametersNanometers, intensityPercents) where d > 0 && i.isFinite && i > 0 && range.contains(d) {
            inside += i
            if q * d / 2 > 1 { beyond += i }
        }
        return inside > 0 ? 100 * beyond / inside : 0
    }

    /// The intensity outside `range`, in percent of the whole distribution.
    public static func intensityOutside(
        diametersNanometers: [Double],
        intensityPercents: [Double],
        range: ClosedRange<Double> = defaultDisplayRange
    ) -> Double {
        var total = 0.0, outside = 0.0
        for (d, i) in zip(diametersNanometers, intensityPercents) where i.isFinite && i > 0 {
            total += i
            if !range.contains(d) { outside += i }
        }
        return total > 0 ? 100 * outside / total : 0
    }

    /// The largest peak of a mass distribution: its share and mean diameter.
    public struct MainPeak: Sendable, Equatable {
        public var meanDiameterNanometers: Double
        public var massPercent: Double
        /// How many peaks the mass distribution has.
        public var peakCount: Int
    }

    /// The peak with the largest mass share. DLS alone cannot say that it is the
    /// monomer; for a protein that is mostly monomer it usually is.
    public static func mainPeak(diametersNanometers: [Double], massPercents: [Double]) -> MainPeak? {
        let peaks = SizeInversion.peaks(diametersNanometers: diametersNanometers, percent: massPercents, minimumPercent: 0.1)
        guard let main = peaks.max(by: { $0.intensityPercent < $1.intensityPercent }) else { return nil }
        return MainPeak(meanDiameterNanometers: main.meanDiameterNanometers, massPercent: main.intensityPercent, peakCount: peaks.count)
    }

    /// Malvern's dual-angle Aggregation Index, `Z_forward / Z_backward − 1`, from the
    /// Z-averages of the same sample measured with forward (12.8° or 13°) and back
    /// (173°) detection (Malvern application note AN101104, "Enhanced protein
    /// aggregation detection using dual angle dynamic light scattering", eq. 1).
    /// Large particles scatter more toward small angles, so the forward Z-average
    /// grows first as aggregates form; about zero means no difference.
    public static func aggregationIndex(forwardZAverage: Double, backwardZAverage: Double) -> Double? {
        guard forwardZAverage > 0, backwardZAverage > 0, forwardZAverage.isFinite, backwardZAverage.isFinite else { return nil }
        return forwardZAverage / backwardZAverage - 1
    }
}
