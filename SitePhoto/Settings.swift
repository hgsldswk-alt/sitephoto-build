import ImageIO
import PhotosUI
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var purchases: Purchases
    @State private var prefs = Preferences()
    @State private var logoItem: PhotosPickerItem?
    @State private var code = ""
    @State private var preview: TemplateCode?
    @State private var sharing: ShareFile?
    let gate: () -> Void
    let importFile: () -> Void

    var body: some View {
        Form {
            Section(L.t("purchase.title")) {
                Button(L.t(purchases.pro ? "purchase.manage" : "purchase.unlock"), systemImage: "star.circle.fill",
                       action: gate).accessibilityIdentifier("settings.pro")
            }
            Section(L.t("settings.watermark")) {
                Picker(L.t("settings.watermark"), selection: $prefs.stamp.style) {
                    ForEach(StampStyle.allCases) { Text($0.label).tag($0) }
                }.accessibilityIdentifier("settings.template").disabled(!purchases.pro)
                if prefs.stamp.style == .kokuban {
                    Picker(L.t("board.size"), selection: Binding(get: { prefs.stamp.board ?? .standard },
                                                                 set: { prefs.stamp.board = $0 })) {
                        ForEach(BoardPosition.allCases) { Text($0.label).tag($0) }
                    }.accessibilityIdentifier("settings.boardSize").disabled(!purchases.pro)
                    Text(L.t("board.note")).font(.caption).foregroundStyle(Theme.muted)
                }
                TextField(L.t("settings.company"), text: $prefs.stamp.company).accessibilityIdentifier("settings.company")
                    .disabled(!purchases.pro)
                if purchases.pro {
                    PhotosPicker(selection: $logoItem, matching: .images) {
                        Label(L.t("settings.logo"), systemImage: "photo.badge.plus")
                    }.accessibilityIdentifier("settings.logo")
                    if let logo = store.logo {
                        Image(uiImage: logo).resizable().scaledToFit().frame(height: 48)
                        Button(L.t("settings.removeLogo"), systemImage: "trash") { self.removeLogo() }
                            .accessibilityIdentifier("settings.removeLogo")
                    }
                    Toggle(L.t("settings.showLogo"), isOn: $prefs.stamp.showLogo).accessibilityIdentifier("settings.showLogo")
                    Toggle(L.t("settings.hideBrand"), isOn: $prefs.hideBrand).accessibilityIdentifier("settings.hideBrand")
                }
            }
            Section(L.t("settings.distance")) {
                Picker(L.t("settings.distance"), selection: $prefs.feet) {
                    Text(L.t("settings.meters")).tag(false)
                    Text(L.t("settings.feet")).tag(true)
                }.pickerStyle(.segmented).accessibilityIdentifier("settings.units")
            }
            templates
            Section(L.t("package.title")) {
                Button(L.t("package.backup"), systemImage: "externaldrive") { self.backup() }
                    .accessibilityIdentifier("settings.backup")
                Button(L.t("package.import"), systemImage: "square.and.arrow.down", action: importFile)
                    .accessibilityIdentifier("settings.import")
            }
            Section(L.t("settings.about")) {
                if let url = feedbackURL {
                    Link(destination: url) {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(L.t("settings.feedback"))
                                Text("2522855586@qq.com").font(.caption).foregroundStyle(Theme.muted)
                            }
                        } icon: { Image(systemName: "envelope").foregroundStyle(Theme.gold) }
                    }.accessibilityIdentifier("settings.feedback")
                }
            }
        }
        .scrollContentBackground(.hidden).background(Theme.paper)
        .navigationTitle(L.t("settings.title")).navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear { self.prefs = self.store.library.prefs }
        .onChange(of: prefs) { _, value in
            if value != self.store.library.prefs { self.store.edit { $0.prefs = value } }
        }
        .task(id: logoItem) {
            if let logoItem { await self.loadLogo(logoItem) }
        }
        .sheet(item: $sharing) { file in ShareItems(items: [file.url]) }
    }

    private var feedbackURL: URL? {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = "2522855586@qq.com"
        components.queryItems = [URLQueryItem(name: "subject", value: "Job Site Photo \(version) Feedback")]
        return components.url
    }

    private var templates: some View {
        Section(L.t("template.title")) {
            ForEach(TemplateCode.tasks, id: \.self) { item in
                Toggle(L.t("task." + item), isOn: Binding(get: { self.prefs.checklist.contains(item) }, set: { on in
                    if on { self.prefs.checklist.append(item) }
                    else { self.prefs.checklist.removeAll { $0 == item } }
                })).accessibilityIdentifier("template.task." + item)
            }
            Button(L.t("template.copy"), systemImage: "document.on.document") {
                do {
                    UIPasteboard.general.string = try TemplateCode(style: self.prefs.stamp.style,
                        showLogo: self.prefs.stamp.showLogo, checklist: self.prefs.checklist).encode()
                    self.store.message = L.t("template.copied")
                } catch { self.store.message = error.localizedDescription }
            }.accessibilityIdentifier("template.copy")
            TextField(L.t("template.field"), text: $code).textInputAutocapitalization(.never)
                .autocorrectionDisabled().accessibilityIdentifier("template.code")
                .onChange(of: code) { _, _ in self.preview = nil }
            Button(L.t("template.preview"), systemImage: "eye") {
                do { self.preview = try TemplateCode.decode(self.code.trimmingCharacters(in: .whitespacesAndNewlines)) }
                catch { self.store.message = error.localizedDescription }
            }.accessibilityIdentifier("template.preview")
            if let preview {
                Text(preview.style.label).font(.headline)
                Text(L.t(preview.showLogo ? "template.logoOn" : "template.logoOff")).font(.caption)
                ForEach(preview.checklist, id: \.self) { Text(L.t("task." + $0)) }
                Button(L.t("template.apply"), systemImage: "checkmark") {
                    if !self.purchases.pro && (preview.style != .classic || !preview.showLogo) {
                        self.gate()
                        return
                    }
                    self.prefs.stamp.style = preview.style
                    self.prefs.stamp.showLogo = preview.showLogo
                    self.prefs.checklist = preview.checklist
                    self.code = ""
                    self.preview = nil
                }.accessibilityIdentifier("template.apply")
            }
        }
    }

    private func removeLogo() {
        do {
            try FileManager.default.removeItem(at: store.logoURL)
            store.revisionForAssets()
        } catch { store.message = error.localizedDescription }
    }

    private func loadLogo(_ item: PhotosPickerItem) async {
        do {
            guard purchases.pro, let data = try await item.loadTransferable(type: Data.self),
                  let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: 480
                  ] as CFDictionary), let png = UIImage(cgImage: cg).pngData() else { throw SiteError.photo }
            guard !Task.isCancelled else { return }
            try store.write(png, to: store.logoURL)
            store.revisionForAssets()
        } catch { store.message = error.localizedDescription }
    }

    private func backup() {
        guard purchases.pro else { gate(); return }
        do { sharing = ShareFile(url: try store.package()) }
        catch { store.message = error.localizedDescription }
    }
}

