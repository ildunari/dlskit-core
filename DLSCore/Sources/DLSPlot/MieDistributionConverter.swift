import DLSAnalysis

/// Mie conversion of an intensity distribution to volume or number weighting, for
/// homogeneous spheres measured at one detector angle. The optics must describe the
/// measurement: the sample's refractive index and absorption, the dispersant index,
/// the laser wavelength and the detector angle (173° backscatter or 90° on a Zetasizer).
///
/// Volume and number are renormalized to 100 %. A bin whose particles scatter nothing
/// at the detector angle carries no information, so it is left at zero rather than
/// failing the whole curve.
public struct MieDistributionConverter: SizeDistributionConverting {
    public var optics: MieOptics

    public init(optics: MieOptics) {
        self.optics = optics
    }

    /// Polystyrene latex in water with a 633 nm laser at 173°: the Zetasizer default
    /// setup and a stand-in for previews. Real records need their own optics.
    public static let polystyreneInWater = MieDistributionConverter(optics: MieOptics(
        particleRefractiveIndex: MieComplex(real: 1.59, imaginary: 0.001),
        dispersantRefractiveIndex: 1.330,
        wavelengthNanometers: 633,
        scatteringAngleDegrees: 173,
        polarization: .perpendicular
    ))

    public func convert(_ distribution: DistributionSeries, to weighting: SizeWeighting) throws -> [Double] {
        let basis: DistributionBasis
        switch weighting {
        case .intensity: return distribution.intensityPercent
        case .volume: basis = .volume
        case .number: basis = .number
        }
        guard distribution.diametersNanometers.count == distribution.intensityPercent.count else {
            throw DistributionConversionError.lengthMismatch(
                diameters: distribution.diametersNanometers.count,
                weights: distribution.intensityPercent.count
            )
        }
        guard !distribution.diametersNanometers.isEmpty else { return [] }
        for (index, diameter) in distribution.diametersNanometers.enumerated() {
            guard diameter.isFinite && diameter > 0 else {
                throw DistributionConversionError.invalidDiameter(index: index)
            }
        }
        for (index, weight) in distribution.intensityPercent.enumerated() {
            guard weight.isFinite && weight >= 0 else {
                throw DistributionConversionError.invalidWeight(index: index)
            }
        }
        guard distribution.intensityPercent.contains(where: { $0 > 0 }) else {
            return distribution.intensityPercent.map { _ in 0 }
        }
        return try DistributionConverter.convert(
            diametersNanometers: distribution.diametersNanometers,
            weights: distribution.intensityPercent,
            from: .intensity,
            to: basis,
            optics: optics,
            options: DistributionConversionOptions(unobservableBinPolicy: .omit)
        ).percents
    }
}
