import StoreKit
import SwiftUI
import UniformTypeIdentifiers

struct CaptureRoute: Identifiable {
    var id = UUID()
    var job: UUID?
    var check: UUID?
    var stage = Stage.before
    var fresh = false
}
enum Route: Hashable {
    case site(UUID?)
    case walls(UUID)
    case report(UUID?, Bool)
    case photo(UUID, original: Bool = false)
    case map(UUID?)
    case settings
}

@main
@MainActor
struct SitePhotoApp: App {
    var body: some Scene {
        WindowGroup { RootView().preferredColorScheme(.light) }
    }
}

@MainActor
struct RootView: View {
    @StateObject private var store = Store()
    @StateObject private var location = SiteLocation()
    @StateObject private var purchases = Purchases()
    @State private var path: [Route] = []
    @State private var camera: CaptureRoute?
    @State private var paywall = false
    @State private var importing = false
    @State private var merge: PackageMergeSummary?
    @Environment(\.scenePhase) private var phase
    @AppStorage("welcome.1") private var welcomed = false

    var body: some View {
        NavigationStack(path: $path) {
            HomeView(open: self.open, capture: self.capture, gate: self.showPaywall)
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(for: Route.self) { route in
                    switch route {
                    case .site(let id): JobView(id: id, open: self.open, capture: self.capture, gate: self.showPaywall)
                    case .walls(let id): WallView(jobID: id, gate: self.showPaywall)
                    case .report(let id, let daily): ReportView(id: id, daily: daily, gate: self.showPaywall)
                    case .photo(let id, let original): ShotView(id: id, original: original)
                    case .map(let id): PhotoMap(id: id, open: self.open)
                    case .settings: SettingsView(gate: self.showPaywall, importFile: self.choosePackage)
                    }
                }
        }
        .environmentObject(store)
        .environmentObject(location)
        .environmentObject(purchases)
        .tint(Theme.ink)
        .fullScreenCover(item: $camera, onDismiss: {
            if self.deferPaywall {
                self.deferPaywall = false
                self.paywall = true
            }
        }) { route in
            CameraView(route: route, gate: {
                self.deferPaywall = true
                self.camera = nil
            }, done: { _ in self.camera = nil })
            .environmentObject(store).environmentObject(location).environmentObject(purchases)
        }
        .sheet(isPresented: $paywall) {
            Paywall().environmentObject(purchases)
        }
        .sheet(item: $merge) { summary in
            PackageMergeView(summary: summary) { self.open(.site($0)) }
                .environmentObject(store)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.jobsite]) { result in
            do { self.receive(try result.get()) }
            catch { self.store.message = error.localizedDescription }
        }
        .onOpenURL { url in
            guard url.isFileURL, url.pathExtension.lowercased() == "jobsite" else { return }
            self.receive(url)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if let message = store.message {
                HStack {
                    Text(message).font(.footnote.weight(.medium)).frame(maxWidth: .infinity, alignment: .leading)
                    IconButton(icon: "xmark", label: L.t("action.close"), id: "message.close") { self.store.message = nil }
                }
                .padding(.leading, 14).background(Theme.warning)
            } else if let milestone = store.milestones.first {
                HStack {
                    MilestoneLink(milestone: milestone)
                    IconButton(icon: "xmark", label: L.t("action.close"), id: "milestone.dismiss") {
                        self.store.milestones.removeFirst()
                    }
                }.padding(.horizontal, 14).background(Theme.warning)
            }
        }
        .task {
            if !Launch.testing && !welcomed {
                welcomed = true
                paywall = true
            }
            await purchases.start()
        }
        .task(id: phase) {
            guard phase == .active, !Launch.testing else { return }
            while !Task.isCancelled {
                await self.location.fillAddresses(in: self.store)
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .onChange(of: location.connected) { _, connected in
            if connected { Task { await self.location.fillAddresses(in: self.store) } }
        }
        .onChange(of: paywall) { _, showing in
            if !showing && self.location.status != .notDetermined { self.location.request() }
        }
        .onAppear {
            if location.status != .notDetermined { location.request() }
        }
        .task {
            if Launch.testing && Launch.state == "new-site" { self.camera = CaptureRoute(stage: .after) }
        }
    }

    @State private var deferPaywall = false

    private func showPaywall() { paywall = true }
    private func open(_ route: Route) { path.append(route) }
    private func capture(_ route: CaptureRoute) { camera = route }

    private func choosePackage() {
        if Launch.testing && Launch.state == "store" {
            do { self.receive(try self.store.seedHandoff()) }
            catch { self.store.message = error.localizedDescription }
        } else {
            importing = true
        }
    }

    private func receive(_ url: URL) {
        do { merge = try store.importPackage(url, restoreBackup: purchases.pro) }
        catch { store.message = error.localizedDescription }
    }
}
