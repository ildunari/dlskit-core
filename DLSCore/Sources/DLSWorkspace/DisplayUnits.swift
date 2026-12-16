import Foundation

// Settings > Units (Figma 32): the units and decimals people read values in.
// Records keep their stored units (nm, °C, mV, µm·cm/V·s, mS/cm); these types only
// convert a stored number for display, so nothing here changes a record, a file or a
// CSV export.

/// The unit sizes are shown in. Sizes are stored in nanometres.
public enum SizeUnit: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case nanometers
    case micrometers

    public var id: Self { self }

    /// "nm" or "µm": the picker title, and the unit after a plain size.
    public var symbol: String {
        switch self {
        case .nanometers: "nm"
        case .micrometers: "µm"
        }
    }

    /// A hydrodynamic diameter as the Zetasizer labels it: "d.nm" or "d.µm".
    public var diameterSymbol: String { "d.\(symbol)" }

    /// Stored nanometres times this.
    var factor: Double {
        switch self {
        case .nanometers: 1
        case .micrometers: 1e-3
        }
    }

    /// Decimals added under Automatic, so a size keeps the resolution it has in nm:
    /// 102.0 nm reads 0.1020 µm, not 0.1 µm.
    var extraDigits: Int {
        switch self {
        case .nanometers: 0
        case .micrometers: 3
        }
    }
}

/// The unit electrophoretic mobility is shown in. Mobility is stored in µm·cm/(V·s),
/// Malvern's unit, which is the same number as 10⁻⁸ m²/(V·s): only the label changes.
public enum MobilityUnit: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case micrometerCentimeterPerVoltSecond
    case tenToMinusEightSquareMeterPerVoltSecond

    public var id: Self { self }

    public var symbol: String {
        switch self {
        case .micrometerCentimeterPerVoltSecond: "µm·cm/V·s"
        case .tenToMinusEightSquareMeterPerVoltSecond: "10⁻⁸ m²/V·s"
        }
    }

    /// For the records table's narrow column header, as the Zetasizer Records view
    /// writes it: "µmcm/Vs".
    public var compactSymbol: String {
        switch self {
        case .micrometerCentimeterPerVoltSecond: "µmcm/Vs"
        case .tenToMinusEightSquareMeterPerVoltSecond: "10⁻⁸m²/Vs"
        }
    }
}

/// The unit temperatures are shown in. Temperatures are stored in °C.
public enum TemperatureUnit: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case celsius
    case kelvin

    public var id: Self { self }

    public var symbol: String {
        switch self {
        case .celsius: "°C"
        case .kelvin: "K"
        }
    }

    /// Added to a stored °C value.
    var offset: Double {
        switch self {
        case .celsius: 0
        case .kelvin: 273.15
        }
    }
}

/// The unit conductivity is shown in. Conductivity is stored in mS/cm.
public enum ConductivityUnit: String, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case milliSiemensPerCentimeter
    case microSiemensPerCentimeter

    public var id: Self { self }

    public var symbol: String {
        switch self {
        case .milliSiemensPerCentimeter: "mS/cm"
        case .microSiemensPerCentimeter: "µS/cm"
        }
    }

    /// Stored mS/cm times this.
    var factor: Double {
        switch self {
        case .milliSiemensPerCentimeter: 1
        case .microSiemensPerCentimeter: 1000
        }
    }

    /// Decimals taken away under Automatic: 0.512 mS/cm reads 512 µS/cm.
    var removedDigits: Int {
        switch self {
        case .milliSiemensPerCentimeter: 0
        case .microSiemensPerCentimeter: 3
        }
    }
}

/// Decimals shown after the point. Automatic is each value's own precision, the one
/// DLSKit has always used (`WorkspaceExport.formatted`).
public enum DecimalPlaces: Int, Sendable, Hashable, CaseIterable, Codable, Identifiable {
    case automatic = -1
    case zero = 0
    case one = 1
    case two = 2
    case three = 3
    case four = 4

    public var id: Self { self }

    public var title: String {
        self == .automatic ? "Automatic" : String(rawValue)
    }

    /// The fixed count, or nil for Automatic.
    public var fixed: Int? {
        self == .automatic ? nil : rawValue
    }
}

