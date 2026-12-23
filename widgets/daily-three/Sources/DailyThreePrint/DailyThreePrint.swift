import Darwin
import Foundation

@main
struct DailyThreePrint {
    static let usage = """
        daily-three-print printers
        daily-three-print preview --plan FILE --output PDF [paper options]
        daily-three-print enable --printer QUEUE --time HH:MM [--days daily|weekdays|mon,wed,fri]
                                [--inbox FOLDER] [--media CUPS_MEDIA] [paper options]
        daily-three-print status
        daily-three-print disable

        Paper options
          --paper letter|a4|thermal-2|thermal-3|thermal-4   Default is letter.
          --roll-width-mm WIDTH   Override the thermal profile's nominal width.
          --roll-length-mm LENGTH Match a fixed thermal media length if needed.
          --include-backlog       Add categorized tasks and writing space.
        """

    static func main() {
        do {
            try run(Array(CommandLine.arguments.dropFirst()))
        } catch {
            FileHandle.standardError.write(Data(("Daily Three: \(error.localizedDescription)\n").utf8))
            exit(1)
        }
    }

    static func run(_ arguments: [String]) throws {
        let agent = PrintAgent()
        let paperKeys: Set<String> = ["--paper", "--roll-width-mm", "--roll-length-mm"]
        let paperFlags: Set<String> = ["--include-backlog"]
        switch arguments.first {
        case nil, "help", "--help", "-h":
            print(usage)
        case "printers" where arguments.count == 1:
            let result = try command("/usr/bin/lpstat", ["-p"])
            print(result.output.trimmingCharacters(in: .whitespacesAndNewlines))
        case "preview":
            let options = try Options(arguments.dropFirst(), keys: paperKeys.union(["--plan", "--output"]), flags: paperFlags)
            let plan = try ApprovedPlan.load(from: path(options.require("--plan")))
            let output = try path(options.require("--output"))
            guard output.pathExtension.lowercased() == "pdf" else { throw PrintError("Choose a preview filename ending in .pdf.") }
            let media = try options.layout().render(plan, to: output)
            print("Preview saved to \(output.path) (\(media)).")
        case "enable":
            let settings: Set<String> = ["--printer", "--time", "--days", "--inbox", "--media"]
            let options = try Options(arguments.dropFirst(), keys: paperKeys.union(settings), flags: paperFlags)
            let printer = try options.require("--printer")
            let schedule = try PrintSchedule(time: options.require("--time"), days: options.values["--days"] ?? "daily")
            let layout = try options.layout()
            let media = options.values["--media"]
            guard printer.range(of: #"^[A-Za-z0-9_][A-Za-z0-9_.-]*$"#, options: .regularExpression) != nil,
                  media.map({ $0.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil }) ?? true else {
                throw PrintError("Use the queue name from printers and a single media name from lpoptions.")
            }
            try PrintQueue.macOS.check(printer)
            let inbox = try agent.approvedFolder(options.values["--inbox"])
            let configuration = PrintConfiguration(schedule: schedule, inbox: inbox.path, printer: printer, media: media, layout: layout)
            try agent.enable(configuration)
            print("Daily Three printing is on at \(schedule.description).")
            print("Approved plans folder \(inbox.path)")
        case "status" where arguments.count == 1:
            try agent.showStatus()
        case "disable" where arguments.count == 1:
            try agent.disable()
            print("Daily Three printing is off.")
        case "tick" where arguments.count == 1:
            try agent.tick()
        default:
            throw PrintError("Check the command and arguments. Run daily-three-print --help for examples.")
        }
    }
}

private struct Options {
    var values: [String: String] = [:]
    var flags: Set<String> = []

    init(_ items: ArraySlice<String>, keys: Set<String>, flags allowedFlags: Set<String>) throws {
        var arguments = items.makeIterator()
        while let argument = arguments.next() {
            guard values[argument] == nil, !flags.contains(argument) else {
                throw PrintError("\(argument) was supplied twice.")
            }
            if allowedFlags.contains(argument) {
                flags.insert(argument)
            } else if keys.contains(argument), let value = arguments.next(), !value.hasPrefix("--"), !value.isEmpty {
                values[argument] = value
            } else {
                throw PrintError("Unexpected option or missing value for \(argument).")
            }
        }
    }

    func require(_ key: String) throws -> String {
        guard let value = values[key] else { throw PrintError("Missing \(key).") }
        return value
    }

