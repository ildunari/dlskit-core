import ArgumentParser
import Foundation

// Adapted from SpectrumKit Packages/SpectrumCLI/Sources/SpectrumCLIKit/SpectrumKitCommand.swift.

/// `dlskit`: the app's DLS engine (DLSCore) from the command line.
/// docs/cli.md has the full guide with examples.
public struct DLSKitCommand: ParsableCommand {
    /// The app's MARKETING_VERSION in project.yml; a test keeps them equal.
    public static let version = "0.1.5"

    public static let configuration = CommandConfiguration(
        commandName: "dlskit",
        abstract: "Read, re-analyse, check and export Malvern Zetasizer DLS data with DLSKit's engine.",
        discussion: """
        Commands read Zetasizer .dts files, ZS XPLORER .zmes files, Malvern text exports (tab- or \
        comma-separated) and the records JSON other dlskit commands print, so they \
        chain with pipes:

          dlskit import water.dts | dlskit cumulants - | dlskit info - -f table

        Analyses use the same code as the app and never change a record: each \
        re-analysis is a new record that names the one it came from. Settings the \
        file does not store (viscosity, refractive indices) are never guessed; water's \
        values are used only where the app uses them.

        Results print as JSON by default; most commands also take -f table, csv or tsv. \
        Errors go to stderr; the exit status is 1 for a failed command and 64 for a \
        mistyped command line. See docs/cli.md for every command with examples.
        """,
        version: version,
        subcommands: [
            ImportCommand.self,
            InfoCommand.self,
            CumulantsCommand.self,
            ContinCommand.self,
            ModesCommand.self,
            MieCommand.self,
            ZetaCommand.self,
            QualityCommand.self,
            ReviewCommand.self,
            ReportCommand.self,
            SubrunsCommand.self,
            ReplicatesCommand.self,
            AverageCommand.self,
            RecipeCommand.self,
            SeriesCommand.self,
            CompareCommand.self,
            ExportCommand.self,
            FormatsCommand.self,
            SkillCommand.self,
        ]
    )

    public init() {}
}
