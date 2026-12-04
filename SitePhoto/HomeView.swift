import SwiftUI

struct HomeView: View {
    @EnvironmentObject private var store: Store
    @EnvironmentObject private var location: SiteLocation
    @EnvironmentObject private var purchases: Purchases
    @Environment(\.openURL) private var openURL
    let open: (Route) -> Void
    let capture: (CaptureRoute) -> Void
    let gate: () -> Void
    @State private var creating = false

    private var active: [Job] { store.library.nearby(location.capturePoint) }
    private var archived: [Job] {
        store.library.jobs.filter { $0.archived != nil }.sorted { ($0.archived ?? .distantPast) > ($1.archived ?? .distantPast) }
    }
    private var hero: Job? {
        active.first { $0.wallRooms?.isEmpty == false } ?? active.first
    }
    private var unassigned: [Shot] { store.library.photos(nil) }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                header
                wallHero
                tools
                VStack(alignment: .leading, spacing: 10) {
                    if !active.isEmpty {
                        section(L.t("home.nearby"), location.capturePoint == nil ? "" : L.t("home.distance"))
                        ForEach(active) { job in self.jobCard(job) }
                    }
                    if !unassigned.isEmpty {
                        ActionButton(title: L.t("site.unassigned"), icon: "tray", id: "home.unassigned",
                                     background: .white, foreground: Theme.ink) { self.open(.site(nil)) }
                    }
                    let shared = store.library.jobs.filter { $0.shared && $0.archived == nil }
                    if !shared.isEmpty {
                        section(L.t("home.shared"))
                        ForEach(shared) { job in self.jobCard(job) }
                    }
                    if !archived.isEmpty {
                        section(L.t("home.archive"))
                        ForEach(archived) { job in self.jobCard(job) }
                    }
                    ForEach(Milestone.allCases.filter { self.store.library.awarded.contains($0) }) { milestone in
                        MilestoneLink(milestone: milestone)
                    }
                }
                .padding(.horizontal, 18)
            }
            .padding(.bottom, 24)
        }
        .background(Theme.paper.ignoresSafeArea())
        .sheet(isPresented: $creating) {
            JobEditor(job: Job(title: "", checklist: self.store.library.prefs.checklist.map {
                Check(title: L.t("task." + $0))
            }), creating: true, pro: self.purchases.pro, created: { self.open(.walls($0)) })
        }
        .foregroundStyle(Theme.text)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.screen")
    }

    private var header: some View {
        HStack {
            Text(L.t("home.title")).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Spacer()
            IconButton(icon: "gearshape.fill", label: L.t("settings.title"), id: "home.settings") {
                self.open(.settings)
            }
            .foregroundStyle(Theme.ink)
        }
        .padding(.horizontal, 18)
    }

    private var wallHero: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L.t("wall.title")).font(.title2.bold())
                    Text(L.t("wall.heroDetail")).font(.subheadline).foregroundStyle(Theme.muted)
                    if let hero {
                        Text(hero.title).font(.caption.weight(.semibold))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 42, weight: .light)).foregroundStyle(Theme.ink)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "mappin.circle.fill").font(.title2)
                            .padding(2).background(Theme.warning, in: Circle()).offset(x: 5, y: 4)
                    }
                    .padding(10)
                    .accessibilityHidden(true)
            }
            ActionButton(title: L.t(hero == nil ? "wall.newJob" : "wall.open"),
                         icon: hero == nil ? "plus" : "square.grid.2x2",
                         id: hero == nil ? (archived.isEmpty ? "home.first" : "home.new") : "home.walls") {
                if let hero { self.open(.walls(hero.id)) } else { self.newJob() }
            }
        }
        .padding(16)
        .background {
            RoundedRectangle(cornerRadius: 20)
                .fill(LinearGradient(colors: [Theme.warning, .white], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: Theme.ink.opacity(0.08), radius: 12, x: 0, y: 4)
        }
        .padding(.horizontal, 18)
    }

    private var tools: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                IconTile(title: L.t("capture.open"), icon: "camera", id: "home.camera", color: Theme.mist) {
                    self.capture(CaptureRoute())
                }
                if hero != nil {
                    IconTile(title: L.t("wall.newJob"), icon: "plus", id: "home.new", color: Theme.sage, action: self.newJob)
                } else {
                    IconTile(title: L.t("settings.title"), icon: "slider.horizontal.3", id: "home.tools", color: Theme.sage) {
                        self.open(.settings)
                    }
                }
            }
            if let hero, !store.library.photos(hero.id).isEmpty {
                IconTile(title: L.t("home.export"), icon: "doc.richtext", id: "home.report", color: Theme.warning) {
                    if self.store.library.access.allows(.report, pro: self.purchases.pro) { self.open(.report(hero.id, false)) }
                    else { self.gate() }
                }
            }
            if location.denied {
                IconTile(title: L.t("home.noGPS"), icon: "location.slash", id: "home.locationSettings", color: Theme.warning) {
                    if let url = URL(string: UIApplication.openSettingsURLString) { self.openURL(url) }
                }
            }
        }.padding(.horizontal, 18)
    }

    private func newJob() {
        if Access.allowsNewJob(count: store.library.ownedCount, pro: purchases.pro) { creating = true }
        else { gate() }
    }

    private func section(_ title: String, _ caption: String = "") -> some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Text(caption).font(.caption).foregroundStyle(Theme.muted)
        }
    }

    private func jobCard(_ job: Job) -> some View {
        let photos = store.library.photos(job.id)
        let done = job.checklist.filter { $0.completed != nil }.count
        let today = photos.filter { Calendar.current.isDateInToday($0.date) }.count
        let range = job.gps.flatMap { gps in self.location.capturePoint.map { $0.location.distance(from: gps.location) } }
        let info = [range.map(self.distance), L.f("count.today", today),
                    job.checklist.isEmpty ? nil : L.f("count.check", done, job.checklist.count)]
            .compactMap { $0 }.joined(separator: " · ")
        return Button { self.open(.site(job.id)) } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 9) {
                    Image(systemName: job.archived == nil ? "building.2" : "checkmark.seal.fill")
                        .frame(width: 38, height: 38)
                        .background(job.shared ? Theme.mist : Theme.sage, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(job.title).font(.subheadline.bold()).foregroundStyle(Theme.text)
                        Text(info).font(.caption).foregroundStyle(Theme.muted)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
                }
                HStack(spacing: 6) {
                    ForEach(photos.prefix(4)) { photo in
                        TileImage(image: self.store.thumbnail(photo, limit: 230), width: 64, height: 54)
                    }
                }
                if !job.checklist.isEmpty {
                    Tape(progress: Double(done) / Double(job.checklist.count), title: L.f("count.check", done, job.checklist.count))
                }
            }
            .padding(10).frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle()).card()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("home.job")
    }

    private func distance(_ meters: Double) -> String {
        store.library.prefs.feet ? L.f("distance.ft", Int(meters * 3.28084)) : L.f("distance.m", Int(meters))
    }
}
