import Foundation

// Batch export (Figma 29): one report or export template over many records, written
// into a folder under a file name pattern, with progress per source file. Records a
// template has nothing for are listed as unsupported, and a file that fails is
// listed with its reason; neither stops the others. The app writes the files (PDFs
// need its renderer); this file plans the work and keeps the per-item status.

/// One source file in the batch: the row in the Items table.
public struct BatchExportItem: Sendable, Hashable, Identifiable {
    /// The source file name.
    public var fileName: String
    public var recordIDs: [DLSMeasurement.ID]
    /// The records the template has something for.
    public var supportedIDs: [DLSMeasurement.ID]
    /// Why none of the file's records can be exported, when none can.
    public var unsupportedReason: String?

    public var id: String { fileName }
}

/// One file to write and the records that go in it.
public struct BatchExportJob: Sendable, Hashable, Identifiable {
    /// The output file name, made safe, with its extension.
    public var fileName: String
    public var recordIDs: [DLSMeasurement.ID]

    public var id: String { fileName }
}

public enum BatchItemStatus: Sendable, Hashable {
    case waiting
    case running(done: Int, total: Int)
    case done
    /// Some or all records failed; the reason is the first failure's.
    case failed(String)
    case unsupported(String)

    /// "Waiting", "2 of 3", "Done", "Unsupported".
    public var title: String {
        switch self {
        case .waiting: "Waiting"
        case .running(let done, let total): "\(done) of \(total)"
        case .done: "Done"
        case .failed: "Failed"
        case .unsupported: "Unsupported"
        }
    }

    /// The fraction for the progress bar.
    public var fraction: Double {
        switch self {
        case .waiting, .unsupported: 0
        case .running(let done, let total): total > 0 ? Double(done) / Double(total) : 0
        case .done, .failed: 1
        }
    }
}

/// The batch's plan: items per source file and the files to write.
public struct BatchExportPlan: Sendable, Hashable {
    public var items: [BatchExportItem]
    public var jobs: [BatchExportJob]

    /// Groups `measurements` by source file, in order, and names an output file per
    /// supported record with `pattern`. Records whose names resolve to the same file
    /// share it: a pattern without {record} writes one file per source file, and one
    /// without {file} or {record} writes a single file.
    public init(
        measurements: [DLSMeasurement],
        supports: (DLSMeasurement) -> Bool,
        unsupportedReason: String,
        pattern: String,
        fileExtension: String,
        date: Date,
        timeZone: TimeZone = .current
    ) {
        var items: [BatchExportItem] = []
        var index: [String: Int] = [:]
        var supportedRecords: [DLSMeasurement] = []
        for m in measurements {
            let ok = supports(m)
            if ok { supportedRecords.append(m) }
            if let i = index[m.source.fileName] {
                items[i].recordIDs.append(m.id)
                if ok { items[i].supportedIDs.append(m.id) }
            } else {
                index[m.source.fileName] = items.count
                items.append(BatchExportItem(fileName: m.source.fileName, recordIDs: [m.id], supportedIDs: ok ? [m.id] : []))
            }
        }
        for i in items.indices where items[i].supportedIDs.isEmpty {
            items[i].unsupportedReason = unsupportedReason
        }
        self.items = items

        var jobs: [BatchExportJob] = []
        var jobIndex: [String: Int] = [:]
        for m in supportedRecords {
            let name = NamePattern.fileName(pattern, records: [m], date: date, fileExtension: fileExtension, timeZone: timeZone)
            // File systems on the Mac and iPad ignore case, so names that differ only
            // in case are one file.
            let key = name.lowercased()
            if let i = jobIndex[key] {
                jobs[i].recordIDs.append(m.id)
            } else {
                jobIndex[key] = jobs.count
                jobs.append(BatchExportJob(fileName: name, recordIDs: [m.id]))
            }
        }
        self.jobs = jobs
    }

    public var recordCount: Int { items.reduce(0) { $0 + $1.recordIDs.count } }
    public var supportedCount: Int { items.reduce(0) { $0 + $1.supportedIDs.count } }

    /// Why the pattern can't name files; nil when it can.
    public static func patternProblem(_ pattern: String) -> String? {
        let trimmed = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "Enter a file name pattern." }
        if trimmed.contains("/") || trimmed.contains(":") { return "A file name can't contain / or :." }
        return nil
    }

    /// `name`, or "name 2.pdf", "name 3.pdf" until it is not in `existing`
    /// (compared ignoring case). Used where a file must not be replaced.
    public static func available(_ name: String, existing: Set<String>) -> String {
        let taken = Set(existing.map { $0.lowercased() })
        guard taken.contains(name.lowercased()) else { return name }
        let stem = NamePattern.stem(of: name)
        let ext = name.count > stem.count ? String(name.dropFirst(stem.count)) : ""
        var number = 2
        while taken.contains("\(stem) \(number)\(ext)".lowercased()) { number += 1 }
        return "\(stem) \(number)\(ext)"
    }
}

/// Status per item while a batch runs. Records finish one job at a time; an item
/// is done when all its supported records are.
public struct BatchExportProgress: Sendable, Hashable {
    public private(set) var finished: Set<DLSMeasurement.ID> = []
    public private(set) var failures: [DLSMeasurement.ID: String] = [:]
    public private(set) var started = false
    /// Files written, in order.
    public private(set) var written: [String] = []

    public init() {}

    public mutating func start() { started = true }

    public mutating func finish(_ job: BatchExportJob) {
        finished.formUnion(job.recordIDs)
        written.append(job.fileName)
    }

    public mutating func fail(_ job: BatchExportJob, reason: String) {
        finished.formUnion(job.recordIDs)
        for id in job.recordIDs { failures[id] = reason }
    }

    public func status(of item: BatchExportItem) -> BatchItemStatus {
        if let reason = item.unsupportedReason { return .unsupported(reason) }
        let done = item.supportedIDs.filter(finished.contains)
        if let failed = item.supportedIDs.first(where: { failures[$0] != nil }), done.count == item.supportedIDs.count {
            return .failed(failures[failed] ?? "")
        }
        if done.count == item.supportedIDs.count { return .done }
        if !started { return .waiting }
        return done.isEmpty ? .waiting : .running(done: done.count, total: item.supportedIDs.count)
    }

    /// "Wrote 12 files. 2 records failed: …".
    public func summary(plan: BatchExportPlan) -> String {
        var text = written.count == 1 ? "Wrote 1 file." : "Wrote \(written.count) files."
        let skipped = plan.recordCount - plan.supportedCount
        if skipped > 0 { text += " \(skipped == 1 ? "1 record" : "\(skipped) records") had nothing for this template." }
        if !failures.isEmpty {
            let reasons = Set(failures.values).sorted()
            text += " \(failures.count == 1 ? "1 record" : "\(failures.count) records") failed: \(reasons.joined(separator: " "))"
        }
        return text
    }
}
