import CoreLocation
import PDFKit
import UIKit
import XCTest
@testable import SitePhoto

final class SitePhotoTests: XCTestCase {
    private let origin = GPS(latitude: 0, longitude: 11)

    private func east(_ meters: Double) -> GPS {
        GPS(latitude: 0, longitude: origin.longitude + meters / 111_319.49)
    }

    func testNearestSiteBoundaryAndUnassigned() {
        let near = Job(title: "99 m", gps: east(99))
        let far = Job(title: "101 m", gps: east(101))
        let archived = Job(title: "archived", gps: origin, archived: .now)
        var library = Library(jobs: [far, archived, near])
        XCTAssertEqual(library.nearby(origin).map(\.id), [near.id, far.id])
        XCTAssertEqual(library.nearest(origin)?.id, near.id)
        library.jobs.removeAll { $0.id == near.id }
        XCTAssertNil(library.nearest(origin))
        XCTAssertNil(library.nearest(nil))
        library.shots = [Shot(siteID: library.nearest(nil)?.id)]
        XCTAssertEqual(library.photos(nil).count, 1)
        XCTAssertEqual(Imaging.lines(library.shots[0], job: nil, stamp: Stamp()).count, 1)
    }

    func testWatermarkFitsPortraitLandscapeAndJapaneseAddress() throws {
        let address = String(repeating: "東京都千代田区丸の内一丁目新丸の内ビルディング", count: 20)
        let shot = Shot(gps: origin, address: address, note: "配管を確認")
        for size in [CGSize(width: 3000, height: 4000), CGSize(width: 4000, height: 3000)] {
            let layout = Imaging.layout(size: size, shot: shot, job: Job(title: "現場"), stamp: Stamp(), logo: true)
            let frame = CGRect(origin: .zero, size: size)
            XCTAssertTrue(frame.contains(layout.band))
            XCTAssertTrue(layout.band.contains(layout.text))
            XCTAssertTrue(layout.band.contains(layout.logo))
            XCTAssertEqual(layout.band.maxY, frame.maxY, accuracy: 0.01)
            let wrapped = Imaging.wrap(address, font: layout.font, width: layout.text.width, limit: 3)
            XCTAssertEqual(wrapped.count, 3)
            XCTAssertTrue(wrapped.last?.hasSuffix("…") == true)
            for line in layout.lines {
                let width = (line as NSString).size(withAttributes: [.font: layout.font]).width
                XCTAssertLessThanOrEqual(width, layout.text.width + 1)
            }
        }
    }

