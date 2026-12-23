import SwiftUI

struct WallView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var purchases: Purchases
    @State private var roomID: UUID?
    @State private var editor: WallRoomDraft?
    @State private var capture: WallCapture?
    @State private var selectedPin: WallPin?
    @State private var preview: WallPDF?
    @State private var exporting = false
    let jobID: UUID
    let gate: () -> Void

    private var job: Job? { store.library.jobs.first { $0.id == jobID } }
    private var rooms: [WallRoom] { job?.wallRooms ?? [] }
    private var room: WallRoom? { rooms.first { $0.id == roomID } ?? rooms.first }
    private var writable: Bool { job.map { $0.archived == nil && (!$0.shared || purchases.pro) } ?? false }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if let job {
                    header(job)
                    if let room {
                        Text(L.t(writable ? "wall.tap" : "wall.readOnly"))
                            .font(.footnote).foregroundStyle(Theme.muted)
                        chart(room)
                        ActionButton(title: L.t("wall.export"), icon: "doc.richtext", id: "wall.export") {
                            self.export(room, job: job)
                        }.disabled(exporting)
                        if !room.pins.isEmpty { pinList(room) }
                    } else {
                        VStack(spacing: 14) {
                            Image(systemName: "square.grid.2x2").font(.system(size: 50, weight: .light))
                                .foregroundStyle(Theme.ink).padding(20)
                                .background(Theme.warning, in: RoundedRectangle(cornerRadius: 20))
                                .accessibilityHidden(true)
                            Text(L.t("wall.empty")).font(.subheadline).multilineTextAlignment(.center)
                            if writable || (job.shared && job.archived == nil) {
                                ActionButton(title: L.t("wall.newRoom"), icon: "plus", id: "wall.newRoom") {
                                    if self.writable { self.editor = WallRoomDraft() } else { self.gate() }
                                }
                            }
                        }.padding(18).frame(maxWidth: .infinity).card()
                    }
                }
            }
            .padding(18)
        }
        .background(Theme.paper.ignoresSafeArea())
        .foregroundStyle(Theme.text)
        .navigationTitle(L.t("wall.title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .accessibilityIdentifier("wall.screen")
        .sheet(item: $editor) { draft in
            WallRoomEditor(draft: draft) { updated in
                try self.store.saveRoom(updated, for: self.jobID, pro: self.purchases.pro)
                self.roomID = updated.id
            }
        }
        .sheet(item: $selectedPin) { pin in
            if let room {
                WallPinDetail(jobID: jobID, roomID: room.id, pinID: pin.id, writable: writable)
            }
        }
        .fullScreenCover(item: $capture) { request in
            WallCamera(proof: false) { data in
                try self.store.saveWallPin(request.pin, image: data, jobID: self.jobID,
                                           roomID: request.roomID, pro: self.purchases.pro)
            }
        }
        .sheet(item: $preview) { document in WallPDFView(document: document) }
    }

    private func header(_ job: Job) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 6) {
                Text(job.title).font(.caption.weight(.medium)).foregroundStyle(Theme.muted)
                if let room {
                    Menu {
                        ForEach(rooms) { candidate in
                            Button(candidate.title, systemImage: candidate.id == room.id ? "checkmark" : "square") {
                                self.roomID = candidate.id
                            }
                        }
                        if writable {
                            Button(L.t("wall.newRoom"), systemImage: "plus") { self.editor = WallRoomDraft() }
                            Button(L.t("wall.editRoom"), systemImage: "pencil") { self.editor = WallRoomDraft(room: room) }
                        } else if job.shared && job.archived == nil {
                            Button(L.t("wall.newRoom"), systemImage: "plus", action: gate)
                        }
                    } label: {
                        Label(room.title, systemImage: "chevron.down.circle")
                            .font(.title2.bold()).multilineTextAlignment(.leading)
                    }.accessibilityIdentifier("wall.rooms")
                } else {
                    Text(L.t("wall.roomHeading")).font(.title2.bold())
                }
            }
            Spacer(minLength: 8)
            if let room {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(room.pins.count.formatted()).font(.system(size: 28, weight: .bold, design: .rounded))
                    Text(L.t("wall.pins")).font(.caption).foregroundStyle(Theme.muted)
                }
            }
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 18).fill(LinearGradient(colors: [Theme.warning, .white],
                                                                  startPoint: .topLeading, endPoint: .bottomTrailing))
        }
    }

    private func chart(_ room: WallRoom) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            ForEach(WallSide.allCases) { side in
                if let size = room.walls[side] {
                    WallPanel(side: side, size: size,
                              pins: room.pins.enumerated().filter { $0.element.side == side }.map {
                                  NumberedWallPin(number: $0.offset + 1, pin: $0.element)
                              }, add: writable ? { point in
                                  self.capture = WallCapture(roomID: room.id, pin: WallPin(side: side, point: point))
                              } : nil, open: { self.selectedPin = $0 })
                }
            }
        }
    }

    private func pinList(_ room: WallRoom) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L.t("wall.pins")).font(.headline)
            ForEach(Array(room.pins.enumerated()), id: \.element.id) { index, pin in
                Button { self.selectedPin = pin } label: {
                    HStack(spacing: 10) {
                        TileImage(image: Imaging.thumbnail(store.wallImage(pin), limit: 140), width: 40, height: 40)
                        VStack(alignment: .leading, spacing: 3) {
                            Text("#\(index + 1) · " + pin.side.label).font(.subheadline.bold())
                            Text(pin.coordinates).font(.caption).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                    }.padding(10).card()
                }.buttonStyle(.plain).accessibilityIdentifier("wall.pinRow.\(index + 1)")
            }
        }
    }

    private func export(_ room: WallRoom, job: Job) {
        exporting = true
        let root = store.photoFolder
        Task {
            defer { self.exporting = false }
            do {
                let data = try await Task.detached(priority: .userInitiated) {
                    try WallReport.pdf(room: room, jobTitle: job.title, photoFolder: root)
                }.value
                let url = try self.store.file("WallRecord.pdf", bytes: data)
                self.preview = WallPDF(data: data, url: url)
            } catch {
                self.store.message = error.localizedDescription
            }
        }
    }
}

