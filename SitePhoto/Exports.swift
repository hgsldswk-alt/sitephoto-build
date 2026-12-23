import Foundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

extension UTType {
    static let jobsite = UTType(exportedAs: "com.hgsldswk.sitephoto.jobsite", conformingTo: .zip)
}

struct PackageManifest: Codable {
    var schema = 1
    var jobs: [Job]
    var shots: [Shot]
    var preferences: Preferences?
}

struct PackageMergeSummary: Identifiable {
    struct Site: Identifiable {
        let job: Job
        let photos: [Shot]
        let completed: [Check]
        var id: UUID { job.id }
    }

    let id = UUID()
    let added: Int
    let duplicates: Int
    let completed: Int
    let sites: [Site]

    init(previous: Library, merged: Library, incoming: PackageManifest, known: Set<UUID>) {
        let addedPhotos = incoming.shots.filter { !known.contains($0.id) }
        added = addedPhotos.count
        duplicates = incoming.shots.count - added
        let previousJobs = Dictionary(previous.jobs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let previousChecks = previousJobs.mapValues { job in
            Dictionary(job.checklist.compactMap { check in check.completed.map { (check.id, $0) } },
                       uniquingKeysWith: max)
        }
        let mergedJobs = Dictionary(merged.jobs.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        sites = incoming.jobs.compactMap { entry in
            guard let job = mergedJobs[entry.id] else { return nil }
            let updated = job.checklist.filter { check in
                guard let date = check.completed else { return false }
                guard let old = previousChecks[job.id]?[check.id] else { return true }
                return old < date
            }
            return Site(job: job, photos: merged.photos(job.id), completed: updated)
        }
        completed = sites.reduce(0) { $0 + $1.completed.count }
    }
}

@MainActor
extension Store {
    private func outputURL(_ name: String) throws -> URL {
        var folder = exports.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try folder.setResourceValues(options)
        return folder.appendingPathComponent(name)
    }

    func file(_ name: String, bytes: Data) throws -> URL {
        let url = try outputURL(name)
        try write(bytes, to: url)
        return url
    }

    func archiveFile(_ name: String, entries: [Zip.FileEntry]) throws -> URL {
        let url = try outputURL(name)
        try Zip.writeFile(entries, to: url)
        return url
    }

    private func originals(_ shots: [Shot]) -> [Zip.FileEntry] {
        shots.map { ($0.id.uuidString + ".jpg", .file(self.photo($0.id, original: true))) }
    }

    func originalZip(_ shots: [Shot]) throws -> URL {
        try archiveFile("OriginalPhotos.zip", entries: originals(shots))
    }

    func package(job: Job? = nil) throws -> URL {
        let jobs = job.map { [$0] } ?? library.jobs
        let shots = job.map { library.photos($0.id) } ?? library.shots
        let manifest = PackageManifest(jobs: jobs, shots: shots, preferences: job == nil ? library.prefs : nil)
        var entries = originals(shots)
        entries.append(("jobsite.json", .bytes(try JSONEncoder().encode(manifest))))
        for name in wallFilenames(jobs).sorted() {
            entries.append((name, .file(photoFolder.appendingPathComponent(name))))
        }
        if job == nil && FileManager.default.fileExists(atPath: logoURL.path) {
            entries.append(("company-logo.png", .file(logoURL)))
        }
        for shot in shots {
            let logo = stampLogo(shot.id)
            if FileManager.default.fileExists(atPath: logo.path) {
                entries.append((shot.id.uuidString + "-logo.png", .file(logo)))
            }
        }
        return try archiveFile("SitePhoto.jobsite", entries: entries)
    }

    @discardableResult
    func importPackage(_ url: URL, restoreBackup: Bool = false) throws -> PackageMergeSummary {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var importError: Error?
        var summary: PackageMergeSummary?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { local in
            do { summary = try self.mergePackage(local, restoreBackup: restoreBackup) }
            catch { importError = error }
        }
        if let coordinationError { throw coordinationError }
        if let importError { throw importError }
        guard let summary else { throw SiteError.archive }
        return summary
    }

    private func mergePackage(_ url: URL, restoreBackup: Bool) throws -> PackageMergeSummary {
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size > 22, size < Int(UInt32.max) else { throw SiteError.archive }
        let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
        let entries = try Zip.index(bytes)
        guard let metadata = entries["jobsite.json"] else { throw SiteError.archive }
        let incoming = try JSONDecoder().decode(PackageManifest.self, from: bytes.subdata(in: metadata))
        let jobs = Set(incoming.jobs.map(\.id))
        let incomingRooms = incoming.jobs.flatMap { $0.wallRooms ?? [] }
        let incomingPins = incomingRooms.flatMap(\.pins)
        let previous = library
        let knownRooms = Dictionary(previous.jobs.flatMap { job in
            (job.wallRooms ?? []).map { ($0.id, (jobID: job.id, room: $0)) }
        }, uniquingKeysWith: { first, _ in first })
        let knownPins = Dictionary(previous.jobs.flatMap { job in
            (job.wallRooms ?? []).flatMap { room in room.pins.map { ($0.id, room.id) } }
        }, uniquingKeysWith: { first, _ in first })
        guard incoming.schema == 1, jobs.count == incoming.jobs.count,
              Set(incoming.shots.map(\.id)).count == incoming.shots.count,
              Set(incomingRooms.map(\.id)).count == incomingRooms.count,
              Set(incomingPins.map(\.id)).count == incomingPins.count,
              incoming.jobs.allSatisfy({ job in
                  (job.wallRooms ?? []).allSatisfy { (knownRooms[$0.id]?.jobID ?? job.id) == job.id }
              }),
              incomingRooms.allSatisfy({ room in
                  room.valid && room.pins.allSatisfy { knownPins[$0.id].map { $0 == room.id } ?? true }
              }),
              incoming.jobs.allSatisfy({ $0.gps?.valid ?? true }),
              incoming.shots.allSatisfy({ shot in
                  (shot.gps?.valid ?? true) && (shot.siteID.map(jobs.contains) ?? true)
                  && shot.marks.allSatisfy { mark in
                      mark.points.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) }
                  }
              }) else { throw SiteError.archive }
        for room in incomingRooms {
            guard let local = knownRooms[room.id]?.room else { continue }
            let existing = Set(local.pins.map(\.id))
            guard room.pins.allSatisfy({ existing.contains($0.id) || local.walls[$0.side]?.contains($0.point) == true })
            else { throw SiteError.wall }
        }
        var next = previous
        let known = Set(next.shots.map(\.id))
        let restoring = restoreBackup && incoming.preferences != nil
        next.merge(jobs: incoming.jobs, shots: incoming.shots, imported: !restoring)
        if restoring, var prefs = incoming.preferences {
            let allowed = Set(TemplateCode.tasks)
            var seen = Set<String>()
            prefs.checklist = prefs.checklist.filter { allowed.contains($0) && seen.insert($0).inserted }
            next.prefs = prefs
        }
        func validLogo(_ name: String) -> Data? {
            guard let range = entries[name], range.count <= 1_048_576 else { return nil }
            let data = bytes.subdata(in: range)
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = props[kCGImagePropertyPixelWidth] as? Int,
                  let height = props[kCGImagePropertyPixelHeight] as? Int,
                  (1...480).contains(width), (1...480).contains(height) else { return nil }
            return data
        }

        var added: [URL] = []
        let wallFilesToAdd = wallFilenames(next.jobs).subtracting(wallFilenames(previous.jobs))
        let restoredLogo = restoring ? validLogo("company-logo.png") : nil
        let previousLogo = restoredLogo == nil ? nil : try? Data(contentsOf: logoURL)
        var changedLogo = false
        do {
            for shot in incoming.shots where !known.contains(shot.id) {
                let name = shot.id.uuidString
                guard let range = entries[name + ".jpg"] else { throw SiteError.archive }
                let original = bytes.subdata(in: range)
                guard Imaging.validOriginal(original) else { throw SiteError.archive }
                let logo = validLogo(name + "-logo.png")
                let job = next.jobs.first { $0.id == shot.siteID }
                let rendered = try Imaging.render(original, shot: shot, job: job, stamp: shot.stamp ?? Stamp(),
                                                  logo: logo.flatMap { UIImage(data: $0) })
                let files = [(photo(shot.id, original: true), original), (photo(shot.id), rendered)]
                    + (logo.map { [(stampLogo(shot.id), $0)] } ?? [])
                for (url, data) in files {
                    try write(data, to: url)
                    added.append(url)
                }
            }
            for name in wallFilesToAdd {
                guard let range = entries[name] else { throw SiteError.archive }
                let data = bytes.subdata(in: range)
                guard Imaging.validOriginal(data) else { throw SiteError.archive }
                let target = photoFolder.appendingPathComponent(name)
                try write(data, to: target)
                added.append(target)
            }
            if let restoredLogo {
                try write(restoredLogo, to: logoURL)
                changedLogo = true
            }
            try commit(next)
        } catch {
            if changedLogo {
                if let previousLogo { try? write(previousLogo, to: logoURL) }
                else { try? FileManager.default.removeItem(at: logoURL) }
            }
            for url in added { try? FileManager.default.removeItem(at: url) }
            throw error
        }
        return PackageMergeSummary(previous: previous, merged: next, incoming: incoming, known: known)
    }