    func testSiteBoardFitsEveryOrientationAndKeepsOldData() throws {
        let check = Check(title: "下地補修")
        let job = Job(title: String(repeating: "丸の内一丁目外壁改修工事", count: 6), checklist: [check])
        let shot = Shot(checkID: check.id, note: "北面 2F 窓下")
        for size in [CGSize(width: 3000, height: 4000), CGSize(width: 4000, height: 3000), CGSize(width: 640, height: 640)] {
            for position in BoardPosition.allCases {
                var stamp = Stamp(style: .kokuban, company: "山田工務店")
                stamp.board = position
                let board = Imaging.board(size: size, shot: shot, job: job, stamp: stamp)
                XCTAssertTrue(CGRect(origin: .zero, size: size).contains(board.frame))
                XCTAssertEqual(board.frame.midX > size.width / 2, position == .small)
                XCTAssertEqual(board.rows.map(\.lines.count), [2, 1, 1, 1, 1])
                XCTAssertTrue(board.rows[0].lines.last?.hasSuffix("…") == true)
                XCTAssertEqual(board.rows[1].lines, ["下地補修"])
            }
        }
        let image = UIGraphicsImageRenderer(size: CGSize(width: 800, height: 600)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 800, height: 600))
        }
        let bytes = try XCTUnwrap(image.jpegData(compressionQuality: 0.95))
        let board = try Imaging.render(bytes, shot: shot, job: job, stamp: Stamp(style: .kokuban), logo: nil)
        XCTAssertNotEqual(board, try Imaging.render(bytes, shot: shot, job: job, stamp: Stamp(), logo: nil))
        let old = try JSONDecoder().decode(Stamp.self, from: Data(#"{"style":"classic","company":"a","showLogo":true}"#.utf8))
        XCTAssertNil(old.board)
    }

    @MainActor func testReburnUsesOriginalAndCaptureChecksItem() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = Store(root: root)
        let check = Check(title: "Check wiring")
        let job = Job(title: "Job", gps: origin, checklist: [check])
        let image = UIGraphicsImageRenderer(size: CGSize(width: 220, height: 320)).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 220, height: 320))
        }
        let bytes = try XCTUnwrap(image.jpegData(compressionQuality: 0.97))
        var shot = try store.save(original: bytes, shot: Shot(checkID: check.id, gps: origin),
                                  newJob: job, pro: false)
        XCTAssertEqual(store.library.jobs.first?.checklist.first?.completed, shot.date)
        let untouched = try Data(contentsOf: store.photo(shot.id, original: true))
        XCTAssertEqual(untouched, bytes)
        try Data([1, 2, 3]).write(to: store.photo(shot.id))
        shot.address = "東京都千代田区"
        try store.reburn(shot)
        let expected = try Imaging.render(bytes, shot: shot, job: job, stamp: Stamp(), logo: nil)
        XCTAssertEqual(try Data(contentsOf: store.photo(shot.id)), expected)
        XCTAssertEqual(try Data(contentsOf: store.photo(shot.id, original: true)), bytes)
        for number in 2...3 {
            let job = Job(title: String(number))
            _ = try store.save(original: bytes, shot: Shot(), newJob: job, pro: false)
        }
        XCTAssertThrowsError(try store.save(original: bytes, shot: Shot(), newJob: Job(title: "four"), pro: false))
        XCTAssertEqual(store.library.ownedCount, 3)
    }

    func testMergeDeduplicatesAndMergesChecks() {
        var existing = Job(title: "Local", checklist: [Check(title: "Work")])
        let local = Shot(siteID: existing.id)
        let remote = Shot(siteID: existing.id, checkID: existing.checklist.first?.id)
        var library = Library(jobs: [existing], shots: [local])
        existing.checklist[0].completed = .now
        library.merge(jobs: [existing], shots: [local, remote, remote], imported: true)
        library.merge(jobs: [existing], shots: [remote], imported: true)
        XCTAssertEqual(library.jobs.count, 1)
        XCTAssertEqual(library.shots.count, 2)
        XCTAssertNotNil(library.jobs.first?.checklist.first?.completed)
    }

    @MainActor func testZipAndTeamPackageRoundTrip() throws {
        let bytes = Data("123456789".utf8)
        XCTAssertEqual(Zip.crc(bytes), 0xcbf43926)
        let packed = try Zip.write([("jobsite.json", bytes)])
        XCTAssertEqual(try Zip.read(packed)["jobsite.json"], bytes)
        var damaged = packed
        damaged[44] ^= 1
        XCTAssertThrowsError(try Zip.read(damaged))
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let sender = Store(root: base.appendingPathComponent("sender"))
        let receiver = Store(root: base.appendingPathComponent("receiver"))
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 200)).image {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 120, height: 200))
        }
        let original = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        let shot = try sender.save(original: original, shot: Shot(gps: origin), newJob: Job(title: "Team"), pro: true)
        let url = try sender.package()
        try receiver.importPackage(url)
        try receiver.importPackage(url)
        XCTAssertEqual(receiver.library.shots.map(\.id), [shot.id])
        XCTAssertEqual(receiver.library.jobs.count, 1)
        XCTAssertTrue(receiver.library.jobs[0].shared)
        XCTAssertEqual(try Data(contentsOf: receiver.photo(shot.id, original: true)), original)
    }

    @MainActor func testWallRecordReloadPDFAndIncrementalProof() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let sender = Store(root: base.appendingPathComponent("sender"))
        let receiver = Store(root: base.appendingPathComponent("receiver"))
        let job = Job(title: "Oak Street")
        var initial = Library()
        initial.jobs = [job]
        try sender.commit(initial)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 200)).image {
            UIColor.red.setFill()
            $0.fill(CGRect(x: 0, y: 0, width: 120, height: 200))
        }
        let original = try XCTUnwrap(image.jpegData(compressionQuality: 0.9))
        let walls = Dictionary(uniqueKeysWithValues: WallSide.allCases.map { ($0, WallSize(width: 400, height: 250)) })
        let room = WallRoom(title: "Kitchen", walls: walls)
        try sender.saveRoom(room, for: job.id, pro: false)
        var pin = WallPin(side: .a, point: MarkPoint(x: 84, y: 110))
        try sender.saveWallPin(pin, image: original, jobID: job.id, roomID: room.id, pro: false)
        pin.point = MarkPoint(x: 82.5, y: 108)
        pin.measured = true
        try sender.saveWallPin(pin, jobID: job.id, roomID: room.id, pro: false)
        var outside = pin
        outside.point.y = 251
        XCTAssertThrowsError(try sender.saveWallPin(outside, jobID: job.id, roomID: room.id, pro: false))
        try receiver.importPackage(sender.package())

        try sender.saveWallPin(pin, image: original, proof: true, jobID: job.id, roomID: room.id, pro: false)
        let handoff = try sender.package()
        try receiver.importPackage(handoff)
        try receiver.importPackage(handoff)
        let reloaded = Store(root: receiver.root)
        let stored = try XCTUnwrap(reloaded.library.jobs.first?.wallRooms?.first)
        XCTAssertEqual(stored.pins.count, 1)
        XCTAssertEqual(stored.pins.first?.point, pin.point)
        XCTAssertEqual(stored.pins.first?.measured, true)
        XCTAssertEqual(stored.pins.first?.hasProof, true)
        XCTAssertEqual(try Data(contentsOf: reloaded.wallImage(pin)), original)
        XCTAssertEqual(try Data(contentsOf: reloaded.wallImage(pin, proof: true)), original)
        let data = try WallReport.pdf(room: stored, jobTitle: job.title, photoFolder: reloaded.photoFolder)
        let pdf = try XCTUnwrap(PDFDocument(data: data))
        XCTAssertEqual(pdf.pageCount, 2)
        XCTAssertTrue(pdf.page(at: 1)?.string?.contains(pin.point.x.wallNumber) == true)
    }

    func testPDFPaginationDatesAndDensity() throws {
        let now = Date(timeIntervalSince1970: 1_762_502_400)
        var shots = (0..<7).map { Shot(date: now.addingTimeInterval(Double($0)), zone: "UTC", stage: .before) }
        shots.append(Shot(date: now.addingTimeInterval(86_400), zone: "UTC", stage: .after))
        for n in [2, 4, 6] {
            let pages = Reports.photoPages(shots, perPage: n)
            XCTAssertEqual(pages.map(\.count), (n == 2 ? [2, 2, 2, 1] : n == 4 ? [4, 3] : [6, 1]) + [1])
            let pdf = Reports.pdf(job: Job(title: "Kitchen"), photos: shots,
                                  options: ReportOptions(perPage: n), logo: nil) { _ in nil }
            XCTAssertEqual(PDFDocument(data: pdf)?.pageCount, pages.count + 3)
        }
        XCTAssertNil(Reports.qr(for: "__APP_STORE_ID__"))
        XCTAssertNotNil(Reports.qr(for: "123456789"))
        let selected = ReportOptions(selected: [shots[0].id])
        XCTAssertEqual(Reports.selection(shots, options: selected).count, 1)
    }

    func testCodesRejectInvalidAndOversizedInput() throws {
        let template = TemplateCode(style: .evidence, showLogo: false, checklist: ["paint", "inspection"])
        XCTAssertEqual(try TemplateCode.decode(template.encode()), template)
        for value in ["SITE2:classic,1", "SITE1:unknown,1", "SITE1:classic,2",
                      "SITE1:classic,1,,paint", "SITE1:classic,1,paint,paint",
                      "SITE1:classic,1,client address",
                      "SITE1:classic,1," + String(repeating: "x", count: 201)] {
            XCTAssertThrowsError(try TemplateCode.decode(value))
        }
    }

    func testFreeLimitAndOneUseCredits() {
        XCTAssertTrue(Access.allowsNewJob(count: 2, pro: false))
        XCTAssertFalse(Access.allowsNewJob(count: 3, pro: false))
        XCTAssertTrue(Access.allowsNewJob(count: 3, pro: true))
        var access = Access()
        for credit in PreviewCredit.allCases {
            XCTAssertTrue(access.allows(credit, pro: false))
            access.delivered(credit, pro: true)
            XCTAssertTrue(access.allows(credit, pro: false))
            access.delivered(credit, pro: false)
            XCTAssertFalse(access.allows(credit, pro: false))
            XCTAssertTrue(access.allows(credit, pro: true))
        }
        XCTAssertFalse(access.exportedReport(version: "1.0"))
        XCTAssertFalse(access.exportedReport(version: "1.0"))
        XCTAssertTrue(access.exportedReport(version: "1.0"))
        XCTAssertFalse(access.exportedReport(version: "1.0"))
        XCTAssertFalse(access.exportedReport(version: "1.1"))
    }

    func testMilestonesOnlyAwardOnce() {
        var library = Library()
        library.captured = 999
        library.completed = Set((0..<49).map { _ in UUID() })
        XCTAssertTrue(library.earn().isEmpty)
        library.captured += 1
        library.completed.insert(UUID())
        XCTAssertEqual(Set(library.earn()), [.photos, .jobs])
        XCTAssertTrue(library.earn().isEmpty)
    }
}
