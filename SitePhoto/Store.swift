import CoreLocation
import Foundation
import SwiftUI

@MainActor
final class Store: ObservableObject {
    @Published private(set) var library = Library()
    @Published private(set) var revision = 0
    @Published var message: String?
    @Published var milestones: [Milestone] = []
    let root: URL
    private let files = FileManager.default
    private var ready = false

    init(root: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        self.root = root ?? support.appendingPathComponent(Launch.testing ? "SitePhotoSeed" : "SitePhoto", isDirectory: true)
        do {
            if Launch.testing && root == nil && FileManager.default.fileExists(atPath: self.root.path) {
                try self.files.removeItem(at: self.root)
            }
            for url in [self.root, self.photoFolder, self.exports] {
                try self.files.createDirectory(at: url, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            }
            let manifest = self.root.appendingPathComponent("library.json")
            if self.files.fileExists(atPath: manifest.path) {
                self.library = try JSONDecoder().decode(Library.self, from: Data(contentsOf: manifest))
            }
            self.ready = true
            if Launch.testing && root == nil { try self.seed() }
        } catch {
            self.message = L.t("error.storage")
        }
    }

    func revisionForAssets() { revision += 1 }

    var photoFolder: URL { root.appendingPathComponent("Photos", isDirectory: true) }
    var exports: URL { root.appendingPathComponent("Exports", isDirectory: true) }
    var logoURL: URL { root.appendingPathComponent("logo.png") }
    var logo: UIImage? { UIImage(contentsOfFile: logoURL.path) }

    func photo(_ id: UUID, original: Bool = false) -> URL {
        photoFolder.appendingPathComponent(id.uuidString + (original ? "-original.jpg" : "-stamp.jpg"))
    }

    func thumbnail(_ shot: Shot, original: Bool = false, limit: Int = 720) -> UIImage? {
        Imaging.thumbnail(photo(shot.id, original: original), limit: limit)
    }

    func commit(_ next: Library) throws {
        guard ready else { throw SiteError.storage }
        try write(JSONEncoder().encode(next), to: root.appendingPathComponent("library.json"))
        library = next
        revision += 1
    }

    func edit(_ body: (inout Library) -> Void) {
        do {
            var next = library
            body(&next)
            try commit(next)
        } catch { message = error.localizedDescription }
    }

    func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func title(at address: String, gps: GPS?) -> String {
        if !address.isEmpty { return address }
        if let gps { return gps.text }
        return Date.now.formatted(date: .abbreviated, time: .omitted)
    }

    func save(original: Data, shot: Shot, newJob: Job?, pro: Bool) throws -> Shot {
        var next = library
        var shot = shot
        if let newJob {
            guard Access.allowsNewJob(count: next.ownedCount, pro: pro) else { throw SiteError.limit }
            next.jobs.append(newJob)
            shot.siteID = newJob.id
        }
        let job = next.jobs.first { $0.id == shot.siteID }
        let stamp = pro ? next.prefs.stamp : Stamp()
        shot.stamp = stamp
        let stamped = try Imaging.render(original, shot: shot, job: job, stamp: stamp, logo: pro ? logo : nil)
        let originalURL = photo(shot.id, original: true)
        let stampedURL = photo(shot.id)
        let logoURL = stampLogo(shot.id)
        do {
            try write(original, to: originalURL)
            try write(stamped, to: stampedURL)
            if pro, stamp.showLogo, let data = logo?.pngData() {
                try write(data, to: logoURL)
            }
            if let j = next.jobs.firstIndex(where: { $0.id == shot.siteID }),
               let c = next.jobs[j].checklist.firstIndex(where: { $0.id == shot.checkID }) {
                next.jobs[j].checklist[c].completed = shot.date
            }
            next.shots.append(shot)
            next.captured += 1
            let earned = next.earn()
            try commit(next)
            milestones += earned
            return shot
        } catch {
            for url in [originalURL, stampedURL, logoURL] { try? files.removeItem(at: url) }
            throw error
        }
    }

    func stampLogo(_ id: UUID) -> URL { photoFolder.appendingPathComponent(id.uuidString + "-logo.png") }

    func reburn(_ shot: Shot) throws {
        guard let index = library.shots.firstIndex(where: { $0.id == shot.id }) else { return }
        let job = library.jobs.first { $0.id == shot.siteID }
        let stampedURL = photo(shot.id)
        let old = try Data(contentsOf: stampedURL)
        let original = try Data(contentsOf: photo(shot.id, original: true))
        let rendered = try Imaging.render(original, shot: shot, job: job, stamp: shot.stamp ?? Stamp(),
                                          logo: UIImage(contentsOfFile: stampLogo(shot.id).path))
        var next = library
        next.shots[index] = shot
        try write(rendered, to: stampedURL)
        do { try commit(next) }
        catch {
            try? write(old, to: stampedURL)
            throw error
        }
    }

    func locate(_ point: GPS, address: String) throws {
        var next = library
        for index in next.jobs.indices where next.jobs[index].gps == point && next.jobs[index].address.isEmpty {
            if next.jobs[index].title == point.text { next.jobs[index].title = address }
            next.jobs[index].address = address
        }
        if next.jobs != library.jobs { try commit(next) }
        for var shot in library.shots where shot.gps == point && shot.address.isEmpty {
            shot.address = address
            try reburn(shot)
        }
    }

    func archive(_ id: UUID) {
        var next = library
        guard let index = next.jobs.firstIndex(where: { $0.id == id }) else { return }
        next.jobs[index].archived = Date()
        next.completed.insert(id)
        let earned = next.earn()
        do {
            try commit(next)
            milestones += earned
        } catch { message = error.localizedDescription }
    }

    func countReportExport() -> Bool {
        var next = library
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let ask = next.access.exportedReport(version: version)
        do { try commit(next); return ask }
        catch { message = error.localizedDescription; return false }
    }

    func use(_ credit: PreviewCredit, pro: Bool) throws {
        guard library.access.allows(credit, pro: pro) else { throw SiteError.limit }
        var next = library
        next.access.delivered(credit, pro: pro)
        try commit(next)
    }
}
