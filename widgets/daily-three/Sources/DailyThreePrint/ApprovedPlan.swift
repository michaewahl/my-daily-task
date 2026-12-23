import Foundation

struct PrintError: LocalizedError {
    let message: String

    init(_ message: String) {
        self.message = message
    }

    var errorDescription: String? { message }
}

struct ApprovedPlan: Decodable, Equatable {
    struct Priority: Decodable, Equatable {
        let title: String
        let firstStep: String
        let category: String?
    }

    struct Category: Decodable, Equatable {
        let category: String
        let tasks: [String]
    }

    let version: Int
    let date: String
    let revision: Int
    let status: String
    let context: String?
    let priorities: [Priority]
    let backlog: [Category]?

    static func load(from url: URL, expectedDate: String? = nil) throws -> Self {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey])
        let maximumSize = 256 * 1024
        guard values.isRegularFile == true, values.isSymbolicLink != true,
              let size = values.fileSize, size <= maximumSize else {
            throw PrintError("The approved plan must be a JSON file of at most 256 KB.")
        }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maximumSize + 1) ?? Data()
        guard data.count <= maximumSize else { throw PrintError("The approved plan is too large.") }
        guard let plan = try? JSONDecoder().decode(Self.self, from: data) else {
            throw PrintError("\(url.lastPathComponent) does not use the Daily Three plan format.")
        }
        let formatter = dateFormatter
        guard plan.version == 1, plan.status == "approved", plan.revision > 0,
              let date = formatter.date(from: plan.date), formatter.string(from: date) == plan.date,
              expectedDate == nil || plan.date == expectedDate,
              plan.priorities.count <= 3 else {
            throw PrintError("The file must contain an approved Daily Three plan for the requested date.")
        }
        let titles = plan.priorities.map { cleanText($0.title) }
        guard titles.allSatisfy({ !$0.isEmpty }), Set(titles).count == titles.count,
              plan.priorities.allSatisfy({ !cleanText($0.firstStep).isEmpty }),
              (plan.backlog ?? []).allSatisfy({ group in
                  !cleanText(group.category).isEmpty && group.tasks.allSatisfy { !cleanText($0).isEmpty }
              }) else {
            throw PrintError("Priorities must have distinct titles and first steps. Backlog entries need titles and categories.")
        }
        return plan
    }

    var displayDate: String {
        let formatter = Self.dateFormatter
        guard let value = formatter.date(from: date) else { return date }
        formatter.locale = .autoupdatingCurrent
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter.string(from: value)
    }

    private static var dateFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }
}

func cleanText(_ text: String) -> String {
    text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
}
