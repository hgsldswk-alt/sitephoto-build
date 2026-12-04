import Photos
import SwiftUI

struct ShotView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var purchases: Purchases
    @State private var showOriginal = false
    @State private var annotate = false
    @State private var moving = false
    @State private var note = ""
    @State private var share: ShareFile?
    let id: UUID
    private var shot: Shot? { store.library.shots.first { $0.id == id } }

    init(id: UUID, original: Bool = false) {
        self.id = id
        self._showOriginal = State(initialValue: original)
    }

    var body: some View {
        ScrollView {
            if let shot {
                VStack(alignment: .leading, spacing: 12) {
                    if let image = store.thumbnail(shot, original: showOriginal, limit: 1600) {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                    Text(Imaging.timestamp(shot)).font(.footnote.bold())
                    if !shot.address.isEmpty { Label(shot.address, systemImage: "mappin").font(.footnote) }
                    if let gps = shot.gps { Text(gps.text).font(.footnote.monospacedDigit()) }
                    HStack {
                        ActionButton(title: L.t(showOriginal ? "photo.stamped" : "photo.original"),
                                     icon: "rectangle.on.rectangle", id: "photo.toggle",
                                     background: .white, foreground: Theme.ink) { self.showOriginal.toggle() }
                        ActionButton(title: L.t("photo.annotate"), icon: "pencil.tip", id: "photo.annotate") { self.annotate = true }
                    }
                    TextField(L.t("site.note"), text: $note, axis: .vertical)
                        .padding(10).card(10).accessibilityIdentifier("photo.note")
                    ActionButton(title: L.t("photo.reburn"), icon: "arrow.clockwise", id: "photo.reburn",
                                 background: .white, foreground: Theme.ink) {
                        var edited = shot
                        edited.note = String(self.note.prefix(500))
                        self.reburn(edited)
                    }
                    let editable = store.library.jobs.first { $0.id == shot.siteID }.map { !$0.shared || purchases.pro } ?? true
                    if editable {
                        ActionButton(title: L.t("photo.assign"), icon: "folder", id: "photo.assign",
                                     background: .white, foreground: Theme.ink) { self.moving = true }
                    }
                    HStack {
                        ActionButton(title: L.t("action.share"), icon: "square.and.arrow.up", id: "photo.share") {
                            self.share = ShareFile(url: self.store.photo(shot.id, original: self.showOriginal))
                        }
                        ActionButton(title: L.t("photo.saveAlbum"), icon: "photo.badge.arrow.down", id: "photo.album",
                                     background: .white, foreground: Theme.ink) { self.saveToPhotos(shot) }
                    }
                }.padding(18)
            }
        }
        .background(Theme.paper.ignoresSafeArea())
        .navigationTitle(shot?.stage.label ?? L.t("photo.title")).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear { self.note = self.shot?.note ?? "" }
        .sheet(isPresented: $annotate) {
            if let shot, let image = store.thumbnail(shot, original: true, limit: 1600) {
                MarkEditor(image: image, marks: shot.marks) { marks in
                    guard var edited = self.shot else { return false }
                    edited.marks = marks
                    return self.reburn(edited)
                }
            }
        }
        .sheet(isPresented: $moving) {
            NavigationStack {
                List {
                    ForEach(store.library.nearby(nil)) { job in
                        Button(job.title, systemImage: "building.2") {
                            if var edited = self.shot {
                                if edited.siteID != job.id { edited.checkID = nil }
                                edited.siteID = job.id
                                if self.reburn(edited) { self.moving = false }
                            }
                        }.accessibilityIdentifier("photo.target")
                    }
                }
                .navigationTitle(L.t("photo.assign"))
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(L.t("action.close")) { self.moving = false }.accessibilityIdentifier("photo.assignClose")
                    }
                }
            }
        }
        .sheet(item: $share) { file in ShareItems(items: [file.url]) }
    }

    @discardableResult
    private func reburn(_ shot: Shot) -> Bool {
        do {
            try store.reburn(shot)
            showOriginal = false
            return true
        } catch {
            store.message = error.localizedDescription
            return false
        }
    }

    private func saveToPhotos(_ shot: Shot) {
        let file = store.photo(shot.id, original: showOriginal)
        Task { @MainActor in
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                self.store.message = L.t("photo.albumDenied")
                return
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.creationRequestForAssetFromImage(atFileURL: file)
                }
                self.store.message = L.t("photo.albumSaved")
            } catch { self.store.message = error.localizedDescription }
        }
    }
}

