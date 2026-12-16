import Foundation

/// One row of a zeta record's quality checks (Figma 23, Zeta quality report): what
/// was checked, the record's value, the limit it is held to, and a probable cause
/// when it misses the limit.
///
/// The limits are rules of thumb for Malvern zeta cells, not pass/fail criteria
/// from the instrument. A missed limit is a reason to look at the record, so the
/// status is `check`, never a verdict that the zeta potential is wrong.
public struct ZetaQualityCheck: Sendable, Hashable, Identifiable {
    public enum Status: Sendable, Hashable {
        case pass
        /// Outside the limit: look at the record.
        case check
        /// The file does not carry this number, so the check did not run.
        case notAvailable
    }

    public var id: String
    public var title: String
    public var value: String
    public var limit: String
    public var status: Status
    /// Why the value may be off, and what usually helps. Nil unless `status` is `check`.
    public var cause: String?

    public init(id: String, title: String, value: String, limit: String, status: Status, cause: String? = nil) {
        self.id = id
        self.title = title
        self.value = value
        self.limit = limit
        self.status = status
        self.cause = cause
    }
}

public enum ZetaQualityLimits {
    /// Above this, electrode polarization and Joule heating become likely, and the
    /// Monomodal analysis is the usual choice. Matches `QualityFlag.conductivityHighForZeta`.
    public static let maximumConductivityMilliSiemensPerCentimeter = 10.0
    public static let maximumPeakCount = 2
    /// A wider zeta distribution usually means more than one population or a
    /// sample changing during the measurement.
    public static let maximumDeviationMillivolts = 10.0
    public static let minimumRunCount = 10
}

public extension DLSMeasurement {
    /// The zeta checks for a zeta record, in the Figma order (conductivity and phase
    /// quality first). Nil for size records.
    ///
    /// Phase plot quality and count rate are listed as not available: no reader
    /// extracts Malvern's phase quality number or a zeta record's count rate yet, and
    /// a row that says so is clearer than a missing row.
    func zetaQualityChecks() -> [ZetaQualityCheck]? {
        guard kind == .zeta else { return nil }
        typealias Limits = ZetaQualityLimits
        var checks: [ZetaQualityCheck] = []

        let conductivityLimit = "≤ \(Format.number(Limits.maximumConductivityMilliSiemensPerCentimeter, digits: 0)) mS/cm"
        if let conductivity = zeta?.conductivityMilliSiemensPerCentimeter, conductivity.isFinite {
            let high = conductivity > Limits.maximumConductivityMilliSiemensPerCentimeter
            checks.append(ZetaQualityCheck(
                id: "conductivity",
                title: "Conductivity",
                value: "\(Format.number(conductivity, digits: conductivity < 1 ? 3 : 1)) mS/cm",
                limit: conductivityLimit,
                status: high ? .check : .pass,
                cause: high ? "High ionic strength: electrode polarization and heating are likely. Use the Monomodal model, or dilute in a lower-salt dispersant." : nil
            ))
        } else {
            checks.append(.missing(id: "conductivity", title: "Conductivity", limit: conductivityLimit))
        }

        checks.append(ZetaQualityCheck(
            id: "phase-quality",
            title: "Phase plot quality",
            value: zeta?.phasePlot == nil ? "Not in file" : "Not scored",
            limit: "–",
            status: .notAvailable
        ))

        let peakLimit = "≤ \(Limits.maximumPeakCount)"
        if let peaks = zeta?.peaks {
            // The files keep a fixed number of peak slots; unused ones have no area.
            let count = peaks.filter { ($0.areaPercent ?? 0) > 0 && $0.meanMillivolts.isFinite }.count
            let many = count > Limits.maximumPeakCount
            checks.append(ZetaQualityCheck(
                id: "peaks",
                title: "Peak count",
                value: "\(count)",
                limit: peakLimit,
                status: many ? .check : .pass,
                cause: many ? "Several populations, or a noisy distribution. Look at the zeta distribution and repeat the measurement." : nil
            ))
        } else {
            checks.append(.missing(id: "peaks", title: "Peak count", limit: peakLimit))
        }

        let deviationLimit = "< \(Format.number(Limits.maximumDeviationMillivolts, digits: 0)) mV"
        if let deviation = zeta?.zetaDeviationMillivolts, deviation.isFinite {
            let wide = deviation >= Limits.maximumDeviationMillivolts
            checks.append(ZetaQualityCheck(
                id: "deviation",
                title: "Zeta deviation",
                value: "\(Format.number(deviation, digits: 1)) mV",
                limit: deviationLimit,
                status: wide ? .check : .pass,
                cause: wide ? "Broad distribution: more than one population, or a sample changing during the measurement." : nil
            ))
        } else {
            checks.append(.missing(id: "deviation", title: "Zeta deviation", limit: deviationLimit))
        }

        checks.append(.missing(id: "count-rate", title: "Count rate", limit: "20–500 kcps"))

        let runLimit = "≥ \(Limits.minimumRunCount)"
        if let runs = instrument?.runCount {
            let few = runs < Limits.minimumRunCount
            checks.append(ZetaQualityCheck(
                id: "runs",
                title: "Runs",
                value: "\(runs)",
                limit: runLimit,
                status: few ? .check : .pass,
                cause: few ? "Few runs, so the mean is less certain. Malvern's automatic mode runs 10 to 100." : nil
            ))
        } else {
            checks.append(.missing(id: "runs", title: "Runs", limit: runLimit))
        }
        return checks
    }
}

extension ZetaQualityCheck {
    static func missing(id: String, title: String, limit: String) -> Self {
        Self(id: id, title: title, value: "Not in file", limit: limit, status: .notAvailable)
    }
}
