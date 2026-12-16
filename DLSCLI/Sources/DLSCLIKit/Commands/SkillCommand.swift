import ArgumentParser
import Foundation

/// `dlskit skill`: print or install the DLSKit Agent Skill (`SKILL.md`) and
/// optionally symlink the bundled `dlskit` binary onto `PATH`.
struct SkillCommand: ContextCommand {
    static let configuration = CommandConfiguration(
        commandName: "skill",
        abstract: "Print the dlskit Agent Skill (SKILL.md), install it for coding agents, or link the dlskit binary onto PATH.",
        discussion: """
        With no flags, prints the full Agent Skill (SKILL.md) to standard output.

          dlskit skill
          dlskit skill --install                  # writes ~/.agents/skills/dlskit/SKILL.md and links ~/.claude/skills & ~/.codex/skills when present
          dlskit skill --install ./my-skills      # writes ./my-skills/dlskit/SKILL.md
          dlskit skill --install-cli              # symlinks this dlskit binary into ~/.local/bin/dlskit
          dlskit skill --install-cli /usr/local/bin
        """
    )

    @Flag(name: .customLong("install"), help: "Install SKILL.md into <dir>/dlskit/SKILL.md (default: ~/.agents/skills) and symlink into ~/.claude/skills and ~/.codex/skills when present.")
    var install = false

    @Flag(name: .customLong("install-cli"), help: "Symlink the running dlskit binary into <bin-dir>/dlskit (default: ~/.local/bin).")
    var installCLI = false

    @Argument(help: "Optional target directory for --install (default: ~/.agents/skills) or --install-cli (default: ~/.local/bin).")
    var directory: String?

    func validate() throws {
        if !install, !installCLI, directory != nil {
            throw ValidationError("Pass --install or --install-cli before a directory path.")
        }
        if install, installCLI, directory != nil {
            throw ValidationError("Run --install DIR and --install-cli BIN_DIR separately when specifying custom directories.")
        }
    }

