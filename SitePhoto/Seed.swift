import Foundation
import UIKit

enum Seed {
    static var point: GPS {
        switch Bundle.main.preferredLocalizations.first {
        case "ja": return GPS(latitude: 35.6466, longitude: 139.6413)
        case "en": return GPS(latitude: 30.2672, longitude: -97.7431)
        case "de": return GPS(latitude: 52.4897, longitude: 13.3979)
        case "zh-Hant": return GPS(latitude: 25.0330, longitude: 121.5654)
        default: return GPS(latitude: 31.19, longitude: 121.44)
        }
    }
    static var zone: String {
        switch Bundle.main.preferredLocalizations.first {
        case "ja": return "Asia/Tokyo"
        case "en": return "America/Chicago"
        case "de": return "Europe/Berlin"
        case "zh-Hant": return "Asia/Taipei"
        default: return "Asia/Shanghai"
        }
    }
    static func image(_ name: String) -> UIImage? {
        guard Launch.testing else { return nil }
        return UIImage(named: "seed-" + name)
    }
}

@MainActor
extension Store {
    func seed() throws {
        guard !["first", "no-gps", "review"].contains(Launch.state) else { return }
        let first = Job(title: L.t("seed.first"), address: L.t("seed.address"), gps: Seed.point,
                        checklist: TemplateCode.tasks.map { Check(title: L.t("task." + $0)) })
        let second = Job(title: L.t("seed.second"), address: L.t("seed.secondAddress"),
                         gps: GPS(latitude: Seed.point.latitude + 0.004, longitude: Seed.point.longitude))
        var next = Library()
        next.jobs = [first, second]
        if Launch.arguments.contains("-kokuban") {
            next.prefs.stamp.style = .kokuban
            next.prefs.stamp.company = "山田工務店"
        }
        if Launch.state == "limit" {
            next.jobs.append(Job(title: L.t("seed.second"),
                                 gps: GPS(latitude: Seed.point.latitude + 0.06, longitude: Seed.point.longitude)))
        }
        if Launch.state == "archived" {
            for index in next.jobs.indices { next.jobs[index].archived = Date() }
        }
        let now = Date()
        let samples: [(Job, Stage, String, TimeInterval)] = [
            (first, .before, "before", -86_400), (first, .after, "after", 0),
            (first, .progress, "site1", -60), (first, .progress, "site2", -120),
            (first, .progress, "site1", -180), (first, .progress, "site1", -240),
            (second, .progress, "site2", -360), (second, .progress, "site1", -420)
        ]
        for (index, sample) in samples.enumerated() {
            if Launch.state == "before" && sample.1 == .after { continue }
            guard let bytes = Seed.image(sample.2)?.jpegData(compressionQuality: 0.88) else { throw SiteError.photo }
            let checkID = index < 3 ? first.checklist[index].id : nil
            let shot = Shot(siteID: sample.0.id, checkID: checkID, date: now.addingTimeInterval(sample.3),
                            zone: Seed.zone, gps: sample.0.gps, address: sample.0.address, stage: sample.1)
            try write(bytes, to: photo(shot.id, original: true))
            try write(Imaging.render(bytes, shot: shot, job: sample.0, stamp: Stamp(), logo: nil), to: photo(shot.id))
            next.shots.append(shot)
            if index < 3 { next.jobs[0].checklist[index].completed = now }
        }
        next.captured = next.shots.count
        if Launch.state == "store" {
            let sizes: [WallSide: WallSize] = [
                .a: WallSize(width: 420, height: 260), .b: WallSize(width: 330, height: 260),
                .c: WallSize(width: 420, height: 260), .d: WallSize(width: 330, height: 260)
            ]
            let pins = [
                WallPin(side: .a, point: MarkPoint(x: 84, y: 110), measured: true),
                WallPin(side: .a, point: MarkPoint(x: 281, y: 175), measured: true),
                WallPin(side: .c, point: MarkPoint(x: 120, y: 60), measured: true),
                WallPin(side: .d, point: MarkPoint(x: 205, y: 147), measured: true)
            ]
            for (index, pin) in pins.enumerated() {
                guard let bytes = Seed.image(index.isMultiple(of: 2) ? "before" : "site1")?
                    .jpegData(compressionQuality: 0.88) else { throw SiteError.photo }
                try write(bytes, to: wallImage(pin))
            }
            next.jobs[0].wallRooms = [WallRoom(title: L.t("wall.seedRoom"), walls: sizes, pins: pins)]
        }
        try commit(next)
    }

    func seedHandoff() throws -> URL {
        guard Launch.testing, Launch.state == "store", var job = library.jobs.first,
              let known = library.photos(job.id).first(where: { $0.stage == .before }),
              let check = job.checklist.dropFirst(3).first,
              let remoteID = UUID(uuidString: "AF067523-A601-49CB-AEFD-8D728A380016"),
              let bytes = Seed.image("site2")?.jpegData(compressionQuality: 0.88) else { throw SiteError.archive }
        let date = known.date.addingTimeInterval(86_460)
        let remote = Shot(id: remoteID, siteID: job.id, checkID: check.id, date: date, stage: .progress)
        var completed = check
        completed.completed = date
        job.checklist = [completed]
        job.wallRooms = nil
        let manifest = PackageManifest(jobs: [job], shots: [known, remote])
        return try archiveFile("CrewHandoff.jobsite", entries: [
            ("jobsite.json", .bytes(try JSONEncoder().encode(manifest))),
            (known.id.uuidString + ".jpg", .file(photo(known.id, original: true))),
            (remote.id.uuidString + ".jpg", .bytes(bytes))
        ])
    }
}
