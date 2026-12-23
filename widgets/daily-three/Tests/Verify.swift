import Foundation
import PDFKit

@main
struct Verify {
    static func main() throws {
        let checks = Self()
        try checks.testSelectedDaysAndCatchUpWindow()
        try checks.testWaitsForAnApprovedPlanAndSubmitsOnlyOnceAfterRevision()
        try checks.testAmbiguousSubmissionDoesNotRetry()
        try checks.testMissingInboxIsReportedBeforeTheScheduledTime()
        try checks.testPaperWidthsAndFullList()
        print("Passed schedule, approval, retry, and paper layout checks.")
    }

    func testSelectedDaysAndCatchUpWindow() throws {
        let schedule = try PrintSchedule(time: "07:30", days: "mon,thu")
        try expect(schedule.isDue(at: date("2026-12-24T07:30:00Z"), calendar: calendar))
        try expect(schedule.isDue(at: date("2026-12-24T08:00:59Z"), calendar: calendar))
        try expect(!schedule.isDue(at: date("2026-12-24T08:01:00Z"), calendar: calendar))
        try expect(!schedule.isDue(at: date("2026-12-25T07:30:00Z"), calendar: calendar))
        let late = try PrintSchedule(time: "23:55", days: "thu")
        try expect(late.launchTimes.allSatisfy { $0["Weekday"] == 4 && $0["Hour"] == 23 })
        try expect(!late.isDue(at: date("2026-12-25T00:00:00Z"), calendar: calendar))
    }

    func testWaitsForAnApprovedPlanAndSubmitsOnlyOnceAfterRevision() throws {
        try withFolder { folder in
            var received: [String] = []
            let queue = PrintQueue(check: { _ in }, submit: { printer, media, pdf, title in
                try expect(printer == "Office")
                try expect(media == "Letter")
                try expect(PDFDocument(url: pdf)?.string?.contains("Open the draft") == true)
                received.append(title)
                return "Office-42"
            })
            let job = PrintJob(folder: folder, queue: queue)
            let settings = try configuration(in: folder)
            let now = date("2026-12-24T07:30:00Z")
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(received.isEmpty)
            let plan = folder.appendingPathComponent("approved/2026-12-24.json")
            try writePlan(to: plan, status: "draft")
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(received.isEmpty)
            try writePlan(to: plan, day: "2026-12-23")
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(received.isEmpty)
            try writePlan(to: plan, revision: 3, dayOff: true)
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(received.isEmpty)
            try FileManager.default.removeItem(at: plan)
            try job.run(settings, clock: { now }, calendar: calendar)
            try writePlan(to: plan, revision: 2)
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(received.isEmpty)
            let duplicate = folder.appendingPathComponent("approved/2026-12-24 2.json")
            try writePlan(to: duplicate, revision: 4, includeBacklog: false)
            try job.run(settings, clock: { now }, calendar: calendar)
            try writePlan(to: plan, revision: 5)
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(received == ["Daily Three 2026-12-24 v4"])
            try expect(job.record(for: "2026-12-24")?.message == "Queued revision 4 as Office-42.")
        }
    }

    func testAmbiguousSubmissionDoesNotRetry() throws {
        try withFolder { folder in
            var attempts = 0
            let queue = PrintQueue(check: { _ in }, submit: { _, _, _, _ in
                attempts += 1
                throw PrintError("Check Print Center.")
            })
            let job = PrintJob(folder: folder, queue: queue)
            let settings = try configuration(in: folder)
            try writePlan(to: folder.appendingPathComponent("approved/2026-12-24.json"))
            let now = date("2026-12-24T07:30:00Z")
            try job.run(settings, clock: { now }, calendar: calendar)
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(attempts == 1)
            try expect(job.record(for: "2026-12-24")?.state == .checkQueue)
            let interruption = PrintRecord(state: .submitting, revision: 1, message: "Check Print Center.")
            try JSONEncoder().encode(interruption).write(to: folder.appendingPathComponent("2026-12-24.json"), options: .atomic)
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(attempts == 1)
        }
    }

