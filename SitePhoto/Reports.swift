import CoreImage
import CoreImage.CIFilterBuiltins
import PDFKit
import SwiftUI

struct ReportOptions: Equatable {
    var perPage = 4
    var start: Date?
    var end: Date?
    var selected: Set<UUID>?
    var daily = false
    var branding = true
}

enum Reports {
    static let page = CGRect(x: 0, y: 0, width: 595, height: 842)
    static let pageSizes = [2, 4, 6]
    static let checklistCapacity = 17

    static func day(_ shot: Shot) -> String {
        String(Imaging.timestamp(shot).prefix(10))
    }

    static func selection(_ shots: [Shot], options: ReportOptions, now: Date = .now) -> [Shot] {
        let calendar = Calendar.current
        return shots.filter { shot in
            if options.daily && !calendar.isDate(shot.date, inSameDayAs: now) { return false }
            if let start = options.start, shot.date < calendar.startOfDay(for: start) { return false }
            if let end = options.end, let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)),
               shot.date >= tomorrow { return false }
            return options.selected?.contains(shot.id) ?? true
        }.sorted { $0.date < $1.date }
    }

    static func photoPages(_ photos: [Shot], perPage: Int) -> [[Shot]] {
        let count = pageSizes.contains(perPage) ? perPage : 4
        return Dictionary(grouping: photos, by: day).sorted { $0.key < $1.key }.flatMap { group in
            stride(from: 0, to: group.value.count, by: count).map { index in
                Array(group.value[index..<min(index + count, group.value.count)])
            }
        }
    }

    static func qr(for storeID: String?) -> UIImage? {
        guard let storeID, !storeID.isEmpty, storeID.allSatisfy(\.isASCII),
              storeID.allSatisfy(\.isNumber) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data("https://apps.apple.com/app/id\(storeID)".utf8)
        guard let enlarged = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
              let cg = CIContext().createCGImage(enlarged, from: enlarged.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    static func accent(_ logo: UIImage?) -> UIColor {
        let fallback = UIColor(red: 0.23, green: 0.18, blue: 0.15, alpha: 1)
        guard let cg = logo?.cgImage else { return fallback }
        let input = CIImage(cgImage: cg)
        let filter = CIFilter.areaAverage()
        filter.inputImage = input
        filter.extent = input.extent
        guard let output = filter.outputImage else { return fallback }
        var bytes = [UInt8](repeating: 0, count: 4)
        CIContext().render(output, toBitmap: &bytes, rowBytes: 4, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        guard bytes[3] > 24 else { return fallback }
        let red = CGFloat(bytes[0]) / 255
        let green = CGFloat(bytes[1]) / 255
        let blue = CGFloat(bytes[2]) / 255
        let luma = red * 0.21 + green * 0.72 + blue * 0.07
        let shade = luma > 0.45 ? 0.45 / luma : 1
        return UIColor(red: red * shade, green: green * shade, blue: blue * shade, alpha: 1)
    }

    static func pdf(job: Job, photos: [Shot], options: ReportOptions, logo: UIImage?,
                    now: Date = .now, image: (Shot) -> UIImage?) -> Data {
        let shots = selection(photos, options: options, now: now)
        let before = shots.last { $0.stage == .before }
        let after = shots.last { $0.stage == .after }
        let pages = photoPages(shots, perPage: options.perPage)
        let checks = options.daily ? job.checklist.filter {
            $0.completed.map { Calendar.current.isDate($0, inSameDayAs: now) } ?? false
        } : job.checklist
        let checkPages = max(1, (checks.count + checklistCapacity - 1) / checklistCapacity)
        let color = accent(logo)
        let qr = qr(for: Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String)
        func text(_ value: String, _ bounds: CGRect, _ size: CGFloat, bold: Bool = false, tint: UIColor = .darkGray) {
            (value as NSString).draw(with: bounds, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                     attributes: [.font: UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular),
                                                  .foregroundColor: tint], context: nil)
        }
        func title(_ value: String) {
            text(value, CGRect(x: 32, y: 32, width: 530, height: 78), 28, bold: true, tint: color)
        }
        func picture(_ shot: Shot, _ box: CGRect) {
            if let photo = image(shot) { photo.draw(in: Imaging.fit(photo.size, in: box)) }
            text(shot.stage.label + " · " + Imaging.timestamp(shot) + (shot.note.isEmpty ? "" : "  " + shot.note),
                 CGRect(x: box.minX, y: box.maxY + 4, width: box.width, height: 27), 9)
        }

        return UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            context.beginPage()
            context.cgContext.setFillColor(color.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: page.width, height: 8))
            title(options.daily ? L.t("report.daily") : L.t("report.title"))
            if let logo { logo.draw(in: Imaging.fit(logo.size, in: CGRect(x: 435, y: 107, width: 115, height: 80))) }
            text(job.title, CGRect(x: 32, y: 120, width: 390, height: 100), 25, bold: true, tint: color)
            text(job.address, CGRect(x: 32, y: 224, width: 530, height: 95), 17)
            let range = [shots.first.map(day), shots.last.map(day)].compactMap { $0 }.joined(separator: " – ")
            text(range, CGRect(x: 32, y: 326, width: 530, height: 26), 14)
            let progress = L.f("count.check", checks.filter { $0.completed != nil }.count, checks.count)
            text(L.f("count.photos", shots.count) + " · " + progress,
                 CGRect(x: 32, y: 366, width: 530, height: 30), 16)
            text(job.note, CGRect(x: 32, y: 410, width: 530, height: 65), 14)
            let highlights = (before != nil && after != nil) ? [before, after].compactMap { $0 } : Array(shots.suffix(2))
            for (index, shot) in highlights.enumerated() {
                picture(shot, CGRect(x: 32 + CGFloat(index) * 271, y: 500, width: 255, height: 210))
            }

            if let before, let after {
                context.beginPage()
                title(L.t("report.compare"))
                picture(before, CGRect(x: 32, y: 130, width: 258, height: 490))
                picture(after, CGRect(x: 305, y: 130, width: 258, height: 490))
            }

            for group in pages {
                context.beginPage()
                title(group.first.map(day) ?? "")
                let rows = (group.count + 1) / 2
                let height = min(635 / CGFloat(rows), 430)
                for (index, shot) in group.enumerated() {
                    autoreleasepool {
                        picture(shot, CGRect(x: 32 + CGFloat(index % 2) * 271,
                                             y: 110 + CGFloat(index / 2) * height,
                                             width: 255, height: height - 35))
                    }
                }
            }

            for index in 0..<checkPages {
                context.beginPage()
                title(L.t("site.checklist"))
                if checks.isEmpty {
                    text(L.t("report.noChecks"), CGRect(x: 32, y: 110, width: 530, height: 40), 15)
                }
                for (row, check) in checks.dropFirst(index * checklistCapacity).prefix(checklistCapacity).enumerated() {
                    let label = (check.completed == nil ? "○  " : "✓  ") + check.title
                    text(label, CGRect(x: 32, y: 110 + CGFloat(row) * 36, width: 530, height: 33), 13)
                }
                if options.branding && index == checkPages - 1 {
                    qr?.draw(in: CGRect(x: 32, y: 744, width: 58, height: 58))
                    text("Made with Job Site Photo",
                         CGRect(x: qr == nil ? 32 : 102, y: 774, width: 380, height: 20), 10)
                }
            }
        }
    }
}

struct PDFPreview: UIViewRepresentable {
    let data: Data
    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.displayMode = .singlePageContinuous
        view.backgroundColor = UIColor(Theme.paper)
        view.document = PDFDocument(data: data)
        view.accessibilityIdentifier = "report.pdf"
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if context.coordinator.data != data {
            view.document = PDFDocument(data: data)
            context.coordinator.data = data
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(data) }
    class Coordinator {
        var data: Data
        init(_ data: Data) { self.data = data }
    }
}

struct ShareItems: UIViewControllerRepresentable {
    let items: [Any]
    var onFinish: (Bool) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let activity = UIActivityViewController(activityItems: items, applicationActivities: nil)
        activity.completionWithItemsHandler = { _, completed, _, _ in
            self.onFinish(completed)
            self.dismiss()
        }
        return activity
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
