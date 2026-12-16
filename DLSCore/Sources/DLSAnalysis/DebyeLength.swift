import Foundation

/// One dissolved ionic species. Concentration is mol/L (M), not mM or mol/m³.
/// Include every ion, including counterions; a neutral species contributes zero.
public struct ElectrolyteIon: Sendable, Equatable {
    public var concentrationMolesPerLiter: Double
    public var valence: Int

    public init(concentrationMolesPerLiter: Double, valence: Int) {
        self.concentrationMolesPerLiter = concentrationMolesPerLiter
        self.valence = valence
    }
}

/// Debye screening length for a dilute electrolyte in a continuum dispersant.
///
/// `I = ½ Σ cᵢ zᵢ²`, with c and I in mol/L, and
/// `κ² = 2 e² N_A (1000 I) / (ε₀ εᵣ k_B T)`.
/// See IUPAC, Delgado et al. (2005), DOI: 10.1351/pac200577101753.
/// Zero ionic strength is represented by κ = 0 and an infinite Debye length.
/// Ionic activities, surface conductivity, and charge balance are not inferred.
public struct DebyeLength: Sendable, Equatable {
    /// κ in m⁻¹. Zero represents the unscreened limiting case.
    public let inverseMeters: Double
    /// Nil when a measured/specified length was supplied directly.
    public let ionicStrengthMolesPerLiter: Double?

    public var meters: Double { inverseMeters == 0 ? .infinity : 1 / inverseMeters }
    public var nanometers: Double { inverseMeters == 0 ? .infinity : 1e9 / inverseMeters }

    public init(
        ions: [ElectrolyteIon],
        temperatureCelsius: Double = 25,
        relativePermittivity: Double = 78.5
    ) throws {
        let strength = try Self.ionicStrengthMolesPerLiter(ions: ions)
        try self.init(
            ionicStrengthMolesPerLiter: strength,
            temperatureCelsius: temperatureCelsius,
            relativePermittivity: relativePermittivity
        )
    }

    public init(
        ionicStrengthMolesPerLiter: Double,
        temperatureCelsius: Double = 25,
        relativePermittivity: Double = 78.5
    ) throws {
        try ElectrokineticConstants.validateTemperature(temperatureCelsius)
        try ElectrokineticConstants.validatePermittivity(relativePermittivity)
        guard ionicStrengthMolesPerLiter.isFinite, ionicStrengthMolesPerLiter >= 0 else {
            throw ZetaPotentialError.invalidIonicStrength
        }
        self.ionicStrengthMolesPerLiter = ionicStrengthMolesPerLiter
        if ionicStrengthMolesPerLiter == 0 {
            inverseMeters = 0
            return
        }

        // Logs keep finite extreme inputs from overflowing intermediate products.
        let c = ElectrokineticConstants.self
        let logCoefficient = log(2_000 * c.avogadro * c.elementaryCharge * c.elementaryCharge
            / (c.vacuumPermittivity * c.boltzmann))
        let logKappa = 0.5 * (logCoefficient + log(ionicStrengthMolesPerLiter)
            - log(relativePermittivity) - log(temperatureCelsius + 273.15))
        let kappa = exp(logKappa)
        guard kappa.isFinite, kappa > 0, (1 / kappa).isFinite, (1e9 / kappa).isFinite else {
            throw ZetaPotentialError.unrepresentableResult
        }
        inverseMeters = kappa
    }

    /// Supply an independently known κ⁻¹. Positive infinity selects κ = 0.
    public init(nanometers: Double) throws {
        guard nanometers > 0, nanometers.isFinite || nanometers == .infinity else {
            throw ZetaPotentialError.invalidDebyeLength
        }
        let kappa = nanometers == .infinity ? 0 : 1e9 / nanometers
        guard kappa.isFinite,
              nanometers == .infinity || (kappa > 0 && (1 / kappa).isFinite && (1e9 / kappa).isFinite)
        else { throw ZetaPotentialError.unrepresentableResult }
        inverseMeters = kappa
        ionicStrengthMolesPerLiter = nil
    }

    /// Dimensionless κa. Supply the particle **radius**, not diameter.
    public func kappaA(particleRadiusNanometers: Double) throws -> Double {
        guard particleRadiusNanometers.isFinite, particleRadiusNanometers > 0 else {
            throw ZetaPotentialError.invalidParticleRadius
        }
        return particleRadiusNanometers / nanometers
    }

    /// Computes analytical ionic strength without imposing electroneutrality.
    public static func ionicStrengthMolesPerLiter(ions: [ElectrolyteIon]) throws -> Double {
        var sum = 0.0
        var compensation = 0.0
        for (index, ion) in ions.enumerated() {
            guard ion.concentrationMolesPerLiter.isFinite, ion.concentrationMolesPerLiter >= 0 else {
                throw ZetaPotentialError.invalidIonConcentration(index: index)
            }
            let charge = Double(ion.valence)
            let term = ion.concentrationMolesPerLiter * (charge * charge / 2)
            guard term.isFinite else { throw ZetaPotentialError.unrepresentableResult }
            // Compensated addition retains small species in a multicomponent buffer.
            let adjusted = term - compensation
            let updated = sum + adjusted
            guard updated.isFinite else { throw ZetaPotentialError.unrepresentableResult }
            compensation = (updated - sum) - adjusted
            sum = updated
        }
        return sum
    }
}

enum ElectrokineticConstants {
    // CODATA 2018 ε₀, pinned for reproducible reference fixtures.
    // k_B, e, and N_A are exact in the 2019 SI.
    static let vacuumPermittivity = 8.8541878128e-12 // F/m
    static let boltzmann = 1.380649e-23 // J/K
    static let elementaryCharge = 1.602176634e-19 // C
    static let avogadro = 6.02214076e23 // mol⁻¹

    static func validateTemperature(_ celsius: Double) throws {
        guard celsius.isFinite, celsius > -273.15, (celsius + 273.15).isFinite else {
            throw ZetaPotentialError.invalidTemperature
        }
    }

    static func validatePermittivity(_ value: Double) throws {
        guard value.isFinite, value > 0 else { throw ZetaPotentialError.invalidRelativePermittivity }
    }
}
