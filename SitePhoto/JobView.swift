import MapKit
import StoreKit
import SwiftUI

struct JobView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var purchases: Purchases
    @Environment(\.openURL) private var openURL
    @Environment(\.requestReview) private var requestReview
    @State private var editing = false
    @State private var taskTitle = ""
    @State private var comparison = false
    @State private var expandedCheck: UUID?
    @State private var reviewAfterShare = false
    @State private var share: ShareFile?
    @State private var combined: CombinedFiles?
    let id: UUID?
    let open: (Route) -> Void
    let capture: (CaptureRoute) -> Void
    let gate: () -> Void

    var job: Job? { store.library.jobs.first { $0.id == id } }
    var shots: [Shot] { store.library.photos(id) }
    var writable: Bool { job.map { $0.archived == nil && (!$0.shared || purchases.pro) } ?? false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let job {
                    address(job)
                    IconTile(title: L.t("wall.title"), icon: "square.grid.2x2", id: "job.walls", color: Theme.warning) {
                        self.open(.walls(job.id))
                    }
                    if let before = shots.first(where: { $0.stage == .before }),
                       let after = shots.first(where: { $0.stage == .after }) {
                        if comparison {
                            CompareSlider(before: store.thumbnail(before), after: store.thumbnail(after))
                        }
                    }
                    if writable, shots.contains(where: { $0.stage == .before }),
                       !shots.contains(where: { $0.stage == .after }) {
                        IconTile(title: L.t("home.takeAfter"), icon: "camera", id: "home.takeAfter", color: Theme.mist) {
                            self.capture(CaptureRoute(job: self.id, stage: .after))
                        }
                    }
                }
                timeline
                if let job {
                    checklist(job)
                    if !job.note.isEmpty { Label(job.note, systemImage: "note.text").font(.subheadline) }
                    ActionButton(title: L.t("report.daily"), icon: "calendar", id: "job.daily",
                                 background: .white, foreground: Theme.ink) { self.report(true) }
                }
            }
            .padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 90)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("job.screen")
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(job?.title ?? L.t("site.unassigned"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                IconButton(icon: "doc.richtext", label: L.t("report.title"), id: "job.report") { self.report(false) }
                Menu {
                    if self.shots.contains(where: { $0.stage == .before }) && self.shots.contains(where: { $0.stage == .after }) {
                        Button(L.t("report.compare"), systemImage: "rectangle.split.2x1") { self.comparison.toggle() }
                            .accessibilityIdentifier("job.compare")
                    }
                    Button(L.t("site.map"), systemImage: "map") { self.pro { self.open(.map(self.id)) } }
                        .accessibilityIdentifier("job.map")
                    if writable, let job {
                        Button(L.t("action.edit"), systemImage: "pencil") { self.editing = true }
                            .accessibilityIdentifier("job.edit")
                        if !job.shared {
                            Button(L.t("site.archive"), systemImage: "checkmark.seal") { self.store.archive(job.id) }
                                .accessibilityIdentifier("job.archive")
                        }
                    }
                    if let job, job.archived != nil, !job.shared {
                        Button(L.t("site.reopen"), systemImage: "arrow.uturn.backward") {
                            self.store.edit { next in
                                if let index = next.jobs.firstIndex(where: { $0.id == job.id }) { next.jobs[index].archived = nil }
                            }
                        }.accessibilityIdentifier("job.reopen")
                    }
                    Button(L.t("report.zip"), systemImage: "archivebox") { self.exportOriginals() }
                        .accessibilityIdentifier("job.zip")
                    Button(L.t("report.all"), systemImage: "tray.and.arrow.up") {
                        self.pro { self.exportCombined() }
                    }.accessibilityIdentifier("job.exportAll")
                    Button(L.t("package.team"), systemImage: "shippingbox") {
                        self.pro {
                            if let job = self.job { self.export { try self.store.package(job: job) } }
                        }
                    }.accessibilityIdentifier("job.team").disabled(job == nil)
                    Button(L.t("report.kmz"), systemImage: "map") {
                        self.pro { self.export { try self.store.kmz(self.shots) } }
                    }.accessibilityIdentifier("job.kmz")
                } label: {
                    Image(systemName: "ellipsis.circle").frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityIdentifier("job.menu")
            }
        }
        .overlay(alignment: .bottom) {
            if writable {
                CameraButton(id: "job.camera", size: 64) {
                    self.capture(CaptureRoute(job: self.id, stage: .after))
                }
                .padding(.bottom, 10)
            }
        }
        .sheet(isPresented: $editing) {
            if let job { JobEditor(job: job).environmentObject(store) }
        }
        .sheet(item: $share) { file in ShareItems(items: [file.url]) }
        .sheet(item: $combined, onDismiss: {
            if self.reviewAfterShare && !Launch.testing && self.store.message == nil { self.requestReview() }
            self.reviewAfterShare = false
        }) { value in
            ShareItems(items: value.urls) { sent in
                if sent { self.reviewAfterShare = self.store.countReportExport() }
            }
        }
    }

    private func address(_ job: Job) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "mappin.circle.fill").foregroundStyle(Theme.orange)
            Text(job.address.isEmpty ? job.gps?.text ?? L.t("site.noAddress") : job.address)
                .font(.footnote).frame(maxWidth: .infinity, alignment: .leading)
            Button {
                UIPasteboard.general.string = job.address.isEmpty ? job.gps?.text : job.address
                self.store.message = L.t("site.copied")
            } label: {
                Text(L.t("site.copyAddress")).font(.caption.weight(.bold))
                    .foregroundStyle(Theme.ink).frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("job.copyAddress")
            .disabled(job.address.isEmpty && job.gps == nil)
            IconButton(icon: "arrow.triangle.turn.up.right.diamond", label: L.t("site.navigate"), id: "job.navigate") {
                self.navigate(job)
            }
            .disabled(job.address.isEmpty && job.gps == nil)
        }
        .padding(.leading, 10).card(12)
    }

    private func navigate(_ job: Job) {
        if let gps = job.gps {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: gps.location.coordinate))
            item.name = job.title
            item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDriving])
        } else {
            var query = URLComponents(string: "https://maps.apple.com/")
            query?.queryItems = [URLQueryItem(name: "daddr", value: job.address)]
            if let url = query?.url { openURL(url) }
        }
    }

    private var timeline: some View {
        let groups = Dictionary(grouping: shots, by: Reports.day).sorted { $0.key > $1.key }
        return VStack(alignment: .leading, spacing: 8) {
            if groups.isEmpty {
                Label(L.t("site.noPhotos"), systemImage: "photo.on.rectangle")
                    .font(.subheadline).foregroundStyle(Theme.muted)
            }
            ForEach(groups, id: \.key) { day, photos in
                Text(day + " · " + L.f("count.photos", photos.count))
                    .font(.caption.bold()).foregroundStyle(Theme.muted)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                    ForEach(photos) { shot in
                        Button { self.open(.photo(shot.id)) } label: {
                            GeometryReader { geo in
                                TileImage(image: self.store.thumbnail(shot, limit: 350), width: geo.size.width, height: 84)
                                    .overlay(alignment: .bottomTrailing) {
                                        Text(shot.date.formatted(.dateTime.hour().minute())).font(.caption2.bold())
                                            .foregroundStyle(.white).padding(4)
                                            .background(.black.opacity(0.58), in: RoundedRectangle(cornerRadius: 5))
                                            .padding(3)
                                    }
                            }.frame(height: 84)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(shot.stage.label + " " + Imaging.timestamp(shot))
                        .accessibilityIdentifier("job.photo")
                    }
                }
            }
        }
    }

    private func checklist(_ job: Job) -> some View {
        let complete = job.checklist.filter { $0.completed != nil }.count
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(L.t("site.checklist")).font(.headline)
                Spacer()
                Text(L.f("count.check", complete, job.checklist.count)).font(.caption).foregroundStyle(Theme.muted)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(job.checklist) { check in
                    checkRow(check, job: job)
                    if expandedCheck == check.id {
                        let items = self.shots.filter { $0.checkID == check.id }
                        ScrollView(.horizontal) {
                            LazyHStack(spacing: 6) {
                                ForEach(items) { photo in
                                    Button { self.open(.photo(photo.id)) } label: {
                                        TileImage(image: self.store.thumbnail(photo, limit: 210), width: 66, height: 46)
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(Imaging.timestamp(photo))
                                    .accessibilityIdentifier("check.attached")
                                }
                            }
                        }.frame(height: 50).padding(.bottom, 4)
                    }
                    Divider()
                }
                if writable {
                    HStack {
                        TextField(L.t("site.addCheck"), text: $taskTitle).accessibilityIdentifier("job.checkName")
                            .onSubmit { self.addCheck(job) }
                        IconButton(icon: "plus.circle.fill", label: L.t("site.addCheck"), id: "job.addCheck") {
                            self.addCheck(job)
                        }
                    }
                } else if job.checklist.isEmpty {
                    Text(L.t("report.noChecks")).font(.footnote).padding(8)
                }
            }.padding(.horizontal, 12).card(14)
        }
    }

    private func checkRow(_ check: Check, job: Job) -> some View {
        let photos = shots.filter { $0.checkID == check.id }
        return HStack {
            IconButton(icon: check.completed == nil ? "square" : "checkmark.square.fill",
                       label: check.completed == nil ? L.t("site.markDone") : L.t("site.markOpen"),
                       id: "job.checkToggle") {
                self.update(job) { edited in
                    if let i = edited.checklist.firstIndex(where: { $0.id == check.id }) {
                        edited.checklist[i].completed = check.completed == nil ? .now : nil
                    }
                }
            }.foregroundStyle(check.completed == nil ? Theme.gold : Theme.orange).disabled(!writable)
            Text(check.title).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
            if let latest = photos.first {
                Button {
                    if photos.count == 1 { self.open(.photo(latest.id)) }
                    else { self.expandedCheck = self.expandedCheck == check.id ? nil : check.id }
                } label: {
                    TileImage(image: self.store.thumbnail(latest, limit: 140), width: 44, height: 32)
                        .overlay(alignment: .bottomTrailing) {
                            Text("\(photos.count)").font(.caption2.bold()).padding(2).background(.white)
                        }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("job.checkPhoto")
            }
            if writable {
                IconButton(icon: "camera", label: L.t("site.checkCapture"), id: "job.checkCapture") {
                    self.capture(CaptureRoute(job: job.id, check: check.id, stage: .after))
                }
                .foregroundStyle(Theme.ink)
            }
        }
    }

    private func addCheck(_ job: Job) {
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        update(job) { $0.checklist.append(Check(title: String(title.prefix(140)))) }
        taskTitle = ""
    }

    private func update(_ job: Job, change: (inout Job) -> Void) {
        store.edit { next in
            if let i = next.jobs.firstIndex(where: { $0.id == job.id }) { change(&next.jobs[i]) }
        }
    }

    private func report(_ daily: Bool) {
        if store.library.access.allows(daily ? .daily : .report, pro: purchases.pro) { open(.report(id, daily)) }
        else { gate() }
    }

    private func pro(_ action: () -> Void) {
        if purchases.pro { action() } else { gate() }
    }

    private func exportOriginals() {
        guard store.library.access.allows(.zip, pro: purchases.pro) else { gate(); return }
        export {
            guard !self.shots.isEmpty else { throw SiteError.empty }
            let url = try self.store.originalZip(self.shots)
            if !self.purchases.pro { try self.store.use(.zip, pro: false) }
            return url
        }
    }

    private func exportCombined() {
        var options = ReportOptions()
        options.branding = !store.library.prefs.hideBrand
        let title = job ?? Job(title: L.t("site.unassigned"))
        let bytes = Reports.pdf(job: title, photos: shots, options: options, logo: store.logo) {
            self.store.thumbnail($0, limit: 1600)
        }
        do { combined = CombinedFiles(urls: try store.combinedReport(bytes, shots: shots)) }
        catch { store.message = error.localizedDescription }
    }

    private func export(_ file: () throws -> URL) {
        do { share = ShareFile(url: try file()) }
        catch { store.message = error.localizedDescription }
    }
}

