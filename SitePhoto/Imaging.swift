import CoreText
import ImageIO
import UIKit

enum Imaging {
    static func validOriginal(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else { return false }
        return (32...12000).contains(width) && (32...12000).contains(height) && width * height <= 52_000_000
    }

    static func thumbnail(_ url: URL, limit: Int = 720) -> UIImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: limit
              ] as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }

    static func timestamp(_ shot: Shot) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: shot.zone) ?? .current
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss ZZZZZ"
        return formatter.string(from: shot.date)
    }

    static func lines(_ shot: Shot, job: Job?, stamp: Stamp) -> [String] {
        var result = [timestamp(shot)]
        if let gps = shot.gps {
            if !shot.address.isEmpty { result.append(shot.address) }
            result.append(gps.text)
        }
        if shot.gps != nil, let job {
            result.append(job.title)
            if !job.workOrder.isEmpty { result.append(job.workOrder) }
        }
        if shot.gps != nil {
            if !stamp.company.isEmpty { result.append(stamp.company) }
            if !shot.note.isEmpty { result.append(shot.note) }
        }
        return result
    }

    struct Board {
        struct Row {
            var label: String
            var lines: [String]
            var frame: CGRect
        }
        var frame: CGRect
        var rows: [Row]
        var labelWidth: CGFloat
        var padding: CGFloat
        var labelFont: UIFont
        var valueFont: UIFont
        var lineHeight: CGFloat
    }

    static func boardRows(_ shot: Shot, job: Job?, stamp: Stamp) -> [(String, String)] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: shot.zone) ?? .current
        formatter.dateFormat = "yyyy.MM.dd"
        let work = job?.checklist.first { $0.id == shot.checkID }?.title ?? ""
        return [(L.t("board.job"), job?.title ?? ""), (L.t("board.work"), work), (L.t("board.point"), shot.note),
                (L.t("board.date"), formatter.string(from: shot.date)), (L.t("board.builder"), stamp.company)]
    }

    static func board(size: CGSize, shot: Shot, job: Job?, stamp: Stamp) -> Board {
        let short = min(size.width, size.height)
        let position = stamp.board ?? .standard
        let width = short * position.widthFactor
        let margin = short * 0.028
        let padding = width * 0.04
        let labelFont = UIFont.systemFont(ofSize: max(1, width * 0.06), weight: .bold)
        let valueFont = UIFont.systemFont(ofSize: max(1, width * 0.06), weight: .medium)
        let labelWidth = width * 0.27
        let valueWidth = max(1, width - labelWidth - padding * 2)
        let lineHeight = ceil(valueFont.lineHeight * 1.12)
        let wrapped = boardRows(shot, job: job, stamp: stamp).enumerated().map { index, row in
            (row.0, row.1.isEmpty ? [] : wrap(row.1, font: valueFont, width: valueWidth, limit: index == 0 || index == 2 ? 2 : 1))
        }
        let heights = wrapped.map { lineHeight * CGFloat(max(1, $0.1.count)) + padding * 1.6 }
        let height = heights.reduce(0, +)
        let x = position.trailing ? size.width - margin - width : margin
        let frame = CGRect(x: x, y: size.height - margin - height, width: width, height: height)
        var y = frame.minY
        var rows: [Board.Row] = []
        for (row, rowHeight) in zip(wrapped, heights) {
            rows.append(Board.Row(label: row.0, lines: row.1,
                                  frame: CGRect(x: frame.minX, y: y, width: width, height: rowHeight)))
            y += rowHeight
        }
        return Board(frame: frame, rows: rows, labelWidth: labelWidth, padding: padding,
                     labelFont: labelFont, valueFont: valueFont, lineHeight: lineHeight)
    }

    static func drawBoard(_ board: Board, context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        let outline = UIBezierPath(roundedRect: board.frame, cornerRadius: board.frame.width * 0.035)
        UIColor(red: 0.11, green: 0.29, blue: 0.21, alpha: 0.96).setFill()
        outline.fill()
        UIColor(red: 0.85, green: 0.74, blue: 0.47, alpha: 1).setStroke()
        outline.lineWidth = max(1, board.frame.width * 0.012)
        outline.stroke()
        context.setStrokeColor(UIColor.white.withAlphaComponent(0.5).cgColor)
        context.setLineWidth(max(1, board.frame.width * 0.004))
        let inset = board.padding
        for row in board.rows.dropFirst() {
            context.move(to: CGPoint(x: board.frame.minX + inset, y: row.frame.minY))
            context.addLine(to: CGPoint(x: board.frame.maxX - inset, y: row.frame.minY))
        }
        let divider = board.frame.minX + board.labelWidth
        context.move(to: CGPoint(x: divider, y: board.frame.minY + inset))
        context.addLine(to: CGPoint(x: divider, y: board.frame.maxY - inset))
        context.strokePath()
        for row in board.rows {
            (row.label as NSString).draw(at: CGPoint(x: row.frame.minX + inset, y: row.frame.midY - board.labelFont.lineHeight / 2),
                                         withAttributes: [.font: board.labelFont, .foregroundColor: UIColor.white])
            var y = row.frame.midY - board.lineHeight * CGFloat(row.lines.count) / 2
            for line in row.lines {
                (line as NSString).draw(at: CGPoint(x: divider + inset, y: y),
                                        withAttributes: [.font: board.valueFont, .foregroundColor: UIColor.white])
                y += board.lineHeight
            }
        }
    }

    struct Layout {
        var lines: [String]
        var band: CGRect
        var text: CGRect
        var logo: CGRect
        var font: UIFont
        var lineHeight: CGFloat
    }

    static func layout(size: CGSize, shot: Shot, job: Job?, stamp: Stamp, logo: Bool) -> Layout {
        let short = min(size.width, size.height)
        let sizeFactor: CGFloat = stamp.style == .compact ? 0.024 : 0.026
        let font = UIFont.systemFont(ofSize: max(1, short * sizeFactor),
                                     weight: stamp.style == .evidence ? .bold : .semibold)
        let inset = short * 0.023
        let logoWidth = logo ? short * 0.105 : 0
        let gap = logo ? inset : 0
        let width = max(1, size.width - inset * 2 - logoWidth - gap)
        var wrapped: [String] = []
        for value in lines(shot, job: job, stamp: stamp) {
            wrapped += wrap(value, font: font, width: width, limit: value == shot.address ? 3 : 1)
        }
        let lineHeight = ceil(font.lineHeight * 1.15)
        let bandHeight = min(size.height, max(logoWidth, lineHeight * CGFloat(wrapped.count)) + inset * 2)
        let band = CGRect(x: 0, y: size.height - bandHeight, width: size.width, height: bandHeight)
        let text = CGRect(x: inset, y: band.minY + inset, width: width,
                          height: max(0, bandHeight - inset * 2))
        let logo = CGRect(x: size.width - inset - logoWidth, y: band.midY - logoWidth / 2,
                          width: logoWidth, height: logoWidth)
        return Layout(lines: wrapped, band: band, text: text, logo: logo, font: font, lineHeight: lineHeight)
    }

    static func wrap(_ value: String, font: UIFont, width: CGFloat, limit: Int) -> [String] {
        let cleaned = value.split(whereSeparator: \.isNewline).joined(separator: " ")
        let attributed = NSAttributedString(string: cleaned, attributes: [.font: font])
        let setter = CTTypesetterCreateWithAttributedString(attributed as CFAttributedString)
        let source = cleaned as NSString
        var offset = 0
        var result: [String] = []
        while offset < source.length, result.count < limit {
            let length = max(CTTypesetterSuggestLineBreak(setter, offset, Double(width)),
                             source.rangeOfComposedCharacterSequence(at: offset).length)
            let remainder = source.length - offset
            let value = source.substring(with: NSRange(location: offset, length: min(length, remainder)))
            if result.count == limit - 1, length < remainder {
                var tail = value.trimmingCharacters(in: .whitespaces)
                while !tail.isEmpty && ((tail + "…") as NSString).size(withAttributes: [.font: font]).width > width {
                    tail.removeLast()
                }
                result.append(tail + "…")
            } else {
                result.append(value.trimmingCharacters(in: .whitespaces))
            }
            offset += length
        }
        return result
    }

    static func render(_ original: Data, shot: Shot, job: Job?, stamp: Stamp, logo: UIImage?) throws -> Data {
        guard let image = UIImage(data: original), image.size.width >= 32, image.size.height >= 32 else {
            throw SiteError.photo
        }
        let logo = stamp.showLogo && shot.gps != nil ? logo : nil
        let spec = layout(size: image.size, shot: shot, job: job, stamp: stamp, logo: logo != nil)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.jpegData(withCompressionQuality: 0.92) { context in
            let bounds = CGRect(origin: .zero, size: image.size)
            UIColor.black.setFill()
            context.fill(bounds)
            image.draw(in: bounds)
            drawMarks(shot.marks, in: bounds, context: context.cgContext)
            if stamp.style == .kokuban {
                drawBoard(board(size: image.size, shot: shot, job: job, stamp: stamp), context: context.cgContext)
                return
            }
            UIColor(red: 0.14, green: 0.10, blue: 0.07, alpha: stamp.style == .evidence ? 0.85 : 0.72).setFill()
            context.fill(spec.band)
            if stamp.style == .workOrder {
                UIColor(red: 0.79, green: 0.58, blue: 0.18, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: spec.band.minY, width: bounds.width, height: spec.font.pointSize * 0.14))
            }
            context.cgContext.saveGState()
            context.cgContext.clip(to: spec.text)
            for (index, line) in spec.lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: spec.text.minX, y: spec.text.minY + CGFloat(index) * spec.lineHeight),
                                       withAttributes: [.font: spec.font, .foregroundColor: UIColor.white])
            }
            context.cgContext.restoreGState()
            if let logo { logo.draw(in: fit(logo.size, in: spec.logo)) }
        }
    }

    static func fit(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let scale = min(rect.width / size.width, rect.height / size.height)
        let size = CGSize(width: size.width * scale, height: size.height * scale)
        return CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

    static func drawMarks(_ marks: [Mark], in rect: CGRect, context: CGContext) {
        context.saveGState()
        context.clip(to: rect)
        defer { context.restoreGState() }
        let weight = max(2, min(rect.width, rect.height) * 0.008)
        context.setStrokeColor(UIColor(red: 1, green: 0.32, blue: 0.12, alpha: 1).cgColor)
        context.setLineWidth(weight)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for mark in marks {
            let points = mark.points.map { CGPoint(x: rect.minX + $0.x * rect.width, y: rect.minY + $0.y * rect.height) }
            guard let a = points.first, let b = points.last else { continue }
            let box = CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
            switch mark.tool {
            case .circle: context.strokeEllipse(in: box)
            case .redact:
                context.setFillColor(UIColor.black.cgColor)
                context.fill(box)
            case .text:
                (mark.text as NSString).draw(at: a, withAttributes: [
                    .font: UIFont.boldSystemFont(ofSize: weight * 4),
                    .foregroundColor: UIColor.white,
                    .backgroundColor: UIColor.black.withAlphaComponent(0.75)
                ])
            case .pen:
                context.beginPath()
                context.addLines(between: points.count == 1 ? [a, CGPoint(x: a.x + 0.5, y: a.y)] : points)
                context.strokePath()
            case .arrow:
                let angle = atan2(b.y - a.y, b.x - a.x)
                let head = weight * 4
                context.beginPath()
                context.addLines(between: [a, b])
                context.move(to: CGPoint(x: b.x - head * cos(angle - 0.55), y: b.y - head * sin(angle - 0.55)))
                context.addLines(between: [CGPoint(x: b.x - head * cos(angle - 0.55), y: b.y - head * sin(angle - 0.55)),
                                           b, CGPoint(x: b.x - head * cos(angle + 0.55), y: b.y - head * sin(angle + 0.55))])
                context.strokePath()
            }
        }
    }
}
