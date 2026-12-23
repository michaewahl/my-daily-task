import AppKit
import CoreText
import Foundation

enum Paper: String, Codable, CaseIterable {
    case letter, a4
    case thermal2 = "thermal-2"
    case thermal3 = "thermal-3"
    case thermal4 = "thermal-4"

    var rollWidth: Double? {
        switch self {
        case .letter, .a4: nil
        case .thermal2: 58
        case .thermal3: 80
        case .thermal4: 104
        }
    }
}

struct PrintLayout: Codable {
    let paper: Paper
    let widthMM: Double?
    let lengthMM: Double?
    let includeBacklog: Bool

    init(paper: Paper, widthMM: Double? = nil, lengthMM: Double? = nil, includeBacklog: Bool = false) throws {
        guard paper.rollWidth != nil || (widthMM == nil && lengthMM == nil),
              widthMM.map({ (45...120).contains($0) }) ?? true,
              lengthMM.map({ (55...500).contains($0) }) ?? true else {
            throw PrintError("Roll width must be 45–120 mm and length 55–500 mm. Use them with a thermal profile.")
        }
        self.paper = paper
        self.widthMM = widthMM
        self.lengthMM = lengthMM
        self.includeBacklog = includeBacklog
    }

    /// Returns the CUPS media option matching the PDF's page size.
    func render(_ plan: ApprovedPlan, to output: URL) throws -> String {
        guard !plan.priorities.isEmpty else { throw PrintError("This approved day off has no priorities to print.") }
        let pointsPerMM = 72.0 / 25.4
        let rollWidth = widthMM ?? paper.rollWidth
        let thermal = rollWidth != nil
        let pageWidth = rollWidth.map { $0 * pointsPerMM } ?? (paper == .letter ? 612 : 210 * pointsPerMM)
        let maxHeight = thermal ? (lengthMM ?? 250) * pointsPerMM : (paper == .letter ? 792 : 297 * pointsPerMM)
        let margin: CGFloat = thermal ? 17 : 38
        let contentWidth = pageWidth - 2 * margin
        let titleSize: CGFloat = thermal ? 14 : 20
        let rowSize: CGFloat = thermal ? 10.5 : 12.5
        let detailSize: CGFloat = thermal ? 9 : 10.5

        func text(_ value: String, font: NSFont, indent: CGFloat = 0, below: CGFloat = 0) -> [Line] {
            let string = cleanText(value)
            guard !string.isEmpty else { return [] }
            let attributed = NSAttributedString(string: string, attributes: [
                .font: font, .foregroundColor: NSColor.black,
            ])
            let typesetter = CTTypesetterCreateWithAttributedString(attributed)
            var rows: [Line] = []
            var offset = 0
            while offset < attributed.length {
                let fit = CTTypesetterSuggestLineBreak(typesetter, offset, contentWidth - indent)
                let count = fit > 0 ? fit : (string as NSString).rangeOfComposedCharacterSequence(at: offset).length
                let line = CTTypesetterCreateLine(typesetter, CFRange(location: offset, length: count))
                var ascent: CGFloat = 0
                var descent: CGFloat = 0
                var leading: CGFloat = 0
                CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
                offset += count
                let height = ceil(ascent + descent + leading) + (offset == attributed.length ? below : 1)
                rows.append(Line(height: height) { context, x, top in
                    context.textPosition = CGPoint(x: x + indent, y: top - ascent)
                    CTLineDraw(line, context)
                })
            }
            return rows
        }

        func rule(_ height: CGFloat, dashed: Bool = false, inset: CGFloat = 0) -> Line {
            Line(height: height) { context, x, top in
                context.saveGState()
                context.setLineWidth(0.55)
                if dashed { context.setLineDash(phase: 0, lengths: [3, 3]) }
                let y = top - height / 2
                context.move(to: CGPoint(x: x + inset, y: y))
                context.addLine(to: CGPoint(x: x + contentWidth, y: y))
                context.strokePath()
                context.restoreGState()
            }
        }

        func checklist(_ title: String, font: NSFont, rank: Int? = nil, below: CGFloat = 4) -> [Line] {
            var rows = text(title, font: font, indent: 17, below: below)
            guard let first = rows.first else { return rows }
            let rankLine = rank.map { number in
                CTLineCreateWithAttributedString(NSAttributedString(string: String(number), attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 7, weight: .semibold),
                    .foregroundColor: NSColor.black,
                ]))
            }
            rows[0] = Line(height: first.height) { context, x, top in
                context.setLineWidth(0.55)
                context.stroke(CGRect(x: x, y: top - 11, width: 10, height: 10))
                if let rankLine {
                    context.textPosition = CGPoint(x: x + 3, y: top - 9)
                    CTLineDraw(rankLine, context)
                }
                first.draw(context, x, top)
            }
            return rows
        }

        let heading = NSFont.systemFont(ofSize: rowSize, weight: .semibold)
        let detail = NSFont.systemFont(ofSize: detailSize)
        let mono = NSFont.monospacedSystemFont(ofSize: detailSize, weight: .regular)
        var header = text(plan.displayDate, font: .systemFont(ofSize: titleSize, weight: .bold), below: 3)
        header += text("Daily Three · v\(plan.revision)", font: mono, below: 2)
        header += [rule(12, dashed: true)]
        let context = plan.context.map(cleanText) ?? ""
        header += text(context, font: detail, below: 5)
        let headerHeight = header.reduce(0) { $0 + $1.height }
        let bodyLimit = maxHeight - 2 * margin - headerHeight
        guard bodyLimit >= 24 else { throw PrintError("The selected page length is too short for the date and calendar line.") }

        var blocks = [text("Do these first", font: heading, below: 7)]
        for (index, priority) in plan.priorities.enumerated() {
            let category = priority.category.map(cleanText) ?? ""
            let firstStep = category.isEmpty ? priority.firstStep : "\(category) → \(priority.firstStep)"
            blocks.append(checklist(priority.title, font: heading, rank: index + 1, below: 2)
                + text(firstStep, font: detail, indent: 17, below: 8))
        }
        if includeBacklog {
            let priorityTitles = Set(plan.priorities.map { cleanText($0.title) })
            let categories = (plan.backlog ?? []).map { group in
                (group.category, group.tasks.filter { !priorityTitles.contains(cleanText($0)) })
            }.filter { !$0.1.isEmpty }
            if !categories.isEmpty {
                blocks.append([rule(13)] + text("If there’s time", font: heading, below: 6))
                for (index, group) in categories.enumerated() {
                    let (category, tasks) = group
                    var first = text(category, font: mono, below: 4)
                    if index > 0 { first.insert(Line(height: 5) { _, _, _ in }, at: 0) }
                    first += checklist(tasks[0], font: .systemFont(ofSize: rowSize))
                    blocks.append(first)
                    for task in tasks.dropFirst() {
                        blocks.append(checklist(task, font: .systemFont(ofSize: rowSize)))
                    }
                }
            }
            blocks.append([rule(13)] + text("Additional tasks", font: heading, below: 3) + [rule(18), rule(18)])
        }

        var pages: [[Line]] = []
        var body: [Line] = []
        var used: CGFloat = 0
        func finishPage() {
            if !body.isEmpty { pages.append(body) }
            body = []
            used = 0
        }
        for block in blocks {
            let blockHeight = block.reduce(0) { $0 + $1.height }
            if blockHeight <= bodyLimit && used + blockHeight > bodyLimit { finishPage() }
            for line in block {
                if used + line.height > bodyLimit { finishPage() }
                body.append(line)
                used += line.height
            }
        }
        finishPage()
        let longestBody = pages.map { $0.reduce(0) { $0 + $1.height } }.max() ?? 0
        let autoLength = ceil((headerHeight + longestBody + 2 * margin) / pointsPerMM)
        let rollLength = lengthMM ?? max(55, autoLength)
        let pageHeight = thermal ? rollLength * pointsPerMM : maxHeight
        let pdf = NSMutableData()
        var mediaBox = CGRect(x: 0, y: 0, width: pageWidth, height: pageHeight)
        guard let consumer = CGDataConsumer(data: pdf as CFMutableData),
              let graphics = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else {
            throw PrintError("Could not create the PDF.")
        }
        for page in pages {
            graphics.beginPDFPage(nil)
            graphics.setStrokeColor(CGColor(gray: 0, alpha: 1))
            graphics.textMatrix = .identity
            var top = pageHeight - margin
            for line in header + page {
                line.draw(graphics, margin, top)
                top -= line.height
            }
            graphics.endPDFPage()
        }
        graphics.closePDF()
        try (pdf as Data).write(to: output, options: .atomic)
        if let rollWidth {
            let dimensions = String(format: "%gx%g", locale: Locale(identifier: "en_US_POSIX"), rollWidth, rollLength)
            return "Custom.\(dimensions)mm"
        }
        return paper == .letter ? "Letter" : "A4"
    }

    private struct Line {
        let height: CGFloat
        let draw: (CGContext, CGFloat, CGFloat) -> Void
    }
}