/// How one kind of value goes from its stored unit to the shown one:
/// `shown = stored × factor + offset`.
public struct DisplayConversion: Sendable, Hashable {
    /// What follows the number ("d.µm", "K"), or "" for a ratio such as PdI.
    public var symbol: String
    public var factor: Double
    public var offset: Double
    /// Decimals under Automatic.
    public var automaticDigits: Int
    /// Whether a fixed Decimal places setting applies. PdI and the intercept are
    /// ratios read to three decimals, so they keep their own precision: at 0
    /// decimals every PdI would read 0.
    public var followsDecimalPlaces: Bool

    public init(symbol: String, factor: Double = 1, offset: Double = 0, automaticDigits: Int, followsDecimalPlaces: Bool = true) {
        self.symbol = symbol
        self.factor = factor
        self.offset = offset
        self.automaticDigits = automaticDigits
        self.followsDecimalPlaces = followsDecimalPlaces
    }

    /// A stored value in the shown unit.
    public func value(_ stored: Double) -> Double {
        stored * factor + offset
    }

    /// A difference (an SD, a peak width) in the shown unit. It scales but never
    /// shifts: an SD of 0.5 °C is 0.5 K, not 273.65 K.
    public func difference(_ stored: Double) -> Double {
        stored * factor
    }

    /// A shown value back in the stored unit, for a field the user types into.
    public func stored(_ shown: Double) -> Double {
        (shown - offset) / factor
    }
}

/// The units and decimals chosen in Settings > Units. The default is what DLSKit has
/// always shown, so `DisplayUnits.standard` reproduces today's text exactly.
public struct DisplayUnits: Sendable, Hashable, Codable {
    public var sizeUnit: SizeUnit
    public var mobilityUnit: MobilityUnit
    public var temperatureUnit: TemperatureUnit
    public var conductivityUnit: ConductivityUnit
    public var decimalPlaces: DecimalPlaces

    public static let standard = DisplayUnits()

    public init(
        sizeUnit: SizeUnit = .nanometers,
        mobilityUnit: MobilityUnit = .micrometerCentimeterPerVoltSecond,
        temperatureUnit: TemperatureUnit = .celsius,
        conductivityUnit: ConductivityUnit = .milliSiemensPerCentimeter,
        decimalPlaces: DecimalPlaces = .automatic
    ) {
        self.sizeUnit = sizeUnit
        self.mobilityUnit = mobilityUnit
        self.temperatureUnit = temperatureUnit
        self.conductivityUnit = conductivityUnit
        self.decimalPlaces = decimalPlaces
    }

    // MARK: Conversions

    /// A diameter: Z-average, a peak's size or width, D10/D50/D90.
    public var size: DisplayConversion {
        DisplayConversion(symbol: sizeUnit.diameterSymbol, factor: sizeUnit.factor, automaticDigits: 1 + sizeUnit.extraDigits)
    }

    /// Zeta potential, which has one unit.
    public var zetaPotential: DisplayConversion {
        DisplayConversion(symbol: "mV", automaticDigits: 1)
    }

    public var mobility: DisplayConversion {
        DisplayConversion(symbol: mobilityUnit.symbol, automaticDigits: 3)
    }

    public var temperature: DisplayConversion {
        DisplayConversion(symbol: temperatureUnit.symbol, offset: temperatureUnit.offset, automaticDigits: 1)
    }

    public var conductivity: DisplayConversion {
        DisplayConversion(symbol: conductivityUnit.symbol, factor: conductivityUnit.factor,
                          automaticDigits: max(0, 3 - conductivityUnit.removedDigits))
    }

    public var countRate: DisplayConversion {
        DisplayConversion(symbol: "kcps", automaticDigits: 1)
    }

    /// PdI and intercept: no unit, three decimals whatever Decimal places says.
    public var ratio: DisplayConversion {
        DisplayConversion(symbol: "", automaticDigits: 3, followsDecimalPlaces: false)
    }

    public func conversion(for kind: SummaryValue) -> DisplayConversion {
        switch kind {
        case .zAverage: size
        case .polydispersity, .intercept: ratio
        case .countRate: countRate
        case .zetaPotential: zetaPotential
        case .conductivity: conductivity
        case .temperature: temperature
        }
    }