    func execute(in context: CLIContext) throws {
        if !install, !installCLI {
            context.write(Self.skillMarkdown)
            return
        }
        let env = ProcessInfo.processInfo.environment
        let home = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory(), isDirectory: true)
        if install {
            let targetDir = directory.map { context.url(for: $0) }
                ?? home.appendingPathComponent(".agents/skills", isDirectory: true)
            let result = try Self.installSkill(
                into: targetDir,
                home: home,
                linkAgentDirs: directory == nil
            )
            context.write("Installed dlskit skill to \(result.skillFile.path)\n")
            for link in result.symlinks {
                context.write("Linked \(link.path) -> \(result.skillDirectory.path)\n")
            }
            for warning in result.warnings {
                context.warn(warning)
            }
        }
        if installCLI {
            let binDir = directory.map { context.url(for: $0) }
                ?? home.appendingPathComponent(".local/bin", isDirectory: true)
            let executable = Self.currentExecutableURL()
            let result = try Self.installCLI(
                executable: executable,
                into: binDir,
                pathEnvironment: env["PATH"] ?? "",
                home: home
            )
            context.write("Linked \(result.symlink.path) -> \(result.target.path)\n")
            if !result.isOnPath {
                let shownDir = result.binDirectory.path.replacingOccurrences(of: home.path, with: "~")
                context.note("Add \(shownDir) to your PATH to run `dlskit` from anywhere:")
                context.note("  export PATH=\"\(result.binDirectory.path):$PATH\"")
            }
        }
    }

    // MARK: - Installation helpers (testable with custom home/PATH)

    struct SkillInstallResult {
        var skillDirectory: URL
        var skillFile: URL
        var symlinks: [URL]
        var warnings: [String] = []
    }

    static func installSkill(
        into skillsRoot: URL,
        home: URL,
        linkAgentDirs: Bool
    ) throws -> SkillInstallResult {
        let fm = FileManager.default
        let skillDir = skillsRoot.standardizedFileURL.appendingPathComponent("dlskit", isDirectory: true)
        let skillFile = skillDir.appendingPathComponent("SKILL.md")
        try FileWriting.write(Data(skillMarkdown.utf8), to: skillFile)

        var createdLinks: [URL] = []
        var warnings: [String] = []
        let resolvedRoot = skillsRoot.resolvingSymlinksInPath().standardizedFileURL
        let resolvedSkillDir = skillDir.resolvingSymlinksInPath().standardizedFileURL
        if linkAgentDirs {
            for relative in [".claude/skills", ".codex/skills"] {
                let agentSkillsDir = home.appendingPathComponent(relative, isDirectory: true)
                var isDir: ObjCBool = false
                guard fm.fileExists(atPath: agentSkillsDir.path, isDirectory: &isDir), isDir.boolValue else {
                    continue
                }
                if agentSkillsDir.resolvingSymlinksInPath().standardizedFileURL == resolvedRoot {
                    continue
                }
                let linkURL = agentSkillsDir.appendingPathComponent("dlskit")
                if (try? fm.destinationOfSymbolicLink(atPath: linkURL.path)) != nil,
                   linkURL.resolvingSymlinksInPath().standardizedFileURL == resolvedSkillDir {
                    createdLinks.append(linkURL)
                    continue
                }
                if linkURL.resolvingSymlinksInPath().standardizedFileURL == resolvedSkillDir {
                    continue
                }
                if (try? fm.destinationOfSymbolicLink(atPath: linkURL.path)) == nil,
                   fm.fileExists(atPath: linkURL.path) {
                    warnings.append("Skipped \(linkURL.path) because a non-symlink file or folder already exists.")
                    continue
                }
                try replaceSymlink(at: linkURL, destination: skillDir.path)
                createdLinks.append(linkURL)
            }
        }
        return SkillInstallResult(skillDirectory: skillDir, skillFile: skillFile, symlinks: createdLinks, warnings: warnings)
    }

    struct CLIInstallResult {
        var binDirectory: URL
        var symlink: URL
        var target: URL
        var isOnPath: Bool
    }

    static func installCLI(
        executable: URL,
        into binDirectory: URL,
        pathEnvironment: String,
        home: URL
    ) throws -> CLIInstallResult {
        let fm = FileManager.default
        let resolvedBin = binDirectory.standardizedFileURL
        let target = executable.resolvingSymlinksInPath()
        try fm.createDirectory(at: resolvedBin, withIntermediateDirectories: true)
        let linkURL = resolvedBin.appendingPathComponent("dlskit")
        if linkURL.standardizedFileURL != target.standardizedFileURL {
            try replaceSymlink(at: linkURL, destination: target.path)
        }
        let pathEntries = pathEnvironment.split(separator: ":").map { raw -> String in
            let text = String(raw)
            if text == "~" { return home.standardizedFileURL.path }
            if text.hasPrefix("~/") {
                return home.appendingPathComponent(String(text.dropFirst(2))).standardizedFileURL.path
            }
            return URL(fileURLWithPath: text).standardizedFileURL.path
        }
        let isOnPath = pathEntries.contains(resolvedBin.path)
        return CLIInstallResult(binDirectory: resolvedBin, symlink: linkURL, target: target, isOnPath: isOnPath)
    }

    private static func currentExecutableURL() -> URL {
        if let url = Bundle.main.executableURL, FileManager.default.fileExists(atPath: url.path) {
            return url.resolvingSymlinksInPath()
        }
        let raw = CommandLine.arguments.first ?? "dlskit"
        return URL(fileURLWithPath: raw).resolvingSymlinksInPath()
    }

    private static func replaceSymlink(at linkURL: URL, destination: String) throws {
        let fm = FileManager.default
        if (try? fm.destinationOfSymbolicLink(atPath: linkURL.path)) != nil {
            try fm.removeItem(at: linkURL)
        } else if fm.fileExists(atPath: linkURL.path) {
            throw CLIError("A non-symlink file already exists at \(linkURL.path). Remove it first or choose another directory.")
        }
        try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: destination)
    }

    // Keep in exact byte-for-byte sync with App/DLSKit/Resources/CLI/SKILL.md (verified by CLISkillTests).
    static let skillMarkdown = #"""
---
name: dlskit
description: Read, re-analyze, quality-check, compare, and export Malvern Zetasizer dynamic light scattering (.dts, .zmes, Malvern text exports) and SEC-DLS flow-mode data using the `dlskit` CLI bundled with DLSKit.
---

# dlskit — Dynamic Light Scattering CLI

`dlskit` runs DLSKit's `DLSCore` analysis engine from the command line. Every importer, analyzer, quality check, replicate summary, recipe runner, concentration series fit, comparison, and export uses the exact same code as the DLSKit app.

## 1. Locate or Install `dlskit`

Check for `dlskit` in this order:

1. `command -v dlskit`
2. `/Applications/DLSKit.app/Contents/Helpers/dlskit` (bundled inside the Mac app)
3. `~/Applications/DLSKit.app/Contents/Helpers/dlskit`
4. Source checkout: `swift build -c release --package-path DLSCLI` -> `DLSCLI/.build/release/dlskit`

To link the bundled binary onto PATH and install this skill for local agents:

```sh
/Applications/DLSKit.app/Contents/Helpers/dlskit skill --install-cli
dlskit skill --install
```

`dlskit formats` prints every supported reader, analysis, preset, export kind, and output format as JSON.

## 2. Scientific Guardrails (Non-Negotiable)

