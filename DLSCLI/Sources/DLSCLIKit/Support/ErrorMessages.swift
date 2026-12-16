import DLSAnalysis
import DLSWorkspace
import Foundation

// Adapted from SpectrumKit Packages/SpectrumCLI/Sources/SpectrumCLIKit/Support/ErrorMessages.swift.

/// Turns DLSCore's errors into sentences for the terminal. The analyzers' own
/// messages are kept and the option that supplies a missing input is added, since
/// the app's "enter it in Sample Settings" has no meaning here.
enum ErrorMessages {
    static func describe(_ error: any Error) -> String {
        switch error {
        case let error as CLIError:
            return error.message
        case let error as CumulantsAnalyzerError:
            switch error {
            case .missingViscosity:
                return "The cumulants fit needs the dispersant viscosity: pass --viscosity (mPa·s), or --use-water if the dispersant is pure water."
            case .missingRefractiveIndex:
                return "The cumulants fit needs the dispersant refractive index: pass --dispersant-ri, or --use-water if the dispersant is pure water."
            default:
                return text(error)
            }
        case let error as ContinAnalysisError:
            switch error {
            case .missingInput(let name):
                let option = switch name {
                case "temperature": "--temperature"
                case "dispersant viscosity": "--viscosity"
                case "dispersant refractive index": "--dispersant-ri"
                default: "the matching option"
                }
                return "\(error.description) Pass \(option), or --use-water if the dispersant is pure water."
            default:
                return error.description
            }
        case let error as SizeInversionError:
            return "The size fit failed: " + ModeRobustnessSweep.describe(error)
        case let error as MieConversionAnalyzerError:
            let hint = switch error {
            case .noIntensityDistribution: ""
            case .missingMaterialRefractiveIndex: " Pass --material-ri."
            case .missingMaterialAbsorption: " Pass --absorption (0 for a clear material)."
            case .missingDispersantRefractiveIndex: " Pass --dispersant-ri."
            }
            return text(error) + hint
        case let error as ZetaAnalysisError:
            let hint = switch error {
            case .missingViscosity: " Pass --viscosity."
            case .missingDielectricConstant: " Pass --dielectric-constant."
            case .missingIonicStrength: " Pass --ionic-strength (mM)."
            case .missingParticleRadius: " Pass --particle-radius (nm)."
            default: ""
            }
            return text(error) + hint
        default:
            return text(error)
        }
    }

    /// An error's own description: `LocalizedError` first, then its `description`.
    static func text(_ error: any Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        // `String(describing:)` uses `description` when the error has one.
        return String(describing: error)
    }
}