    // MARK: Text

    /// Decimals for `conversion` under the chosen Decimal places.
    public func digits(_ conversion: DisplayConversion) -> Int {
        guard conversion.followsDecimalPlaces, let fixed = decimalPlaces.fixed else { return conversion.automaticDigits }
        return fixed
    }

    /// The number alone in the shown unit: "0.1020".
    public func number(_ stored: Double, as conversion: DisplayConversion) -> String {
        Format.number(conversion.value(stored), digits: digits(conversion))
    }

    /// A difference (SD, width) alone in the shown unit; see `DisplayConversion.difference`.
    public func spread(_ stored: Double, as conversion: DisplayConversion) -> String {
        Format.number(conversion.difference(stored), digits: digits(conversion))
    }

    /// The number and its unit: "0.1020 d.µm", or the number alone for a ratio.
    public func text(_ stored: Double, as conversion: DisplayConversion) -> String {
        let shown = number(stored, as: conversion)
        return conversion.symbol.isEmpty ? shown : "\(shown) \(conversion.symbol)"
    }

    public func number(_ stored: Double, _ kind: SummaryValue) -> String {
        number(stored, as: conversion(for: kind))
    }

    public func spread(_ stored: Double, _ kind: SummaryValue) -> String {
        spread(stored, as: conversion(for: kind))
    }

    public func text(_ stored: Double, _ kind: SummaryValue) -> String {
        text(stored, as: conversion(for: kind))
    }

    /// The unit after `kind`, "" for a ratio. `SummaryValue.unit` under `standard`.
    public func unit(_ kind: SummaryValue) -> String {
        conversion(for: kind).symbol
    }
}

// MARK: Trend

public extension DisplayUnits {
    /// How a trend's x values convert: temperature follows the setting; time and
    /// record order have no unit to change.
    func conversion(for axis: TrendAxis) -> DisplayConversion? {
        axis == .temperature ? temperature : nil
    }

    func conversion(for quantity: TrendQuantity) -> DisplayConversion {
        switch quantity {
        case .zAverage: size
        case .polydispersity: ratio
        case .meanCountRate, .derivedCountRate: countRate
        case .zetaPotential: zetaPotential
        }
    }

    /// The axis title with its unit. `TrendAxis.label` under `standard`.
    func label(_ axis: TrendAxis) -> String {
        axis == .temperature ? "\(axis.title) (\(temperatureUnit.symbol))" : axis.label
    }

    /// The x unit for readouts. `TrendAxis.unit` under `standard`.
    func unit(_ axis: TrendAxis) -> String {
        axis == .temperature ? temperatureUnit.symbol : axis.unit
    }

    /// The y axis title with its unit. `TrendQuantity.label` under `standard`.
    func label(_ quantity: TrendQuantity) -> String {
        quantity == .zAverage ? "\(quantity.title) (\(sizeUnit.diameterSymbol))" : quantity.label
    }

    /// `points` in the shown units. Every conversion is a positive scale and an
    /// offset, so order along x and the onset (baseline + 3 SD) land on the same
    /// records as in stored units.
    func points(_ points: [TrendPoint], x axis: TrendAxis, y quantity: TrendQuantity) -> [TrendPoint] {
        let x = conversion(for: axis)
        let y = conversion(for: quantity)
        return points.map { point in
            TrendPoint(id: point.id, x: x?.value(point.x) ?? point.x, y: y.value(point.y))
        }
    }
}

// MARK: Replicate statistics

public extension ReplicateSummary.Row {
    /// `meanText` in the chosen units: "0.1020 ± 0.0028 d.µm".
    func meanText(in units: DisplayUnits) -> String {
        let s = statistics
        var text = units.number(s.mean, value)
        if let sd = s.standardDeviation { text += " ± \(units.spread(sd, value))" }
        let unit = units.unit(value)
        if !unit.isEmpty { text += " \(unit)" }
        return text
    }

    /// `rangeText` in the chosen units.
    func rangeText(in units: DisplayUnits) -> String {
        "\(units.number(statistics.minimum, value)) – \(units.number(statistics.maximum, value))"
    }
}
