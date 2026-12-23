import Darwin
import Foundation

struct PrintSchedule: Codable {
    static let weekdays = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"]
    static let retryMinutes = [0, 5, 10, 20, 30]

    let minuteOfDay: Int
    let days: [Int]

    init(time: String, days chosenDays: String) throws {
        let parts = time.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 2, let hour = Int(parts[0]), let minute = Int(parts[1]),
              (0...23).contains(hour), (0...59).contains(minute), parts[1].count == 2 else {
            throw PrintError("Use a local 24-hour time such as 07:30 or 19:45.")
        }
        let chosenDays = chosenDays.lowercased()
        switch chosenDays {
        case "daily": days = Array(Self.weekdays.indices)
        case "weekdays": days = Array(1...5)
        default:
            let names = chosenDays.split(separator: ",", omittingEmptySubsequences: false)
            let indices = names.compactMap { Self.weekdays.firstIndex(of: cleanText(String($0))) }
            guard indices.count == names.count, !indices.isEmpty else {
                throw PrintError("Use daily, weekdays, or a comma-separated list such as mon,wed,fri.")
            }
            days = Array(Set(indices)).sorted()
        }
        minuteOfDay = 60 * hour + minute
    }

    var description: String {
        let time = String(format: "%02d:%02d", minuteOfDay / 60, minuteOfDay % 60)
        let names = days.map { Self.weekdays[$0].capitalized }.joined(separator: ", ")
        return "\(time) local time on \(names)"
    }

    var launchTimes: [[String: Int]] {
        days.flatMap { day in
            Self.retryMinutes.map { minuteOfDay + $0 }.filter { $0 < 24 * 60 }.map { minute in
                ["Weekday": day, "Hour": minute / 60, "Minute": minute % 60]
            }
        }
    }

    func isDue(at date: Date, calendar: Calendar) -> Bool {
        let minutes = calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
        return days.contains(calendar.component(.weekday, from: date) - 1)
            && (0...(Self.retryMinutes.last ?? 0)).contains(minutes - minuteOfDay)
    }
}

struct PrintConfiguration: Codable {
    let schedule: PrintSchedule
    let inbox: String
    let printer: String
    let media: String?
    let layout: PrintLayout
}

struct PrintRecord: Codable {
    enum State: String, Codable {
        case waiting, submitting, queued, checkQueue

        var blocksSubmission: Bool { self != .waiting }
    }

    let state: State
    let revision: Int?
    let message: String
}

func localDay(_ date: Date, calendar: Calendar) -> String {
    String(format: "%04d-%02d-%02d", calendar.component(.year, from: date),
           calendar.component(.month, from: date), calendar.component(.day, from: date))
}

struct PrintQueue {
    let check: (String) throws -> Void
    let submit: (String, String, URL, String) throws -> String

    static let macOS = PrintQueue(
        check: { printer in
            let result = try command("/usr/bin/lpstat", ["-p", printer])
            guard result.status == 0 else {
                throw PrintError("The Mac print queue ‘\(printer)’ is unavailable. Check Printers & Scanners.")
            }
        },
        submit: { printer, media, pdf, title in
            let result = try command("/usr/bin/lp", [
                "-d", printer, "-n", "1", "-t", title, "-o", "media=\(media)",
                "-o", "print-scaling=none", pdf.path,
            ])
            guard result.status == 0,
                  let match = result.output.range(of: #"request id is \S+"#, options: .regularExpression) else {
                throw PrintError("The print command did not return a job ID. Check Print Center before printing again.")
            }
            return String(result.output[match].dropFirst("request id is ".count))
        }
    )
}

struct PrintJob {
    let folder: URL
    let queue: PrintQueue

    func record(for day: String) throws -> PrintRecord? {
        let file = folder.appendingPathComponent("\(day).json")
        guard FileManager.default.fileExists(atPath: file.path) else { return nil }
        return try JSONDecoder().decode(PrintRecord.self, from: Data(contentsOf: file))
    }

