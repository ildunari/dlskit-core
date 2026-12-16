import DLSWorkspace
import Foundation

// Adapted from SpectrumKit Packages/SpectrumCLI/Sources/SpectrumCLIKit/Support/RecipeLibraryLocation.swift.

/// Where `dlskit recipe` finds the recipe library: `--library`, else the
/// `DLSKIT_RECIPES` environment variable, else the app's own `Recipes.json`.
enum RecipeLibraryLocation {
    static let environmentKey = "DLSKIT_RECIPES"

    static func url(option: String?, in context: CLIContext, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let option { return context.url(for: option) }
        if let path = environment[environmentKey], !path.isEmpty { return context.url(for: path) }
        return defaultURL(environment: environment)
    }

    /// The Mac app is sandboxed, so its library is inside its container; the CLI
    /// uses the container once the app has made it (on first launch), even before
    /// any recipe is saved, so app and command line share one file.
    /// Elsewhere (Linux) it follows the XDG data folder.
    static func defaultURL(environment: [String: String]) -> URL {
        let home = URL(fileURLWithPath: environment["HOME"] ?? NSHomeDirectory(), isDirectory: true)
        #if os(macOS)
        let container = home.appendingPathComponent("Library/Containers/com.ildunari.DLSKit", isDirectory: true)
        if FileManager.default.fileExists(atPath: container.path) {
            return container.appendingPathComponent("Data/Library/Application Support/DLSKit/Recipes.json")
        }
        return home.appendingPathComponent("Library/Application Support/DLSKit/Recipes.json")
        #else
        let data = environment["XDG_DATA_HOME"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".local/share", isDirectory: true)
        return data.appendingPathComponent("DLSKit/Recipes.json")
        #endif
    }

    /// The library at `url`; an empty one when the file does not exist yet.
    static func load(_ url: URL) throws -> RecipeLibraryFile {
        guard FileManager.default.fileExists(atPath: url.path) else { return RecipeLibraryFile() }
        return try RecipeLibraryFile.decode(Data(contentsOf: url))
    }

    /// Re-reads the library, applies `change` and writes it back atomically, so a
    /// recipe the app saved a moment ago is not lost.
    static func modify(_ url: URL, _ change: (inout RecipeLibraryFile) throws -> Void) throws {
        var library = try load(url)
        try change(&library)
        try FileWriting.write(library.encoded(), to: url)
    }

    /// A recipe named on the command line: a `.json` file path, or a saved recipe's
    /// id or name.
    /// A file that exists wins; otherwise the library is asked, so a saved name like
    /// "Water/ethanol" still works.
    static func recipe(_ reference: String, library: URL, in context: CLIContext) throws -> AnalysisRecipe {
        let file = context.url(for: reference)
        let looksLikePath = reference.lowercased().hasSuffix(".json") || reference.contains("/")
        if looksLikePath, FileManager.default.fileExists(atPath: file.path) {
            return try AnalysisRecipe.decode(Data(contentsOf: file))
        }
        do {
            return try load(library).recipe(named: reference)
        } catch RecipeLookupError.notFound where looksLikePath {
            throw CLIError("No recipe file at \(file.path), and no saved recipe named \(reference).")
        }
    }
}
