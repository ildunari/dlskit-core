import DLSWorkspace
import Foundation

/// Where `dlskit export --template` finds export templates: `--templates`, else the
/// `DLSKIT_TEMPLATES` environment variable, else the app's own `Templates.json`,
/// which sits beside `Recipes.json` (`RecipeLibraryLocation`).
enum TemplateLibraryLocation {
    static let environmentKey = "DLSKIT_TEMPLATES"

    static func url(option: String?, in context: CLIContext, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let option { return context.url(for: option) }
        if let path = environment[environmentKey], !path.isEmpty { return context.url(for: path) }
        return RecipeLibraryLocation.defaultURL(environment: environment)
            .deletingLastPathComponent()
            .appendingPathComponent("Templates.json")
    }

    /// The library at `url`; an empty one (the starters only) when the file does not exist.
    static func load(_ url: URL) throws -> TemplateLibraryFile {
        guard FileManager.default.fileExists(atPath: url.path) else { return TemplateLibraryFile() }
        return try TemplateLibraryFile.decode(Data(contentsOf: url))
    }

    /// A template named on the command line: a `.json` file path, or a saved or
    /// built-in template's id or name. A file that exists wins.
    static func template(_ reference: String, library: URL, in context: CLIContext) throws -> ExportTemplate {
        let file = context.url(for: reference)
        let looksLikePath = reference.lowercased().hasSuffix(".json") || reference.contains("/")
        if looksLikePath, FileManager.default.fileExists(atPath: file.path) {
            return try ExportTemplate.decode(Data(contentsOf: file))
        }
        do {
            return try load(library).exportTemplate(named: reference)
        } catch TemplateLookupError.notFound where looksLikePath {
            throw CLIError("No template file at \(file.path), and no saved template named \(reference).")
        }
    }
}