    /// The caller holds the print helper lock while this reads and updates the day's print record.
    func run(_ configuration: PrintConfiguration, clock: () -> Date = Date.init, calendar: Calendar) throws {
        let now = clock()
        let day = localDay(now, calendar: calendar)
        let previous = try record(for: day)
        guard previous?.state.blocksSubmission != true else { return }
        var newestRevision = previous?.revision

        func save(_ state: PrintRecord.State, revision: Int? = nil, message: String) throws {
            if let revision, revision > (newestRevision ?? 0) { newestRevision = revision }
            let record = PrintRecord(state: state, revision: newestRevision, message: message)
            let file = folder.appendingPathComponent("\(day).json")
            try JSONEncoder().encode(record).write(to: file, options: .atomic)
        }

        let files = FileManager.default
        let inbox = URL(fileURLWithPath: configuration.inbox, isDirectory: true)
        let inboxFiles: [URL]
        do {
            inboxFiles = try files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        } catch {
            try save(.waiting, message: "Could not read the approved-plan folder. \(error.localizedDescription)")
            return
        }
        guard configuration.schedule.isDue(at: now, calendar: calendar) else {
            try save(.waiting, message: "Approved-plan folder is readable. Waiting for the next scheduled time.")
            return
        }
        let plan: ApprovedPlan
        do {
            guard let latest = try latestPlan(for: day, in: inboxFiles) else {
                try save(.waiting, message: "Waiting for today’s approved plan.")
                return
            }
            guard latest.revision >= (newestRevision ?? 0) else {
                try save(.waiting, message: "Waiting for the newest approved revision to sync.")
                return
            }
            plan = latest
        } catch {
            try save(.waiting, message: error.localizedDescription)
            return
        }
        guard !plan.priorities.isEmpty else {
            try save(.waiting, revision: plan.revision, message: "Approved day off. Nothing queued.")
            return
        }
        try save(.waiting, revision: plan.revision, message: "Preparing the approved plan.")

        let temporaryDirectory = files.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try files.createDirectory(at: temporaryDirectory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? files.removeItem(at: temporaryDirectory) }
        let pdf = temporaryDirectory.appendingPathComponent("Daily Three.pdf")
        let media: String
        do {
            try queue.check(configuration.printer)
            let pdfMedia = try configuration.layout.render(plan, to: pdf)
            media = configuration.media ?? pdfMedia
            let currentFiles = try files.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            let currentPlan = try latestPlan(for: day, in: currentFiles)
            guard currentPlan == plan else {
                try save(.waiting, revision: currentPlan?.revision, message: "The approved file changed during preparation. The next scheduled check will read it again.")
                return
            }
        } catch {
            try save(.waiting, message: error.localizedDescription)
            return
        }
        let submissionTime = clock()
        guard configuration.schedule.isDue(at: submissionTime, calendar: calendar),
              localDay(submissionTime, calendar: calendar) == day else { return }

        // Journal the attempt before handing it to CUPS. An interruption here needs inspection, not a retry.
        try save(.submitting, revision: plan.revision, message: "Submission was started. Check Print Center for the job.")
        let jobID: String
        do {
            jobID = try queue.submit(configuration.printer, media, pdf, "Daily Three \(day) v\(plan.revision)")
        } catch {
            try save(.checkQueue, revision: plan.revision, message: error.localizedDescription)
            return
        }
        try save(.queued, revision: plan.revision, message: "Queued revision \(plan.revision) as \(jobID).")
    }

    private func latestPlan(for day: String, in files: [URL]) throws -> ApprovedPlan? {
        let candidates = try files.filter { file in
            file.pathExtension.lowercased() == "json" && file.deletingPathExtension().lastPathComponent.hasPrefix(day)
        }.map { try ApprovedPlan.load(from: $0, expectedDate: day) }
        guard let plan = candidates.max(by: { $0.revision < $1.revision }) else { return nil }
        guard candidates.allSatisfy({ $0.revision != plan.revision || $0 == plan }) else {
            throw PrintError("Today’s folder has two different files for the same revision. Keep the correct approval or approve a new revision.")
        }
        return plan
    }
}

struct CommandResult {
    let status: Int32
    let output: String
}

func command(_ executable: String, _ arguments: [String]) throws -> CommandResult {
    let process = Process()
    let pipe = Pipe()
    process.executableURL = URL(fileURLWithPath: executable)
    process.arguments = arguments
    var environment = ProcessInfo.processInfo.environment
    environment["LC_ALL"] = "C"
    process.environment = environment
    process.standardOutput = pipe
    process.standardError = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    return CommandResult(status: process.terminationStatus, output: String(decoding: data, as: UTF8.self))
}
