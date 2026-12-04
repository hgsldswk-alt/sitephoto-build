import SwiftUI

private func wallDecimal(_ text: String) -> Double? {
    let separator = Locale.current.decimalSeparator ?? "."
    return Double(text.trimmingCharacters(in: .whitespacesAndNewlines)
        .replacingOccurrences(of: separator, with: "."))
}

struct WallRoomDraft: Identifiable {
    private var room: WallRoom
    var widths: [WallSide: String]
    var heights: [WallSide: String]
    var title: String
    var id: UUID { room.id }
    var editing: Bool { !room.walls.isEmpty }

    init(room: WallRoom = WallRoom(title: "", walls: [:])) {
        self.room = room
        title = room.title
        widths = room.walls.mapValues { $0.width.wallNumber }
        heights = room.walls.mapValues { $0.height.wallNumber }
    }

    var result: WallRoom? {
        var updated = room
        updated.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !updated.title.isEmpty else { return nil }
        for side in WallSide.allCases {
            guard let width = wallDecimal(widths[side, default: ""]),
                  let height = wallDecimal(heights[side, default: ""]) else { return nil }
            updated.walls[side] = WallSize(width: width, height: height)
        }
        return updated.valid ? updated : nil
    }
}

struct WallRoomEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var draft: WallRoomDraft
    @State private var error: String?
    let save: (WallRoom) throws -> Void

    var body: some View {
        NavigationStack {
            Form {
                TextField(L.t("wall.roomName"), text: $draft.title)
                    .accessibilityIdentifier("wall.roomName")
                Section {
                    ForEach(WallSide.allCases) { side in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(side.label).font(.subheadline.bold())
                            HStack {
                                measurement("wall.width", id: "wall.width." + side.rawValue,
                                            text: Binding(get: { self.draft.widths[side, default: ""] },
                                                          set: { self.draft.widths[side] = $0 }))
                                measurement("wall.height", id: "wall.height." + side.rawValue,
                                            text: Binding(get: { self.draft.heights[side, default: ""] },
                                                          set: { self.draft.heights[side] = $0 }))
                            }
                        }
                    }
                } footer: {
                    Text(L.t("wall.roomHelp"))
                }
                if let error { Text(error).foregroundStyle(.red) }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(L.t(draft.editing ? "wall.editRoom" : "wall.newRoom"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("action.close")) { self.dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L.t("action.save")) {
                        guard let room = self.draft.result else { self.error = L.t("wall.invalid"); return }
                        do { try self.save(room); self.dismiss() }
                        catch { self.error = error.localizedDescription }
                    }.accessibilityIdentifier("wall.roomSave")
                }
            }
        }
    }
}

private func measurement(_ label: String, id: String, text: Binding<String>) -> some View {
    VStack(alignment: .leading, spacing: 4) {
        Text(L.t(label)).font(.caption).foregroundStyle(Theme.muted)
        TextField(L.t(label), text: text).keyboardType(.decimalPad)
            .textFieldStyle(.roundedBorder).accessibilityIdentifier(id)
    }
}