- **Never overwrites records.** Every analysis appends a new record with its own UUID and `reanalysis.originalID` / `reanalysis.method`. Pass `--with-originals` to keep input records alongside new results.
- **Never guesses a solvent or refractive index.** Viscosity, dispersant RI, dielectric constant, and material RI/absorption come from CLI flags, then the file. Water's viscosity/dielectric constant auto-fill only when the stored or passed dispersant is pure water (cumulants also falls back to water when no dispersant is named, noting it in the comment; zeta uses Malvern's 25 °C preset only at 25 °C). Pass explicit flags or opt in with `--use-water` (fills missing water values per applicable record; `mie --use-water` sets `dispersant-ri = 1.330` without needing temperature; `zeta --use-water` skips RI).
- **Vendor averages are never refitted.** Averages carry one member's correlogram, so `cumulants`, `contin`, and `modes` skip them with a warning (`--strict` turns skips into exit 1).
- **Stored units always.** `dlskit` always reads and writes stored units: diameter in `nm` (`d.nm`), temperature in `°C`, viscosity in `mPa·s` (`= cP`), zeta potential in `mV`, mobility in `µm·cm/V·s`, conductivity in `mS/cm`, lag time in `µs`, count rate in `kcps`. Exception: `--ionic-strength` is entered in `mM` on the CLI and stored in `mol/L`.
- **Quality checks.** Stored-number rules: intercept outside `0.85–1.0`, PdI `> 0.5` (warning) / `> 0.7` (problem), count rate `< 10 kcps` (problem), Z-average outside `--display-range`, conductivity `> 10 mS/cm` (zeta). Unread, Sequence, Flow, and other non-size/zeta records are marked `—` / `unchecked`, never `ok`.
- **Concentration series.** Concentrations parsed from sample names are suggestions (`from name`) until `--confirm-names` is passed. Mass (`mg/mL`, `% w/v`) and molar (`mM`, `M`) units are never interconverted.
- **Mode robustness (`dlskit modes`).** Measures sensitivity of CONTIN peaks across 30 regularization, lag-trim, and baseline choices — NOT a probability that a population exists.
- **Experiment comparison (`dlskit compare`).** Infers at the independent preparation level (replicate group), reports Welch or paired t-intervals with no p-values, and checks equivalence only against a pre-specified `--margin`.

## 3. Inputs, Selection, Outputs, Piping, and Exit Codes

- **Inputs:** `.dts`, `.zmes`, Malvern text exports (`.txt`, `.csv`, `.tsv`), SEC-DLS flow-mode tables (`.csv`, `.tsv`, `.txt`), directories (recursive, skipping hidden files), `dlskit` records JSON, or `-` for stdin (default when omitted).
- **Selection (shared by record commands):**
  - `--record LABEL` (repeatable: `REC3`, `Record 2`, `FILE:LABEL`, id, or name)
  - `--index N` (repeatable, 1-based position from `dlskit info`)
  - `--match TEXT` (every whitespace-separated word must match name, file, label, type, or comment)
  - `--measured-only` (excludes vendor averages and re-analyses)
- **Outputs:** Default is JSON (`--pretty` indents). Most commands accept `-f table|csv|tsv` and `-o FILE`. Tables round for display; CSV and TSV preserve full numeric precision.
- **Exit codes:** `0` success; `1` runtime/analysis failure or `--fail-on` threshold met; `64` invalid CLI usage or out-of-range option value. Errors and warnings go to `stderr`, keeping `stdout` clean for pipes.
- **JSON piping:** `import`, `cumulants`, `contin`, `mie`, `zeta`, `average`, and `recipe run` emit `dlskit.records` JSON that pipes directly into any command accepting `-`:

```sh
dlskit import runs/ --measured-only \
  | dlskit contin - --preset general-purpose --use-water \
  | dlskit mie - --material-ri 1.59 --absorption 0.001 --use-water \
  | dlskit export - --kind results -o analyzed.csv
```

## 4. Command Reference

