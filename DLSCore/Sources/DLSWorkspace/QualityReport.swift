import DLSAnalysis
import Foundation

/// How much a quality flag matters. `warning` matches the manual's "check the
/// result" advice; `problem` means the stored number should not be trusted as is.
public enum QualitySeverity: Int, Sendable, Hashable, Comparable {
    case note, warning, problem

    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// A quality flag ready to show: a short title, a sentence of advice, and severity.
public struct QualityFinding: Sendable, Hashable, Identifiable {
    public var id: String
    public var title: String
    public var detail: String
    public var severity: QualitySeverity

    public init(id: String, title: String, detail: String, severity: QualitySeverity) {
        self.id = id
        self.title = title
        self.detail = detail
        self.severity = severity
    }
}

public extension DLSMeasurement {
    /// The stored-number checks from `DLSAnalysis.qualityFlags`, plus import warnings.
    /// Fit-error, dust and drift checks need the correlogram fit and count-rate
    /// trace, which arrive with the analysis code.
    func qualityFindings(displayRangeNanometers: ClosedRange<Double>? = nil) -> [QualityFinding] {
        let input = QualityInput(
            zAverageNanometers: size?.zAverageNanometers,
            polydispersityIndex: size?.polydispersityIndex,
            intercept: size?.intercept,
            countRateKilocountsPerSecond: size?.meanCountRateKilocountsPerSecond,
            displayRangeNanometers: displayRangeNanometers,
            conductivityMilliSiemensPerCentimeter: kind == .zeta ? zeta?.conductivityMilliSiemensPerCentimeter : nil
        )
        var findings = qualityFlags(input).map(QualityFinding.init(flag:))
        findings += importWarnings.enumerated().map { index, warning in
            QualityFinding(id: "import-\(index)", title: "Import note", detail: warning, severity: .note)
        }
        return findings.sorted { $0.severity > $1.severity }
    }

    /// Whether the quality checks look at this record at all. They check size and
    /// zeta results; a flow run, a molecular-weight record or a sequence record
    /// holds none of those numbers, so having no findings says nothing about it.
    var hasQualityChecks: Bool {
        flow == nil && sequenceMembers == nil && (kind == .size || kind == .zeta)
    }

