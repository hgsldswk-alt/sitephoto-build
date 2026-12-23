import StoreKit
import SwiftUI

struct ReportView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var purchases: Purchases
    @Environment(\.dismiss) private var dismiss
    @Environment(\.requestReview) private var requestReview
    @State private var options = ReportOptions()
    @State private var pdf: Data?
    @State private var authorized = false
    @State private var tools = false
    @State private var afterOptions: OptionAction?
    @State private var sharing: ExportShare?
    @State private var reviewAfterShare = false
    @State private var error: String?
    let id: UUID?
    let daily: Bool
    let gate: () -> Void

    private var job: Job { store.library.jobs.first { $0.id == id } ?? Job(title: L.t("site.unassigned")) }
    private var photos: [Shot] { store.library.photos(id) }
    private var chosen: [Shot] { Reports.selection(photos, options: options) }
    private var credit: PreviewCredit { daily ? .daily : .report }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text(L.t(daily ? "report.daily" : "report.title")).font(.title2.bold())
                Spacer()
                IconButton(icon: "slider.horizontal.3", label: L.t("report.options"), id: "report.options") { self.tools = true }
                IconButton(icon: "xmark", label: L.t("action.close"), id: "report.close") { self.dismiss() }
            }
            if let pdf {
                PDFPreview(data: pdf).clipShape(RoundedRectangle(cornerRadius: 6))
                    .shadow(color: Theme.ink.opacity(0.16), radius: 8, y: 4)
                    .accessibilityIdentifier("report.preview")
            } else if let error {
                ContentUnavailableView(error, systemImage: "doc.richtext")
            } else { ProgressView().frame(maxHeight: .infinity) }
            HStack(spacing: 7) {
                ActionButton(title: L.t("report.zip"), icon: "archivebox", id: "report.zip",
                             background: .white, foreground: Theme.ink) { self.makeZip() }
                ActionButton(title: "Excel", icon: "tablecells", id: "report.excel",
                             background: .white, foreground: Theme.ink) { self.excel() }
                ActionButton(title: L.t("report.share"), icon: "square.and.arrow.up", id: "report.share") {
                    self.sharePDF()
                }.disabled(pdf == nil)
            }
            Text(L.t("report.hint")).font(.caption).multilineTextAlignment(.center).foregroundStyle(Theme.muted)
        }
        .padding(.horizontal, 18).padding(.vertical, 6)
        .background(Theme.paper.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("report.screen")
        .task {
            self.options.daily = self.daily
            self.options.branding = !self.purchases.pro || !self.store.library.prefs.hideBrand
            self.render()
        }
        .onChange(of: purchases.pro) { _, pro in
            self.options.branding = !pro || !self.store.library.prefs.hideBrand
            self.render()
        }
        .sheet(isPresented: $tools, onDismiss: self.finishOptions) {
            ReportFields(options: $options, photos: photos, pro: purchases.pro,
                         printPDF: { self.afterOptions = .print; self.tools = false },
                         exportAll: { self.afterOptions = .export; self.tools = false })
        }
        .sheet(item: $sharing, onDismiss: self.maybeReview) { item in
            ShareItems(items: item.urls) { sent in
                if sent && item.includesPDF && !self.daily { self.reviewAfterShare = self.store.countReportExport() }
            }
        }
    }

    private func render() {
        guard authorized || store.library.access.allows(credit, pro: purchases.pro) else {
            error = L.t("error.limit")
            gate()
            return
        }
        if !purchases.pro { options.branding = true }
        let bytes = Reports.pdf(job: job, photos: photos, options: options,
                                logo: purchases.pro ? store.logo : nil) { self.store.thumbnail($0, limit: 1600) }
        do {
            if !authorized {
                if !purchases.pro { try store.use(credit, pro: false) }
                authorized = true
            }
            pdf = bytes
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func pdfFile() throws -> URL {
        guard let pdf else { throw SiteError.empty }
        return try store.file(daily ? "DailyReport.pdf" : "SiteReport.pdf", bytes: pdf)
    }

    private func sharePDF() {
        attempt { ExportShare(urls: [try self.pdfFile()], includesPDF: true) }
    }

    private func makeZip() {
        guard store.library.access.allows(.zip, pro: purchases.pro) else { gate(); return }
        attempt {
            guard !self.chosen.isEmpty else { throw SiteError.empty }
            let url = try self.store.originalZip(self.chosen)
            if !self.purchases.pro { try self.store.use(.zip, pro: false) }
            return ExportShare(urls: [url])
        }
    }

    private func excel() {
        guard purchases.pro else { gate(); return }
        attempt { ExportShare(urls: [try self.store.file("PhotoList.csv", bytes: self.store.csv(self.chosen))]) }
    }

    private func finishOptions() {
        render()
        let pending = afterOptions
        afterOptions = nil
        switch pending {
        case .some(.export): exportAll()
        case .some(.print): printPDF()
        case .none: break
        }
    }

    private func exportAll() {
        guard purchases.pro else { gate(); return }
        attempt {
            guard let pdf = self.pdf else { throw SiteError.empty }
            return ExportShare(urls: try self.store.combinedReport(pdf, shots: self.chosen), includesPDF: true)
        }
    }

    private func attempt(_ action: () throws -> ExportShare) {
        do { sharing = try action() }
        catch { store.message = error.localizedDescription }
    }

    private func printPDF() {
        guard let pdf, !Launch.testing else { return }
        let printer = UIPrintInteractionController.shared
        printer.printingItem = pdf
        printer.present(animated: true) { _, completed, _ in
            if completed && !self.daily {
                Task { @MainActor in
                    self.reviewAfterShare = self.store.countReportExport()
                    self.maybeReview()
                }
            }
        }
    }

    private func maybeReview() {
        if reviewAfterShare && !Launch.testing && store.message == nil { requestReview() }
        reviewAfterShare = false
    }
}

private enum OptionAction { case print, export }

private struct ExportShare: Identifiable {
    let id = UUID()
    let urls: [URL]
    var includesPDF = false
}

private struct ReportFields: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var options: ReportOptions
    let photos: [Shot]
    let pro: Bool
    let printPDF: () -> Void
    let exportAll: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Picker(L.t("report.density"), selection: $options.perPage) {
                    ForEach(Reports.pageSizes, id: \.self) { Text(String($0)).tag($0) }
                }.pickerStyle(.segmented).accessibilityIdentifier("report.density")
                if !options.daily {
                    Toggle(L.t("report.range"), isOn: Binding(get: { self.options.start != nil }, set: { on in
                        self.options.start = on ? self.photos.last?.date ?? .now : nil
                        self.options.end = on ? self.photos.first?.date ?? .now : nil
                    })).accessibilityIdentifier("report.range")
                    if let start = options.start, let end = options.end {
                        DatePicker(L.t("report.start"), selection: Binding(get: { self.options.start ?? start }, set: {
                            self.options.start = $0
                        }), in: ...end, displayedComponents: .date).accessibilityIdentifier("report.start")
                        DatePicker(L.t("report.end"), selection: Binding(get: { self.options.end ?? end }, set: {
                            self.options.end = $0
                        }), in: start..., displayedComponents: .date).accessibilityIdentifier("report.end")
                    }
                }
                Toggle(L.t("report.select"), isOn: Binding(get: { self.options.selected != nil }, set: { on in
                    self.options.selected = on ? Set(self.photos.map(\.id)) : nil
                })).accessibilityIdentifier("report.select")
                if options.selected != nil {
                    ForEach(photos) { shot in
                        Toggle(shot.stage.label + " · " + Imaging.timestamp(shot), isOn: Binding(
                            get: { self.options.selected?.contains(shot.id) == true },
                            set: { if $0 { self.options.selected?.insert(shot.id) } else { self.options.selected?.remove(shot.id) } }
                        )).accessibilityIdentifier("report.selectPhoto")
                    }
                }
                if pro { Toggle(L.t("report.brand"), isOn: $options.branding).accessibilityIdentifier("report.brand") }
                Button(L.t("report.print"), systemImage: "printer", action: printPDF).accessibilityIdentifier("report.print")
                Button(L.t("report.all"), systemImage: "tray.and.arrow.up", action: exportAll).accessibilityIdentifier("report.all")
            }
            .navigationTitle(L.t("report.options")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.t("action.done")) { self.dismiss() }.accessibilityIdentifier("report.apply")
                }
            }
        }
    }
}