struct WallPinDetail: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var purchases: Purchases
    @Environment(\.dismiss) private var dismiss
    @State private var x = ""
    @State private var y = ""
    @State private var proofCamera = false
    @State private var original: WallOriginal?
    @State private var error: String?
    @FocusState private var editing: Bool
    let jobID: UUID
    let roomID: UUID
    let pinID: UUID
    let writable: Bool

    private var room: WallRoom? {
        store.library.jobs.first { $0.id == jobID }?.wallRooms?.first { $0.id == roomID }
    }
    private var pin: WallPin? { room?.pins.first { $0.id == pinID } }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let pin {
                    VStack(alignment: .leading, spacing: 16) {
                        photo(pin, proof: false)
                        Text(pin.side.label + " · " + pin.coordinates).font(.headline)
                        Text(L.t(pin.measured ? "wall.measured" : "wall.estimated")).font(.footnote)
                            .foregroundStyle(Theme.muted)
                        if writable {
                            HStack {
                                measurement("wall.x", id: "wall.x", text: $x)
                                measurement("wall.y", id: "wall.y", text: $y)
                            }.focused($editing)
                            ActionButton(title: L.t("wall.saveMeasure"), icon: "ruler", id: "wall.pinSave") {
                                self.saveMeasurement(pin)
                            }
                            if let error { Text(error).font(.footnote).foregroundStyle(.red) }
                        }
                        if pin.hasProof { photo(pin, proof: true) }
                        else if writable {
                            ActionButton(title: L.t("wall.addProof"), icon: "camera",
                                         id: "wall.proof", background: Theme.warning, foreground: Theme.ink) {
                                self.editing = false
                                self.proofCamera = true
                            }
                        }
                    }.padding(18)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.paper.ignoresSafeArea())
            .navigationTitle(L.t("wall.pinTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("action.close")) { self.dismiss() }.accessibilityIdentifier("wall.pinClose")
                }
            }
        }
        .onAppear {
            if let pin {
                self.x = pin.point.x.wallNumber
                self.y = pin.point.y.wallNumber
            }
        }
        .fullScreenCover(isPresented: $proofCamera) {
            WallCamera(proof: true) { data in
                guard let pin = self.pin else { throw SiteError.wall }
                try self.store.saveWallPin(pin, image: data, proof: true, jobID: self.jobID,
                                           roomID: self.roomID, pro: self.purchases.pro)
            }
        }
        .sheet(item: $original) { photo in WallOriginalView(photo: photo) }
    }

    private func photo(_ pin: WallPin, proof: Bool) -> some View {
        let url = store.wallImage(pin, proof: proof)
        let title = L.t(proof ? "wall.proofPhoto" : "wall.original")
        return Button { self.original = WallOriginal(url: url, title: title) } label: {
            VStack(alignment: .leading, spacing: 6) {
                if let image = Imaging.thumbnail(url, limit: 1080) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 240)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
                Label(title, systemImage: "arrow.up.left.and.arrow.down.right").font(.footnote.bold())
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading).card()
        }.buttonStyle(.plain)
    }

    private func saveMeasurement(_ pin: WallPin) {
        guard let x = wallDecimal(x), let y = wallDecimal(y) else { self.error = L.t("wall.invalid"); return }
        var updated = pin
        updated.point = MarkPoint(x: x, y: y)
        updated.measured = true
        do {
            try store.saveWallPin(updated, jobID: jobID, roomID: roomID, pro: purchases.pro)
            error = nil
            editing = false
        } catch { self.error = error.localizedDescription }
    }
}

private struct WallOriginal: Identifiable {
    let url: URL
    let title: String
    var id: URL { url }
}

private struct WallOriginalView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var zoom: CGFloat = 1
    let photo: WallOriginal

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                if let image = UIImage(contentsOfFile: photo.url.path) {
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(width: geo.size.width * zoom, height: geo.size.height * zoom)
                    }
                }
            }
            .navigationTitle(photo.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(L.t("action.close")) { self.dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        self.zoom = self.zoom == 1 ? 2.5 : 1
                    } label: { Label(L.t("wall.zoom"), systemImage: "magnifyingglass") }
                }
            }
        }
    }
}

struct WallCamera: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var camera = CameraEngine()
    @State private var busy = false
    @State private var error: String?
    let proof: Bool
    let save: (Data) throws -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if Launch.testing, let image = Seed.image(proof ? "site2" : "before") {
                Image(uiImage: image).resizable().scaledToFill().ignoresSafeArea()
                    .accessibilityHidden(true)
            } else {
                LiveCamera(session: camera.session, device: camera.previewDevice).ignoresSafeArea()
            }
            VStack {
                HStack {
                    Text(L.t(proof ? "wall.proofPhoto" : "wall.original")).font(.headline)
                    Spacer()
                    IconButton(icon: "xmark", label: L.t("action.close"), id: "wall.cameraClose") { self.dismiss() }
                        .disabled(busy)
                }
                .padding(.horizontal, 14).background(.black.opacity(0.7), in: Capsule())
                Spacer()
                if let message = error ?? (camera.unavailable ? L.t("error.camera") : nil) {
                    Text(message).font(.footnote).padding(10).background(.black.opacity(0.8), in: Capsule())
                }
                CameraButton(id: "wall.shutter", action: self.take).disabled(busy || (!Launch.testing && !camera.ready))
            }
            .foregroundStyle(.white).padding()
        }
        .task { if !Launch.testing { await camera.start() } }
        .onDisappear { camera.stop() }
    }

    private func take() {
        busy = true
        if Launch.testing {
            if let data = Seed.image(proof ? "site2" : "before")?.jpegData(compressionQuality: 0.9) {
                finish(.success(data))
            } else { finish(.failure(SiteError.photo)) }
        } else { camera.take(complete: self.finish) }
    }

    private func finish(_ result: Result<Data, Error>) {
        do { try save(result.get()); dismiss() }
        catch { self.error = error.localizedDescription; busy = false }
    }
}