    /// The most serious finding's severity, or nil when the record is clean.
    var worstQualitySeverity: QualitySeverity? {
        qualityFindings().map(\.severity).max()
    }
}

extension QualityFinding {
    init(flag: QualityFlag) {
        switch flag {
        case .interceptOutOfRange(let value):
            self.init(
                id: "intercept",
                title: "Intercept \(Format.number(value, digits: 3))",
                detail: value < 0.85
                    ? "Below 0.85: the signal is weak or noisy. Check concentration and count rate."
                    : "Above 1.0: possible multiple scattering or number fluctuations. Check concentration.",
                severity: .warning
            )
        case .polydispersityHigh(let value):
            self.init(
                id: "pdi",
                title: "PdI \(Format.number(value, digits: 3))",
                detail: "Above 0.5: the sample is broad. Rely on the distribution rather than the Z-average.",
                severity: .warning
            )
        case .polydispersityVeryHigh(let value):
            self.init(
                id: "pdi",
                title: "PdI \(Format.number(value, digits: 3))",
                detail: "Above 0.7: very broad or unsuitable for DLS. The Z-average is not meaningful.",
                severity: .problem
            )
        case .countRateLow(let value):
            self.init(
                id: "count-rate-low",
                title: "Count rate \(Format.number(value, digits: 1)) kcps",
                detail: "Below 10 kcps: too little scattering for a reliable result.",
                severity: .problem
            )
        case .countRateHigh(let value):
            self.init(
                id: "count-rate-high",
                title: "Count rate \(Format.number(value, digits: 1)) kcps",
                detail: "Above the set ceiling: the sample may be too concentrated.",
                severity: .warning
            )
        case .zAverageOutsideDisplayRange(let value):
            self.init(
                id: "range",
                title: "Z-average \(Format.number(value, digits: 1)) nm",
                detail: "Outside the display range, so the distribution may be cut off.",
                severity: .warning
            )
        case .conductivityHighForZeta(let value):
            self.init(
                id: "conductivity",
                title: "Conductivity \(Format.number(value, digits: 2)) mS/cm",
                detail: "Above 10 mS/cm: the Monomodal zeta model is suggested.",
                severity: .warning
            )
        }
    }
}

/// Locale-independent number formatting shared by the quality text and exports.
public enum Format {
    public static func number(_ value: Double, digits: Int) -> String {
        guard value.isFinite else { return "–" }
        return String(format: "%.\(digits)f", value)
    }
}

// MARK: Correlogram checks

public extension DLSMeasurement {
    /// Checks that need a fit of the correlogram: fit residuals, the baseline at
    /// long lags (where dust and aggregates show as a tail that does not settle),
    /// and a fit that is poorly determined. Runs the same cumulants fit as the
    /// Cumulants re-analysis, without its bootstrap, so it takes a few
    /// milliseconds; callers still run it off the main actor.
    ///
    /// Intercept and PdI are left to `qualityFindings`, which reads the stored
    /// numbers, so a record never shows the same flag twice. Returns nil when the
    /// record can't be fitted (no confirmed correlogram, an average, or a missing
    /// viscosity or refractive index), with the reason in `CorrelogramCheck`.
    func correlogramCheck(settings: AnalysisSettings) -> CorrelogramCheck {
        var options = CumulantsOptions()
        options.bootstrapReplicates = 0
        do {
            let fit = try CumulantsAnalyzer(options: options).fit(self, settings: settings)
            let findings = fit.result.qualityFlags.compactMap(QualityFinding.init(cumulants:))
            return .checked(findings.sorted { $0.severity > $1.severity })
        } catch {
            return .notChecked((error as? LocalizedError)?.errorDescription ?? String(describing: error))
        }
    }
}

/// The outcome of `correlogramCheck(settings:)`.
public enum CorrelogramCheck: Sendable, Hashable {
    /// The fit ran; an empty list means every check passed.
    case checked([QualityFinding])
    /// The checks could not run, and why.
    case notChecked(String)
}

extension QualityFinding {
    init?(cumulants flag: CumulantsQualityFlag) {
        let severity: QualitySeverity = flag.severity == .error ? .problem : .warning
        switch flag.code {
        case .interceptOutOfRange, .interceptAboveOne, .highPDI:
            // Covered by the stored-number checks.
            return nil
        case .negativePDI:
            self.init(id: "fit-negative-pdi", title: "Negative second cumulant",
                      detail: "The fit's PdI came out below zero. Noise or a poor fit range can cause this.", severity: severity)
        case .poorFit:
            self.init(id: "fit-residuals", title: "Poor fit",
                      detail: "The cumulants fit leaves large residuals, so the Z-average and PdI may not describe this curve. Check the Fit plot.", severity: severity)
        case .baselineOffset:
            self.init(id: "fit-baseline", title: "Baseline off",
                      detail: "The correlogram does not decay to its baseline. Dust, aggregates or sedimentation can cause this.", severity: severity)
        case .baselineNotEstablished:
            self.init(id: "fit-baseline-short", title: "No settled baseline",
                      detail: "The curve has not settled by the last lag, so baseline-dependent results may be biased. Very large particles or a short correlator range can cause this.", severity: .note)
        case .baselineDrift:
            self.init(id: "fit-drift", title: "Baseline drift",
                      detail: "The long-lag channels drift. Dust, aggregation or a changing sample during the run can cause this.", severity: severity)
        case .baselineNoise:
            self.init(id: "fit-noise", title: "Noisy baseline",
                      detail: "The long-lag channels are noisy for the signal. Dust spikes or a weak signal can cause this.", severity: severity)
        case .illConditionedFit:
            self.init(id: "fit-conditioning", title: "Poorly determined fit",
                      detail: "The fit parameters are poorly determined, so their uncertainties may be unreliable.", severity: severity)
        case .nonDecayingModel:
            self.init(id: "fit-not-decaying", title: "Fit turns upward",
                      detail: "The second-order fit stops decaying before the end of its range, which happens with broad samples. Compare with the 3rd-order fit or the size distribution.", severity: .note)
        case .bootstrapUnstable:
            self.init(id: "fit-bootstrap", title: "Unstable fit",
                      detail: flag.message, severity: severity)
        }
    }
}