private struct WallCapture: Identifiable {
    let roomID: UUID
    let pin: WallPin
    var id: UUID { pin.id }
}

private struct NumberedWallPin: Identifiable {
    let number: Int
    let pin: WallPin
    var id: UUID { pin.id }
}

private struct WallPanel: View {
    let side: WallSide
    let size: WallSize
    let pins: [NumberedWallPin]
    let add: ((MarkPoint) -> Void)?
    let open: (WallPin) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(side.label).font(.subheadline.bold())
                    Text(size.label).font(.caption2).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                if let add {
                    IconButton(icon: "camera.badge.plus", label: side.label + " · " + L.t("wall.add"),
                               id: "wall.add." + side.rawValue) {
                        add(MarkPoint(x: self.size.width / 2, y: self.size.height / 2))
                    }
                }
            }
            GeometryReader { geo in
                let area = geo.size
                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(pins.isEmpty ? Theme.paper : Theme.warning)
                        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.gold.opacity(0.65)) }
                        .overlay {
                            if let add {
                                Color.clear.contentShape(Rectangle()).onTapGesture(coordinateSpace: .local) { point in
                                    add(MarkPoint(x: self.coordinate((point.x - 14) / max(1, area.width - 28), self.size.width),
                                                  y: self.coordinate(1 - (point.y - 14) / max(1, area.height - 28), self.size.height)))
                                }
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(side.label + " · " + L.t("wall.add"))
                                .accessibilityAddTraits(.isButton)
                                .accessibilityAction {
                                    add(MarkPoint(x: self.size.width / 2, y: self.size.height / 2))
                                }
                                .accessibilityIdentifier("wall.diagram." + side.rawValue)
                            }
                        }
                    ForEach(pins) { item in
                        Button { self.open(item.pin) } label: {
                            Text(item.number.formatted()).font(.system(.caption, design: .rounded).bold())
                                .foregroundStyle(.white).frame(minWidth: 27, minHeight: 27)
                                .padding(.horizontal, 3).background(Theme.ink, in: Capsule())
                                .frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("#\(item.number) · " + item.pin.coordinates)
                        .accessibilityIdentifier("wall.pin.\(item.number)")
                        .position(x: 14 + (area.width - 28) * CGFloat(item.pin.point.x / size.width),
                                  y: 14 + (area.height - 28) * CGFloat(1 - item.pin.point.y / size.height))
                    }
                }
            }
            .frame(height: 92)
        }
        .padding(10).card()
    }

    private func coordinate(_ ratio: CGFloat, _ length: Double) -> Double {
        min(length, max(0, (Double(ratio) * length * 100).rounded() / 100))
    }
}