    private func wallFilenames(_ jobs: [Job]) -> Set<String> {
        Set(jobs.flatMap { ($0.wallRooms ?? []).flatMap { $0.pins.flatMap(\.filenames) } })
    }

    func combinedReport(_ pdf: Data, shots: [Shot]) throws -> [URL] {
        [try file("SiteReport.pdf", bytes: pdf),
         try originalZip(shots),
         try file("PhotoList.csv", bytes: csv(shots))]
    }

    func csv(_ shots: [Shot]) -> Data {
        func cell(_ raw: String) -> String {
            let prefix = raw.trimmingCharacters(in: .whitespacesAndNewlines).first
            let safe = prefix.map { "=+-@".contains($0) } == true ? "'" + raw : raw
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        let header = ["id", "report.date", "site.address", "report.latitude", "report.longitude",
                      "site.title", "report.stage", "site.note"].map { $0 == "id" ? $0 : L.t($0) }
        let rows = shots.map { shot in
            [shot.id.uuidString, Imaging.timestamp(shot), shot.address,
             shot.gps.map { String($0.latitude) } ?? "", shot.gps.map { String($0.longitude) } ?? "",
             self.library.jobs.first { $0.id == shot.siteID }?.title ?? "", shot.stage.label, shot.note]
        }
        return Data(("\u{FEFF}" + ([header] + rows).map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n")).utf8)
    }

    func kmz(_ shots: [Shot]) throws -> URL {
        func xml(_ text: String) -> String {
            text.replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .unicodeScalars.filter { $0.value >= 32 || [9, 10, 13].contains($0.value) }.reduce(into: "") { $0.unicodeScalars.append($1) }
        }
        var items: [Zip.FileEntry] = []
        var places = ""
        for shot in shots {
            guard let gps = shot.gps, gps.valid else { continue }
            let name = "photos/" + shot.id.uuidString + ".jpg"
            items.append((name, .file(photo(shot.id))))
            let text = xml(shot.note + " <br/><img src='\(name)' width='320'/>")
            places += "<Placemark><name>\(xml(Imaging.timestamp(shot)))</name><description>\(text)</description><Point><coordinates>\(gps.longitude),\(gps.latitude)</coordinates></Point></Placemark>"
        }
        guard !items.isEmpty else { throw SiteError.empty }
        let kml = "<kml xmlns='http://www.opengis.net/kml/2.2'><Document>\(places)</Document></kml>"
        return try archiveFile("PhotoMap.kmz", entries: [("doc.kml", .bytes(Data(kml.utf8)))] + items)
    }
}