struct Paywall: View {
    @EnvironmentObject private var purchases: Purchases
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Image(systemName: "camera.aperture").font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(Theme.gold)
                    Spacer()
                    IconButton(icon: "xmark", label: L.t("action.close"), id: "paywall.close") { self.dismiss() }
                }
                Text(L.t("purchase.title")).font(.largeTitle.bold())
                Text(L.t("purchase.free")).font(.subheadline)
                Text(L.t("purchase.samples")).font(.footnote).foregroundStyle(Theme.muted)
                VStack(alignment: .leading, spacing: 12) {
                    row("building.2", L.t("purchase.jobs"))
                    row("doc.richtext", L.t("purchase.reports"))
                    row("shippingbox", L.t("purchase.team"))
                    row("mappin.and.ellipse", L.t("purchase.maps"))
                }.padding(16).frame(maxWidth: .infinity, alignment: .leading).card()
                Text(L.t("purchase.once")).font(.footnote).foregroundStyle(Theme.muted)
                if purchases.pro {
                    Label(L.t("purchase.restored"), systemImage: "checkmark.seal.fill")
                        .foregroundStyle(Theme.orange)
                } else {
                    ActionButton(title: L.f("purchase.price", purchases.product?.displayPrice ?? "US$6.99"),
                                 icon: "lock.open", id: "paywall.buy") {
                        Task { await self.purchases.buy() }
                    }.disabled(purchases.busy)
                }
                ActionButton(title: L.t("purchase.restore"), icon: "arrow.clockwise", id: "paywall.restore",
                             background: .white, foreground: Theme.ink) {
                    Task { await self.purchases.restore() }
                }.disabled(purchases.busy)
                if let message = purchases.message { Text(message).font(.footnote) }
            }.padding(23)
        }
        .background(Theme.paper.ignoresSafeArea()).foregroundStyle(Theme.ink)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("paywall.screen")
        .task { await self.purchases.loadProduct() }
    }

    private func row(_ icon: String, _ detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 36, height: 36)
                .foregroundStyle(Theme.ink).background(Theme.warning, in: RoundedRectangle(cornerRadius: 9))
            Text(detail).font(.subheadline.weight(.medium))
        }
    }
}

struct MilestoneLink: View {
    @Environment(\.displayScale) private var scale
    @State private var showing = false
    let milestone: Milestone

    var body: some View {
        ActionButton(title: milestone.headline, icon: "trophy.fill", id: "milestone.open." + milestone.rawValue,
                     background: .white, foreground: Theme.ink) { self.showing = true }
            .sheet(isPresented: $showing) {
                VStack(spacing: 13) {
                    self.card.frame(maxWidth: 340)
                    Button(L.t("action.share"), systemImage: "square.and.arrow.up") { self.share() }
                        .buttonStyle(.borderedProminent).accessibilityIdentifier("milestone.share")
                    Button(L.t("action.close")) { self.showing = false }.accessibilityIdentifier("milestone.close")
                }.padding()
            }
    }

    private var card: some View {
        VStack(spacing: 10) {
            Image("archived").resizable().scaledToFit().frame(height: 145)
            Text(milestone.headline).font(.title.bold()).multilineTextAlignment(.center)
            Text(L.t("home.title")).font(.caption.weight(.semibold))
            if let qr = Reports.qr(for: Bundle.main.object(forInfoDictionaryKey: "APP_STORE_ID") as? String) {
                Image(uiImage: qr).interpolation(.none).resizable().frame(width: 48, height: 48)
                    .padding(5).background(.white, in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .padding(24).frame(maxWidth: .infinity)
        .background(Theme.paper, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18).strokeBorder(
                LinearGradient(colors: [Theme.gold, Theme.orange], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 3
            )
        }
    }

    @MainActor private func share() {
        let renderer = ImageRenderer(content: card.frame(width: 340).environment(\.colorScheme, .light))
        renderer.scale = scale
        guard let value = renderer.uiImage else { return }
        let caption = milestone.headline + "\n" + L.t("milestone.tag")
        let activity = UIActivityViewController(activityItems: [value, caption], applicationActivities: nil)
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { $0.isKeyWindow }
        if let root = window?.rootViewController {
            var host = root
            while let next = host.presentedViewController { host = next }
            host.present(activity, animated: true)
        }
    }
}