    func testMissingInboxIsReportedBeforeTheScheduledTime() throws {
        try withFolder { folder in
            let settings = try configuration(in: folder)
            try FileManager.default.removeItem(atPath: settings.inbox)
            let queue = PrintQueue(check: { _ in throw PrintError("Queue must stay idle.") },
                                   submit: { _, _, _, _ in throw PrintError("Queue must stay idle.") })
            let job = PrintJob(folder: folder, queue: queue)
            let now = date("2026-12-24T06:30:00Z")
            try job.run(settings, clock: { now }, calendar: calendar)
            try expect(job.record(for: "2026-12-24")?.message.hasPrefix("Could not read the approved-plan folder.") == true)
        }
    }

    func testPaperWidthsAndFullList() throws {
        try withFolder { folder in
            let source = folder.appendingPathComponent("approved.json")
            try writePlan(to: source)
            let plan = try ApprovedPlan.load(from: source)
            let papers: [(Paper, CGFloat)] = [(.letter, 612), (.a4, 210 * 72 / 25.4),
                                               (.thermal2, 58 * 72 / 25.4), (.thermal3, 80 * 72 / 25.4),
                                               (.thermal4, 104 * 72 / 25.4)]
            for (paper, width) in papers {
                let output = folder.appendingPathComponent("\(paper.rawValue).pdf")
                let layout = try PrintLayout(paper: paper, includeBacklog: true)
                _ = try layout.render(plan, to: output)
                guard let file = PDFDocument(url: output), let page = file.page(at: 0) else {
                    throw PrintError("Missing PDF page for \(paper.rawValue).")
                }
                try expect(abs(page.bounds(for: .mediaBox).width - width) < 0.1)
                try expect(file.string?.contains("Check supplies") == true)
                try expect(file.string?.contains("Additional tasks") == true)
            }
            let compactRoll = try PrintLayout(paper: .thermal2, widthMM: 57, lengthMM: 60, includeBacklog: true)
            let output = folder.appendingPathComponent("custom-roll.pdf")
            try expect(compactRoll.render(plan, to: output) == "Custom.57x60mm")
            let pages = PDFDocument(url: output)
            try expect((pages?.pageCount ?? 0) > 1)
            try expect(pages?.string?.contains("Additional tasks") == true)
        }
    }

    private func expect(_ condition: @autoclosure () throws -> Bool, line: Int = #line) throws {
        guard try condition() else { throw PrintError("Verification failed at line \(line) in Tests/Verify.swift.") }
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ string: String) -> Date {
        ISO8601DateFormatter().date(from: string)!
    }

    private func withFolder(_ test: (URL) throws -> Void) throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? files.removeItem(at: folder) }
        try test(folder)
    }

    private func configuration(in folder: URL) throws -> PrintConfiguration {
        let inbox = folder.appendingPathComponent("approved")
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: false)
        return try PrintConfiguration(schedule: PrintSchedule(time: "07:30", days: "thu"), inbox: inbox.path,
                                      printer: "Office", media: nil, layout: PrintLayout(paper: .letter))
    }

    private func writePlan(to url: URL, day: String = "2026-12-24", status: String = "approved", revision: Int = 1,
                           dayOff: Bool = false, includeBacklog: Bool = true) throws {
        var plan: [String: Any] = [
            "version": 1, "date": day, "revision": revision, "status": status,
            "context": "Three hours open",
            "priorities": dayOff ? [] : [["title": "Finish the plan", "firstStep": "Open the draft", "category": "Work"]],
        ]
        if includeBacklog { plan["backlog"] = [["category": "Home", "tasks": ["Check supplies"]]] }
        try JSONSerialization.data(withJSONObject: plan).write(to: url, options: .atomic)
    }
}
