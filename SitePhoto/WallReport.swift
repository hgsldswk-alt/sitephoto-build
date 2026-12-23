import SwiftUI

enum WallReport {
    static func pdf(room: WallRoom, jobTitle: String, photoFolder: URL) throws -> Data {
        let page = Reports.page
        let ink = UIColor(red: 0.23, green: 0.18, blue: 0.15, alpha: 1)
        let paper = UIColor(red: 0.98, green: 0.95, blue: 0.89, alpha: 1)
        for pin in room.pins {
            for name in pin.filenames {
                guard FileManager.default.isReadableFile(atPath: photoFolder.appendingPathComponent(name).path) else {
                    throw SiteError.photo
                }
            }
        }
        var renderError: Error?
        let data = UIGraphicsPDFRenderer(bounds: page).pdfData { context in
            func heading(_ detail: String) {
                context.beginPage()
                ink.setFill()
                context.fill(CGRect(x: 0, y: 0, width: page.width, height: 8))
                text(L.t("wall.title"), CGRect(x: 32, y: 34, width: 531, height: 42), 24, bold: true)
                text(jobTitle + " · " + room.title, CGRect(x: 32, y: 80, width: 531, height: 52), 17, bold: true)
                text(detail, CGRect(x: 32, y: 138, width: 531, height: 42), 13)
            }

            func text(_ value: String, _ rect: CGRect, _ size: CGFloat, bold: Bool = false, color: UIColor? = nil) {
                (value as NSString).draw(with: rect, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                         attributes: [.font: UIFont.systemFont(ofSize: size, weight: bold ? .bold : .regular),
                                                      .foregroundColor: color ?? ink], context: nil)
            }

            func image(_ pin: WallPin, proof: Bool, box: CGRect) {
                let url = photoFolder.appendingPathComponent(pin.filename(proof: proof))
                guard let image = Imaging.thumbnail(url, limit: 2200) else { renderError = SiteError.photo; return }
                text(L.t(proof ? "wall.proofPhoto" : "wall.original"),
                     CGRect(x: box.minX, y: box.minY, width: box.width, height: 24), 13, bold: true)
                let area = CGRect(x: box.minX, y: box.minY + 26, width: box.width, height: box.height - 26)
                image.draw(in: Imaging.fit(image.size, in: area))
            }

            heading(L.t("wall.pdfHint"))
            for (index, side) in WallSide.allCases.enumerated() {
                guard let size = room.walls[side] else { continue }
                let x = CGFloat(index % 2) * 274 + 32
                let y = CGFloat(index / 2) * 275 + 195
                text(side.label + " · " + size.label, CGRect(x: x, y: y, width: 256, height: 25), 14, bold: true)
                let box = CGRect(x: x, y: y + 30, width: 256, height: 194)
                paper.setFill()
                context.fill(box)
                ink.setStroke()
                context.cgContext.stroke(box)
                for (offset, pin) in room.pins.enumerated() where pin.side == side {
                    let px = box.minX + 14 + (box.width - 28) * CGFloat(pin.point.x / size.width)
                    let py = box.minY + 14 + (box.height - 28) * CGFloat(1 - pin.point.y / size.height)
                    let marker = CGRect(x: px - 13, y: py - 11, width: 26, height: 22)
                    ink.setFill()
                    UIBezierPath(roundedRect: marker, cornerRadius: 8).fill()
                    let value = (offset + 1).formatted()
                    let font = UIFont.monospacedDigitSystemFont(ofSize: 10, weight: .bold)
                    let width = (value as NSString).size(withAttributes: [.font: font]).width
                    (value as NSString).draw(at: CGPoint(x: px - width / 2, y: py - 6),
                                              withAttributes: [.font: font, .foregroundColor: UIColor.white])
                }
            }
            for (index, pin) in room.pins.enumerated() {
                autoreleasepool {
                    heading("#\(index + 1) · " + pin.side.label + " · " + pin.coordinates)
                    text(L.t(pin.measured ? "wall.measured" : "wall.pdfEstimated") + " · "
                         + pin.date.formatted(date: .abbreviated, time: .shortened),
                         CGRect(x: 32, y: 175, width: 531, height: 30), 11)
                    if pin.hasProof {
                        image(pin, proof: false, box: CGRect(x: 32, y: 230, width: 257, height: 520))
                        image(pin, proof: true, box: CGRect(x: 306, y: 230, width: 257, height: 520))
                    } else {
                        image(pin, proof: false, box: CGRect(x: 32, y: 230, width: 531, height: 530))
                    }
                }
            }
        }
        if let renderError { throw renderError }
        return data
    }
}

struct WallPDF: Identifiable {
    let id = UUID()
    let data: Data
    let url: URL
}

struct WallPDFView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var sharing = false
    let document: WallPDF

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                PDFPreview(data: document.data)
                ActionButton(title: L.t("wall.sharePDF"), icon: "square.and.arrow.up", id: "wall.pdfShare") {
                    self.sharing = true
                }.padding(.horizontal, 16)
            }
            .background(Theme.paper)
            .navigationTitle(L.t("wall.pdfTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("action.close")) { self.dismiss() }.accessibilityIdentifier("wall.pdfClose")
                }
            }
            .sheet(isPresented: $sharing) { ShareItems(items: [self.document.url]) }
        }.accessibilityIdentifier("wall.pdfScreen")
    }
}
