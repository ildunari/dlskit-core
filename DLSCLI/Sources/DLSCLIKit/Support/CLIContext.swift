import ArgumentParser
import Foundation
#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

// Adapted from SpectrumKit Packages/SpectrumCLI/Sources/SpectrumCLIKit/Support/CLIContext.swift.

/// Where a command reads standard input and writes its output.
///
/// The live context uses the process's stdin, stdout and stderr. Tests build one
/// that captures the output instead, so they can run commands in process.
public final class CLIContext {
    private let readInput: () -> Data
    private var cachedInput: Data?
    private let writeOutput: (Data) -> Void
    private let writeError: (Data) -> Void
    /// Relative paths resolve against this folder.
    public let workingDirectory: URL

    public init(
        workingDirectory: URL,
        readInput: @escaping () -> Data,
        writeOutput: @escaping (Data) -> Void,
        writeError: @escaping (Data) -> Void
    ) {
        self.workingDirectory = workingDirectory
        self.readInput = readInput
        self.writeOutput = writeOutput
        self.writeError = writeError
    }

    /// The process's own standard streams and current directory.
    public static func live() -> CLIContext {
        CLIContext(
            workingDirectory: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true),
            // A terminal on stdin means nothing was piped in; reading would wait
            // for typing, so report "no input" instead.
            readInput: { isatty(STDIN_FILENO) == 1 ? Data() : FileHandle.standardInput.readDataToEndOfFile() },
            writeOutput: { FileHandle.standardOutput.write($0) },
            writeError: { FileHandle.standardError.write($0) }
        )
    }

    /// All of standard input. Read once; later calls return the same bytes.
    public func standardInput() -> Data {
        if let cachedInput { return cachedInput }
        let data = readInput()
        cachedInput = data
        return data
    }

    public func write(_ data: Data) {
        writeOutput(data)
    }

    public func write(_ text: String) {
        writeOutput(Data(text.utf8))
    }

    /// A note for the person running the command, kept out of the data on stdout.
    public func warn(_ message: String) {
        writeError(Data("warning: \(message)\n".utf8))
    }

    /// A status or confirmation line on stderr without a "warning:" prefix,
    /// kept out of stdout data streams.
    public func note(_ message: String) {
        writeError(Data("\(message)\n".utf8))
    }

    public func url(for path: String) -> URL {
        let expanded = (path as NSString).expandingTildeInPath
        if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded) }
        return workingDirectory.appendingPathComponent(expanded)
    }
}

/// A command that does its work against a `CLIContext`, so tests can run it with
/// captured streams. `run()` uses the live process streams.
public protocol ContextCommand: ParsableCommand {
    func execute(in context: CLIContext) throws
}

extension ContextCommand {
    public mutating func run() throws {
        try perform(in: .live())
    }

    /// Runs the command and rewrites DLSCore errors as readable `CLIError`s.
    public func perform(in context: CLIContext) throws {
        do {
            try execute(in: context)
        } catch let error as ValidationError {
            throw error
        } catch let error as ExitCode {
            throw error
        } catch let error as CleanExit {
            throw error
        } catch {
            throw CLIError(ErrorMessages.describe(error))
        }
    }
}

/// A failure with a message written for the person running the command. The
/// argument parser prints it on stderr and exits with status 1.
public struct CLIError: Error, LocalizedError, CustomStringConvertible {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String { message }
    public var errorDescription: String? { message }
}