| Command | Purpose | Key Options |
| --- | --- | --- |
| `dlskit import <inputs>` | Parse files/folders to `dlskit.records` JSON | `-f json\|table\|csv\|tsv`, selection flags |
| `dlskit info` (`records`) | Flat per-record summary table or JSON | `-f json\|table\|csv\|tsv`, selection flags |
| `dlskit cumulants` | ISO 22412 cumulants refit from correlogram | `--order second\|third`, `--fit nonlinear\|log-linear`, sample settings, `--with-originals`, `--strict` |
| `dlskit contin` | CONTIN-style intensity distribution fit | `--preset general-purpose\|narrow-modes\|protein`, `--min-size`, `--max-size`, sample settings |
| `dlskit modes` | 30-run peak robustness sweep | `--preset general-purpose\|narrow-modes\|protein`, `--min-size`, `--max-size`, sample settings |
| `dlskit mie` | Intensity -> volume & number via Mie theory | `--material-ri`, `--absorption`, `--polarization perpendicular\|parallel\|unpolarized`, sample settings |
| `dlskit zeta` | Recalculate ζ from stored mobility | `--model smoluchowski\|huckel\|henry\|henry-exact`, `--dielectric-constant`, `--ionic-strength` (mM), `--particle-radius` (nm), sample settings |
| `dlskit quality` | Stored-number quality checks per record | `--display-range LOW:HIGH`, `--min-severity note\|warning\|problem`, `--fail-on` |
| `dlskit review` | Batch quality review across repeat sets | `--exclude RECORD=REASON`, `--no-correlogram-checks`, `--fail-on incomplete\|warning\|problem`, `-f csv\|tsv` (full ledger) |
| `dlskit report` | Self-contained batch report with plots | `-f html\|pdf\|json`, `--paper letter\|a4`, `--title`, `--redact`, `--exclude`, `-o FILE` |
| `dlskit subruns` | Chronological `.dts` subrun count rates & drift | `-f json\|table\|csv\|tsv` |
| `dlskit replicates` | Replicate groups & mean/SD/RSD/min/max | `-f json\|table\|csv\|tsv` |
| `dlskit average` | Arithmetic mean record (not a refit) | `--per-group`, `--name`, `--comment`, `--with-originals` |
| `dlskit recipe` | Shared app/CLI analysis recipes | `list`, `show`, `create`, `check`, `run`, `remove`, `--library` / `$DLSKIT_RECIPES` |
| `dlskit series` | Concentration series: `D(c)=D0(1+kD c)` & transition | `--confirm-names`, `--concentration LABEL=VALUE`, `--unit`, `--y countrate\|D`, `--range LOW:HIGH`, sample settings, tidy `-f csv\|tsv` |
| `dlskit compare` | Two-arm preparation-level comparison | `--a`, `--b`, `--a-name`, `--b-name`, `--quantity z-average\|peak\|pdi\|count-rate\|zeta`, `--paired`, `--margin`, `--confidence` |
| `dlskit export` | App-identical exports & templates | `--kind results\|results-tsv\|distributions\|correlograms\|report`, `--directory`, `--template`, `--templates` / `$DLSKIT_TEMPLATES` |
| `dlskit formats` | Machine-readable capabilities manifest | `-f json\|table` |
| `dlskit skill` | Print or install this Agent Skill and CLI symlink | `--install [dir]`, `--install-cli [bin-dir]` |

**Shared sample settings:** `--temperature °C`, `--viscosity mPa·s`, `--dispersant-ri n`, `--dispersant NAME`, `--wavelength nm`, `--angle deg`, `--use-water`.

## 5. Common Workflows

### Inspect and Quality-Gate a Batch

```sh
dlskit info runs/ -f table
dlskit review runs/ --exclude 'REC3=Bubble in cuvette' --fail-on problem -f table
dlskit report runs/ --exclude 'REC3=Bubble in cuvette' -f pdf --paper letter -o batch-report.pdf
```

### Refit and Save a Reusable Recipe (Shared with the Mac App)

```sh
dlskit recipe create "PS latex" \
  --step cumulants --step contin --step mie:previous \
  --material-name "Polystyrene" --material-ri 1.59 --absorption 0.001 \
  --dispersant Water --dispersant-ri 1.330 --viscosity 0.8872
dlskit recipe check "PS latex" water.dts -f table
dlskit recipe run "PS latex" water.dts --measured-only -f table
```

Recipe steps accept `cumulants[:second|:third][:nonlinear|:log-linear]`, `contin[:general|:narrow|:protein]`, `mie[:previous][:perpendicular|:parallel|:unpolarized]`, and `zeta[:previous]`. On macOS, `dlskit recipe` reads and writes the Mac app's sandboxed `Recipes.json` automatically once the app has launched.

### Concentration Series (`kD` and Transition Concentration)

```sh
# 1. Inspect suggested concentrations from sample names first:
dlskit series SDS_0.015M_NaCl.dts -f table
# 2. Confirm and fit D(c) over dilute range, exporting clean tidy CSV:
dlskit series SDS_0.015M_NaCl.dts --confirm-names --y D --range 0.8:1.0 -f csv -o series.csv
# 3. Text exports without stored viscosity: pass --use-water or --viscosity:
dlskit series export.txt --confirm-names --use-water --y D -f json --pretty
```

### Protein Analysis and Mode Robustness

```sh
dlskit contin protein.dts --preset protein --use-water -f table
dlskit modes protein.dts --preset protein --use-water -f table
```

"""#
}