    func layout() throws -> PrintLayout {
        guard let paper = Paper(rawValue: values["--paper"] ?? "letter") else {
            throw PrintError("Choose letter, a4, thermal-2, thermal-3, or thermal-4.")
        }
        func millimeters(_ key: String) throws -> Double? {
            guard let value = values[key] else { return nil }
            guard let number = Double(value), number.isFinite else { throw PrintError("\(key) needs a number in millimeters.") }
            return number
        }
        return try PrintLayout(paper: paper, widthMM: millimeters("--roll-width-mm"), lengthMM: millimeters("--roll-length-mm"),
                               includeBacklog: flags.contains("--include-backlog"))
    }
}

private func path(_ string: String) -> URL {
    URL(fileURLWithPath: (string as NSString).expandingTildeInPath).standardizedFileURL
}

private struct PrintAgent {
    private let files = FileManager.default
    private let label = "local.daily-three.print"
    private var home: URL { files.homeDirectoryForCurrentUser }
    private var folder: URL { home.appendingPathComponent("Library/Application Support/Daily Three", isDirectory: true) }
    private var preferences: URL { folder.appendingPathComponent("print-settings.json") }
    private var receipts: URL { folder.appendingPathComponent("jobs", isDirectory: true) }
    private var agentFile: URL { home.appendingPathComponent("Library/LaunchAgents/\(label).plist") }
    private var domain: String { "gui/\(getuid())" }
    private var loaded: Bool { (try? command("/bin/launchctl", ["print", "\(domain)/\(label)"]).status) == 0 }
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }

    func approvedFolder(_ customPath: String?) throws -> URL {
        let iCloud = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        let fallback = iCloud.appendingPathComponent("Daily Three/Approved", isDirectory: true)
        let inbox = customPath.map(path) ?? fallback
        if customPath == nil, files.fileExists(atPath: iCloud.path) {
            try files.createDirectory(at: inbox, withIntermediateDirectories: true)
        }
        var isDirectory: ObjCBool = false
        guard files.fileExists(atPath: inbox.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw PrintError("Choose an existing approved-plans folder with --inbox or enable iCloud Drive on the Mac.")
        }
        _ = try files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return inbox
    }

    func enable(_ configuration: PrintConfiguration) throws {
        try withLock {
            let executable = folder.appendingPathComponent("daily-three-print")
            let source = path(CommandLine.arguments[0]).resolvingSymlinksInPath()
            if executable != source {
                try Data(contentsOf: source).write(to: executable, options: .atomic)
                try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: executable.path)
            }
            let plist: [String: Any] = [
                "Label": label,
                "ProgramArguments": [executable.path, "tick"],
                "RunAtLoad": true,
                "StartCalendarInterval": configuration.schedule.launchTimes,
                "StandardErrorPath": folder.appendingPathComponent("print-errors.log").path,
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try files.createDirectory(at: agentFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try stop()
            try JSONEncoder().encode(configuration).write(to: preferences, options: .atomic)
            try data.write(to: agentFile, options: .atomic)
            do {
                let result = try command("/bin/launchctl", ["bootstrap", domain, agentFile.path])
                guard result.status == 0 else {
                    throw PrintError("macOS could not load the print schedule. \(result.output.trimmingCharacters(in: .whitespacesAndNewlines))")
                }
            } catch {
                try files.removeItem(at: agentFile)
                throw error
            }
        }
    }

    func disable() throws {
        try withLock { try stop() }
    }

    func showStatus() throws {
        guard loaded else {
            print("Daily Three printing is off.")
            return
        }
        let configuration = try loadConfiguration()
        print("Daily Three printing is on at \(configuration.schedule.description).")
        print("Printer \(configuration.printer) · \(configuration.layout.paper.rawValue)")
        let job = PrintJob(folder: receipts, queue: .macOS)
        if let record = try job.record(for: localDay(Date(), calendar: calendar)) {
            print(record.message)
        } else {
            print("No job recorded for today.")
        }
    }

    func tick() throws {
        try withLock {
            guard files.fileExists(atPath: agentFile.path), files.fileExists(atPath: preferences.path) else { return }
            try files.createDirectory(at: receipts, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let job = PrintJob(folder: receipts, queue: .macOS)
            try job.run(loadConfiguration(), calendar: calendar)
        }
    }

    private func loadConfiguration() throws -> PrintConfiguration {
        try JSONDecoder().decode(PrintConfiguration.self, from: Data(contentsOf: preferences))
    }

    private func stop() throws {
        if loaded {
            let result = try command("/bin/launchctl", ["bootout", "\(domain)/\(label)"])
            guard result.status == 0 else { throw PrintError("macOS could not stop the print schedule. \(result.output)") }
        }
        if files.fileExists(atPath: agentFile.path) { try files.removeItem(at: agentFile) }
    }

    private func withLock<T>(_ work: () throws -> T) throws -> T {
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let descriptor = open(folder.appendingPathComponent("print.lock").path, O_CREAT | O_RDWR, 0o600)
        guard descriptor >= 0 else { throw PrintError("Could not open the print helper’s lock file.") }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else { throw PrintError("Could not lock the print schedule.") }
        defer { flock(descriptor, LOCK_UN) }
        return try work()
    }
}
