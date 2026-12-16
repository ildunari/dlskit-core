import Foundation

public enum DLSExport {
    public static func json(_ document: DLSDocument) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted,.sortedKeys]
        return try encoder.encode(document)
    }
    private static func cell(_ value: String) -> String {
        // Avoid spreadsheet formulas in instrument-provided sample names.
        let protected = value.first.map { "=+-@\t\r".contains($0) } == true ? "'"+value : value
        return "\""+protected.replacingOccurrences(of:"\"",with:"\"\"")+"\""
    }
    public static func distributionsCSV(_ document: DLSDocument) -> String {
        var lines = ["source,stream,sample,diameter_nm,intensity_percent,number_percent,volume_percent"]
        for r in document.records {
            guard let d = r.distributions else { continue }
            for k in d.diametersNM.indices {
                lines.append([cell(document.sourceName),cell(r.stream),cell(r.sampleName ?? ""),
                    String(d.diametersNM[k]),String(d.intensityPercent[k]),String(d.numberPercent[k]),
                    String(d.volumePercent[k])].joined(separator:","))
            }
        }
        return lines.joined(separator:"\n")+"\n"
    }
    public static func summariesCSV(_ document: DLSDocument) -> String {
        var lines = ["source,stream,sample,measured_at_local,temperature_c,z_average_nm,pdi"]
        for r in document.records {
            lines.append([cell(document.sourceName),cell(r.stream),cell(r.sampleName ?? ""),cell(r.measuredAtLocal),
                String(r.temperatureC),r.sizeSummary.map { String($0.zAverageNM) } ?? "",
                r.sizeSummary.map { String($0.polydispersityIndex) } ?? ""].joined(separator:","))
        }
        return lines.joined(separator:"\n")+"\n"
    }
}
