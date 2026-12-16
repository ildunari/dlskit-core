import Foundation
import ZetasizerDLS

// dls-import FILE.dts [--json|--distributions-csv|--summaries-csv]
let usage = """
usage: dls-import FILE.dts [--json|--distributions-csv|--summaries-csv]

Note: dls-import is the legacy single-file .dts exporter and is superseded by
`dlskit` (`dlskit import`, `dlskit info`, `dlskit export`).
"""

do {
    let args = Array(CommandLine.arguments.dropFirst())
    if args.contains("--help") || args.contains("-h") {
        print(usage)
        exit(0)
    }
    guard (1...2).contains(args.count) else {
        throw DLSImportError.invalid(usage)
    }
    let mode = args.count == 2 ? args[1] : "--json"
    guard ["--json","--distributions-csv","--summaries-csv"].contains(mode) else {
        throw DLSImportError.unsupported("unknown output option \(mode)")
    }
    let document = try DTSReader.read(url:URL(fileURLWithPath:args[0]))
    switch mode {
    case "--distributions-csv": print(DLSExport.distributionsCSV(document),terminator:"")
    case "--summaries-csv": print(DLSExport.summariesCSV(document),terminator:"")
    default: FileHandle.standardOutput.write(try DLSExport.json(document)); print("")
    }
} catch {
    FileHandle.standardError.write(Data("\(error.localizedDescription)\n".utf8))
    exit(1)
}