private struct CombinedFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

struct JobEditor: View {
    @EnvironmentObject private var store: Store
    @Environment(\.dismiss) private var dismiss
    @State var job: Job
    var creating = false
    var pro = false
    var created: (UUID) -> Void = { _ in }
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                TextField(L.t("site.title"), text: $job.title).accessibilityIdentifier("job.editTitle")
                TextField(L.t("site.address"), text: $job.address).accessibilityIdentifier("job.editAddress")
                TextField(L.t("site.order"), text: $job.workOrder).accessibilityIdentifier("job.editOrder")
                TextField(L.t("site.note"), text: $job.note, axis: .vertical).accessibilityIdentifier("job.editNote")
                if let error { Text(error).foregroundStyle(.red) }
            }
            .navigationTitle(L.t(creating ? "wall.newJob" : "action.edit"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("action.close")) { self.dismiss() }.accessibilityIdentifier("job.editClose")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.t("action.save")) {
                        self.save()
                    }.accessibilityIdentifier("job.editSave")
                        .disabled(job.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func save() {
        var next = store.library
        let title = job.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if creating {
                guard Access.allowsNewJob(count: next.ownedCount, pro: pro) else { throw SiteError.limit }
                var new = job
                new.title = title
                next.jobs.append(new)
            } else {
                guard let index = next.jobs.firstIndex(where: { $0.id == job.id }) else { throw SiteError.storage }
                next.jobs[index].title = title
                next.jobs[index].address = job.address
                next.jobs[index].workOrder = job.workOrder
                next.jobs[index].note = job.note
            }
            try store.commit(next)
            dismiss()
            if creating { created(job.id) }
        } catch { self.error = error.localizedDescription }
    }
}

struct PhotoMap: View {
    @EnvironmentObject private var store: Store
    @State private var position = MapCameraPosition.automatic
    let id: UUID?
    let open: (Route) -> Void

    var body: some View {
        let photos = store.library.photos(id).filter { $0.gps != nil }
        Group {
            if photos.isEmpty { ContentUnavailableView(L.t("site.noMap"), systemImage: "mappin.slash") }
            else {
                Map(position: $position) {
                    ForEach(photos) { photo in
                        if let gps = photo.gps {
                            Annotation(photo.stage.label, coordinate: gps.location.coordinate) {
                                Button { self.open(.photo(photo.id, original: true)) } label: {
                                    TileImage(image: self.store.thumbnail(photo, limit: 140), width: 44, height: 44)
                                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(.white, lineWidth: 2) }
                                }.buttonStyle(.plain).accessibilityIdentifier("map.photo")
                            }
                        }
                    }
                }.accessibilityIdentifier("map.surface")
            }
        }
        .navigationTitle(L.t("site.map")).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
    }
}
