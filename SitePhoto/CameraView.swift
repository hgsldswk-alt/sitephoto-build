import SwiftUI

struct CameraView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var location: SiteLocation
    @EnvironmentObject private var purchases: Purchases
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var phase
    @StateObject private var engine = CameraEngine()
    @State private var stage = Stage.before
    @State private var selected: UUID?
    @State private var newJob = false
    @State private var showGhost = true
    @State private var note = ""
    @State private var addingNote = false
    @State private var taking = false
    @State private var error: String?
    let route: CaptureRoute
    let gate: () -> Void
    let done: (Shot?) -> Void

    private var nearby: Job? { store.library.nearest(location.capturePoint) }
    private var chosen: Job? {
        if newJob { return nil }
        if let id = selected ?? route.job { return store.library.jobs.first { $0.id == id } }
        return location.denied ? nil : nearby
    }
    private var mustChoose: Bool {
        chosen == nil && !newJob && location.capturePoint != nil
        && store.library.ownedCount > 0 && !route.fresh
    }
    private var ghostShot: Shot? {
        guard stage == .after, let chosen else { return nil }
        return store.library.photos(chosen.id).first { $0.stage == .before }
    }

    var body: some View {
        let reference = ghostShot
        let ghost = reference.flatMap { self.store.thumbnail($0, original: true, limit: 1200) }
        GeometryReader { _ in
            ZStack {
                Color.black.ignoresSafeArea()
                GeometryReader { surface in
                    ZStack {
                        if Launch.testing {
                            let sample = Launch.state == "new-site" ? "site2" : (stage == .before ? "before" : "after")
                            TileImage(image: Seed.image(sample), width: surface.size.width, height: surface.size.height, radius: 0)
                        } else {
                            LiveCamera(session: engine.session, device: engine.previewDevice)
                        }
                        if showGhost, let ghost {
                            TileImage(image: ghost, width: surface.size.width, height: surface.size.height, radius: 0)
                                .opacity(0.35).allowsHitTesting(false)
                        }
                    }
                }.ignoresSafeArea()
                VStack(spacing: 8) {
                    HStack(alignment: .top) {
                        IconButton(icon: "xmark", label: L.t("action.close"), id: "camera.close") { self.done(nil) }
                            .background(.black.opacity(0.65), in: Circle())
                            .disabled(taking)
                        Spacer()
                        sitePicker
                    }
                    .padding(.horizontal, 14)
                    Spacer(minLength: 0)
                    if engine.unavailable {
                        ActionButton(title: L.t("error.camera"), icon: "gearshape", id: "camera.settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { self.openURL(url) }
                        }.padding(.horizontal, 14)
                    }
                    if let error {
                        Text(error).font(.footnote.bold()).padding(8)
                            .background(Theme.ink, in: RoundedRectangle(cornerRadius: 9))
                            .accessibilityIdentifier("camera.error")
                    }
                    HStack(alignment: .bottom) {
                        if let reference, ghost != nil {
                            Button { self.showGhost.toggle() } label: {
                                Label(reference.date.formatted(.dateTime.month().day()),
                                      systemImage: showGhost ? "square.on.square" : "eye.slash")
                                    .font(.caption.bold()).padding(8).frame(minHeight: 44)
                                    .background(.black.opacity(0.68), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(L.t("capture.ghost"))
                            .accessibilityIdentifier("camera.ghost")
                        }
                        Spacer()
                        Text(watermarkPreview).font(.system(size: 11, weight: .semibold))
                            .multilineTextAlignment(.trailing).lineLimit(5).padding(7)
                            .background(.black.opacity(0.64), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .padding(.horizontal, 14)
                    if addingNote {
                        TextField(L.t("site.note"), text: $note)
                            .font(.footnote).padding(10)
                            .background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 8))
                            .padding(.horizontal, 14).submitLabel(.done)
                            .accessibilityIdentifier("camera.noteField")
                    }
                    controls
                }
            }
            .foregroundStyle(.white)
        }
        .statusBarHidden(false)
        .task {
            self.stage = self.route.stage
            self.newJob = self.route.fresh
            if Launch.testing || self.location.status != .notDetermined { self.location.request() }
        }
        .onChange(of: engine.ready) { _, ready in
            if ready { self.location.request() }
        }
        .task(id: phase) {
            guard !Launch.testing else { return }
            if phase == .active { await engine.start() } else { engine.stop() }
        }
        .onDisappear { self.engine.stop() }
    }

    private var watermarkPreview: String {
        var shot = Shot(checkID: chosen?.id == route.job ? route.check : nil, gps: location.capturePoint,
                        address: location.captureAddress, stage: stage, note: note)
        let stamp = purchases.pro ? store.library.prefs.stamp : Stamp()
        shot.stamp = stamp
        if stamp.style == .kokuban {
            return Imaging.boardRows(shot, job: chosen, stamp: stamp).map { $0.0 + "  " + $0.1 }.joined(separator: "\n")
        }
        return Imaging.lines(shot, job: chosen, stamp: stamp).joined(separator: "\n")
    }

    private var sitePicker: some View {
        Menu {
            Button(L.t("home.new"), systemImage: "plus") { self.pickNew() }
                .accessibilityIdentifier("camera.new")
            ForEach(store.library.nearby(location.capturePoint)) { job in
                Button(job.title, systemImage: "building.2") {
                    self.selected = job.id
                    self.newJob = false
                    self.error = nil
                }.accessibilityIdentifier("camera.chooseSite")
            }
        } label: {
            Label(pickerTitle, systemImage: "location.fill")
                .font(.footnote.bold()).lineLimit(2).padding(10).frame(minHeight: 44)
                .foregroundStyle(Theme.ink)
                .background(mustChoose ? Theme.warning : Theme.gold, in: RoundedRectangle(cornerRadius: 16))
        }
        .accessibilityIdentifier("camera.site")
        .disabled(taking || route.check != nil)
    }

    private var pickerTitle: String {
        if let chosen {
            if let gps = location.capturePoint, let site = chosen.gps {
                let distance = site.location.distance(from: gps.location)
                let label = store.library.prefs.feet ? L.f("distance.ft", Int(distance * 3.28084)) : L.f("distance.m", Int(distance))
                return chosen.title + " · " + label
            }
            return chosen.title
        }
        if newJob { return store.title(at: location.captureAddress, gps: location.capturePoint) }
        return location.capturePoint == nil ? L.t("site.unassigned") : L.t("capture.newPrompt")
    }

    private var controls: some View {
        VStack(spacing: 9) {
            if mustChoose {
                HStack {
                    ActionButton(title: L.t("home.new"), icon: "plus", id: "camera.quickNew",
                                 background: Theme.warning, foreground: Theme.ink) { self.pickNew() }
                    Text(L.t("capture.orChoose")).font(.caption).foregroundStyle(.white)
                }
                .padding(.horizontal, 14)
            }
            HStack(spacing: 14) {
                ForEach(Stage.allCases) { value in
                    Button { self.stage = value } label: {
                        Text(value.label).font(.footnote.bold())
                            .foregroundStyle(stage == value ? Theme.gold : .white.opacity(0.76))
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityIdentifier("camera.stage." + value.rawValue)
                    .accessibilityAddTraits(stage == value ? .isSelected : [])
                }
            }
            ZStack(alignment: .leading) {
                Button(action: self.capture) {
                    Circle().fill(Theme.orange).frame(width: 72, height: 72)
                        .overlay { Circle().strokeBorder(.white, lineWidth: 5) }
                        .overlay { if taking { ProgressView().tint(.white) } }
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L.t("capture.open"))
                .accessibilityIdentifier("camera.shutter")
                .disabled(taking || (!Launch.testing && !engine.ready))
                .frame(maxWidth: .infinity)
                IconButton(icon: "note.text", label: L.t("site.note"), id: "camera.note") { self.addingNote.toggle() }
                    .foregroundStyle(addingNote ? Theme.gold : .white)
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 10)
        .background(.black.opacity(0.8))
    }

    private func pickNew() {
        guard Access.allowsNewJob(count: store.library.ownedCount, pro: purchases.pro) else { gate(); return }
        newJob = true
        selected = nil
        error = nil
    }

    private func capture() {
        guard !mustChoose else { error = L.t("capture.chooseFirst"); return }
        let gps = location.capturePoint
        let address = (gps == nil || (!location.connected && !Launch.testing)) ? "" : location.captureAddress
        let existing = chosen
        let make = newJob || (!location.denied && existing == nil && gps != nil && store.library.ownedCount == 0)
        guard !make || Access.allowsNewJob(count: store.library.ownedCount, pro: purchases.pro) else { gate(); return }
        let fresh = make ? Job(title: store.title(at: address, gps: gps), address: address, gps: gps,
                               checklist: store.library.prefs.checklist.map { Check(title: L.t("task." + $0)) }) : nil
        let shot = Shot(siteID: existing?.id, checkID: existing?.id == route.job ? route.check : nil,
                        gps: gps, address: address, stage: stage, note: String(note.prefix(500)))
        error = nil
        taking = true
        let complete: (Result<Data, Error>) -> Void = { result in
            defer { self.taking = false }
            do {
                let saved = try self.store.save(original: result.get(), shot: shot, newJob: fresh, pro: self.purchases.pro)
                self.done(saved)
            } catch { self.error = error.localizedDescription }
        }
        if Launch.testing {
            let name = stage == .after ? "after" : stage == .before ? "before" : "site1"
            if let bytes = Seed.image(name)?.jpegData(compressionQuality: 0.92) { complete(.success(bytes)) }
            else { complete(.failure(SiteError.photo)) }
        } else {
            engine.take(complete: complete)
        }
    }
}
