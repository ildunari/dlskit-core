import Foundation

/// One peak of a stored zeta potential distribution.
public struct ZetaPeak: Sendable, Hashable, Codable {
    public var meanMillivolts: Double
    public var areaPercent: Double?
    /// The peak's standard deviation, in mV.
    public var widthMillivolts: Double?

    public init(meanMillivolts: Double, areaPercent: Double? = nil, widthMillivolts: Double? = nil) {
        self.meanMillivolts = meanMillivolts
        self.areaPercent = areaPercent
        self.widthMillivolts = widthMillivolts
    }
}

/// A zeta potential distribution as the instrument stored it: intensity against
/// zeta potential, and the same bins as mobility when the file has them.
public struct ZetaDistribution: Sendable, Hashable, Codable {
    public var zetaPotentialsMillivolts: [Double]
    public var intensities: [Double]
    /// What the intensities are measured in, such as "kcps". Nil when the file does
    /// not say; the values are then relative and are not rescaled.
    public var intensityUnit: String?
    /// Mobility in µm·cm/(V·s) for each bin, when stored.
    public var mobilities: [Double]?

    public init(zetaPotentialsMillivolts: [Double], intensities: [Double],
                intensityUnit: String? = nil, mobilities: [Double]? = nil) {
        self.zetaPotentialsMillivolts = zetaPotentialsMillivolts
        self.intensities = intensities
        self.intensityUnit = intensityUnit
        self.mobilities = mobilities
    }
}

/// A phase plot (phase of the scattered light against time) from an M3-PALS zeta
/// measurement, as stored. The phase is not unwrapped or rescaled.
public struct PhasePlot: Sendable, Hashable, Codable {
    public var timesSeconds: [Double]
    public var phasesRadians: [Double]
    /// The applied field or voltage trace on the same times, when stored.
    public var voltages: [Double]?
    /// A further stored channel on the same times whose meaning is unknown (the
    /// `.dts` phase plot has one), kept as stored.
    public var auxiliary: [Double]?
    /// Where the arrays came from and how sure the units are.
    public var interpretation: String
    /// True when the time and phase units are confirmed (the file names them).
    public var isValidated: Bool

    public init(timesSeconds: [Double], phasesRadians: [Double], voltages: [Double]? = nil,
                auxiliary: [Double]? = nil, interpretation: String, isValidated: Bool) {
        self.timesSeconds = timesSeconds
        self.phasesRadians = phasesRadians
        self.voltages = voltages
        self.auxiliary = auxiliary
        self.interpretation = interpretation
        self.isValidated = isValidated
    }
}