struct MarkEditor: View {
    @Environment(\.dismiss) private var dismiss
    let image: UIImage
    @State var marks: [Mark]
    let save: ([Mark]) -> Bool
    @State private var tool = MarkTool.arrow
    @State private var points: [MarkPoint] = []
    @State private var history: [[Mark]] = []
    @State private var move: UUID?
    @State private var text = ""
    @State private var error = false

    var body: some View {
        VStack(spacing: 9) {
            HStack {
                IconButton(icon: "xmark", label: L.t("action.close"), id: "mark.close") { self.dismiss() }
                Text(L.t("photo.annotate")).font(.headline)
                Spacer()
                IconButton(icon: "arrow.uturn.backward", label: L.t("mark.undo"), id: "mark.undo") {
                    if let previous = self.history.popLast() { self.marks = previous; self.move = nil }
                }.disabled(history.isEmpty)
                IconButton(icon: "checkmark", label: L.t("action.save"), id: "mark.save") {
                    if self.save(self.marks) { self.dismiss() } else { self.error = true }
                }
            }
            GeometryReader { geo in
                let box = Imaging.fit(image.size, in: CGRect(origin: .zero, size: geo.size))
                Image(uiImage: image).resizable().frame(width: box.width, height: box.height)
                    .overlay {
                        Canvas { canvas, size in
                            let draft = Mark(tool: tool, points: points, text: text)
                            let layers = points.isEmpty || move != nil ? marks : marks + [draft]
                            canvas.withCGContext { graphics in
                                UIGraphicsPushContext(graphics)
                                Imaging.drawMarks(layers, in: CGRect(origin: .zero, size: size), context: graphics)
                                UIGraphicsPopContext()
                            }
                        }.accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged {
                        self.points.append(self.point($0.location, in: box.size))
                    }.onEnded {
                        self.points.append(self.point($0.location, in: box.size))
                        self.apply()
                    })
                    .position(x: box.midX, y: box.midY)
            }
            .accessibilityIdentifier("mark.canvas")
            if error { Text(L.t("error.storage")).foregroundStyle(Theme.orange).font(.footnote) }
            if tool == .text && move == nil {
                TextField(L.t("mark.text"), text: $text).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("mark.text")
            }
            HStack {
                ForEach(MarkTool.allCases) { item in
                    IconButton(icon: item.symbol, label: item.label, id: "mark.tool." + item.rawValue) {
                        self.tool = item
                        self.move = nil
                    }.foregroundStyle(item == tool && move == nil ? Theme.orange : Theme.ink)
                }
                Menu {
                    ForEach(marks) { mark in
                        let index = (self.marks.firstIndex(where: { $0.id == mark.id }) ?? 0) + 1
                        Button(L.f("mark.layer", index, mark.tool.label)) { self.move = mark.id }
                            .accessibilityIdentifier("mark.select")
                    }
                } label: {
                    Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        .foregroundStyle(move == nil ? Theme.ink : Theme.orange)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.accessibilityLabel(L.t("mark.move")).accessibilityIdentifier("mark.move").disabled(marks.isEmpty)
            }
        }
        .padding(14).background(Theme.paper.ignoresSafeArea())
    }

    private func point(_ location: CGPoint, in size: CGSize) -> MarkPoint {
        MarkPoint(x: min(1, max(0, location.x / max(size.width, 1))),
                  y: min(1, max(0, location.y / max(size.height, 1))))
    }

    private func apply() {
        defer { points.removeAll(keepingCapacity: true) }
        guard let first = points.first, let last = points.last else { return }
        if let move, let index = marks.firstIndex(where: { $0.id == move }) {
            history.append(marks)
            let original = marks[index].points
            let xs = original.map(\.x)
            let ys = original.map(\.y)
            let dx = min(1 - (xs.max() ?? 1), max(-(xs.min() ?? 0), last.x - first.x))
            let dy = min(1 - (ys.max() ?? 1), max(-(ys.min() ?? 0), last.y - first.y))
            marks[index].points = original.map { MarkPoint(x: $0.x + dx, y: $0.y + dy) }
        } else {
            let label = String(text.prefix(120))
            guard tool != .text || !label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            history.append(marks)
            marks.append(Mark(tool: tool, points: tool == .pen ? points : [first, last], text: tool == .text ? label : ""))
        }
    }
}
