import CoreLocation
import Foundation

struct GPS: Codable, Equatable {
    let latitude: Double
    let longitude: Double
    var valid: Bool { (-90...90).contains(latitude) && (-180...180).contains(longitude) }
    var location: CLLocation { CLLocation(latitude: latitude, longitude: longitude) }
    var text: String { String(format: "%.6f, %.6f", latitude, longitude) }
}

enum Stage: String, CaseIterable, Codable, Identifiable {
    case before, after, progress
    var id: Self { self }
    var label: String { L.t("stage." + rawValue) }
}

struct Check: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var completed: Date?
}

enum MarkTool: String, CaseIterable, Codable, Identifiable {
    case arrow, circle, text, redact, pen
    var id: Self { self }
    var label: String { L.t("mark." + rawValue) }
    var symbol: String {
        switch self {
        case .arrow: return "arrow.up.right"
        case .circle: return "circle"
        case .text: return "textformat"
        case .redact: return "rectangle.fill"
        case .pen: return "pencil.tip"
        }
    }
}

struct MarkPoint: Codable, Equatable {
    var x: Double
    var y: Double
}

struct Mark: Codable, Identifiable, Equatable {
    var id = UUID()
    var tool: MarkTool
    var points: [MarkPoint]
    var text = ""
}

struct Shot: Codable, Identifiable, Equatable {
    var id = UUID()
    var siteID: UUID?
    var checkID: UUID?
    var date = Date()
    var zone = TimeZone.current.identifier
    var gps: GPS?
    var address = ""
    var stage = Stage.progress
    var note = ""
    var marks: [Mark] = []
    var stamp: Stamp?
}

struct Job: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var address = ""
    var gps: GPS?
    var workOrder = ""
    var note = ""
    var archived: Date?
    var shared = false
    var checklist: [Check] = []
    var wallRooms: [WallRoom]?
}

enum WallSide: String, CaseIterable, Codable, Identifiable {
    case a, b, c, d
    var id: Self { self }
    var label: String { L.t("wall.side." + rawValue) }
}

struct WallSize: Codable, Equatable {
    var width: Double
    var height: Double
    var valid: Bool { (1...100_000).contains(width) && (1...100_000).contains(height) }
    var label: String { L.f("wall.size", width.wallNumber, height.wallNumber) }

    func contains(_ point: MarkPoint) -> Bool {
        (0...width).contains(point.x) && (0...height).contains(point.y)
    }
}

extension Double {
    var wallNumber: String { formatted(.number.precision(.fractionLength(0...2)).grouping(.never)) }
}

struct WallPin: Codable, Identifiable, Equatable {
    var id = UUID()
    var side: WallSide
    var point: MarkPoint
    var measured = false
    var hasProof = false
    var date = Date()

    var coordinates: String { L.f("wall.coordinates", point.x.wallNumber, point.y.wallNumber) }
    func filename(proof: Bool) -> String { "wall-" + id.uuidString + (proof ? "-proof.jpg" : ".jpg") }
    var filenames: [String] { [filename(proof: false)] + (hasProof ? [filename(proof: true)] : []) }
}

struct WallRoom: Codable, Identifiable, Equatable {
    var id = UUID()
    var title: String
    var walls: [WallSide: WallSize]
    var pins: [WallPin] = []

    var valid: Bool {
        guard Set(walls.keys) == Set(WallSide.allCases), walls.values.allSatisfy(\.valid),
              Set(pins.map(\.id)).count == pins.count else { return false }
        return pins.allSatisfy { walls[$0.side]?.contains($0.point) == true }
    }
}

enum StampStyle: String, Codable, CaseIterable, Identifiable {
    case classic, compact, evidence, workOrder, kokuban
    var id: Self { self }
    var label: String { L.t("stamp." + rawValue) }
}
enum BoardPosition: String, Codable, CaseIterable, Identifiable {
    case standard, small, large
    var id: Self { self }
    var label: String { L.t("board.size." + rawValue) }
    var widthFactor: CGFloat { self == .small ? 0.36 : self == .large ? 0.52 : 0.43 }
    var trailing: Bool { self == .small }
}
struct Stamp: Codable, Equatable {
    var style = StampStyle.classic
    var company = ""
    var showLogo = true
    var board: BoardPosition?
}
struct Preferences: Codable, Equatable {
    var stamp = Stamp()
    var feet = false
    var hideBrand = false
    var checklist: [String] = []
}
enum PreviewCredit: String, Codable, CaseIterable {
    case report, zip, daily
}
struct Access: Codable {
    var used: Set<PreviewCredit> = []
    var reportExports: [String: Int] = [:]
    var ratedVersions: Set<String> = []
    func allows(_ credit: PreviewCredit, pro: Bool) -> Bool { pro || !used.contains(credit) }
    static func allowsNewJob(count: Int, pro: Bool) -> Bool { pro || count < 3 }

    mutating func delivered(_ credit: PreviewCredit, pro: Bool) {
        if !pro { used.insert(credit) }
    }

    mutating func exportedReport(version: String) -> Bool {
        reportExports[version, default: 0] += 1
        guard reportExports[version, default: 0] >= 3, !ratedVersions.contains(version) else { return false }
        ratedVersions.insert(version)
        return true
    }
}

enum Milestone: String, CaseIterable, Codable, Identifiable {
    case photos, jobs
    var id: Self { self }
    var headline: String { L.t("milestone." + rawValue) }
}

struct Library: Codable {
    var jobs: [Job] = []
    var shots: [Shot] = []
    var prefs = Preferences()
    var access = Access()
    var captured = 0
    var completed: Set<UUID> = []
    var awarded: Set<Milestone> = []

    var ownedCount: Int { jobs.filter { !$0.shared }.count }

    func nearest(_ gps: GPS?, radius: Double = 100) -> Job? {
        nearby(gps).first { job in
            guard let gps, let point = job.gps else { return false }
            return point.location.distance(from: gps.location) <= radius
        }
    }

    func nearby(_ gps: GPS?) -> [Job] {
        let active = jobs.filter { $0.archived == nil && !$0.shared }
        guard let gps, gps.valid else { return active }
        return active.enumerated().sorted { lhs, rhs in
            let a = lhs.element.gps?.location.distance(from: gps.location) ?? .infinity
            let b = rhs.element.gps?.location.distance(from: gps.location) ?? .infinity
            return a == b ? lhs.offset < rhs.offset : a < b
        }.map(\.element)
    }

    func photos(_ id: UUID?) -> [Shot] {
        shots.filter { $0.siteID == id }.sorted { $0.date > $1.date }
    }

    mutating func earn() -> [Milestone] {
        let eligible: [Milestone] = (captured >= 1000 ? [.photos] : []) + (completed.count >= 50 ? [.jobs] : [])
        return eligible.filter { awarded.insert($0).inserted }
    }

    mutating func merge(jobs incomingJobs: [Job], shots incomingShots: [Shot], imported: Bool) {
        for incoming in incomingJobs {
            if let index = jobs.firstIndex(where: { $0.id == incoming.id }) {
                for check in incoming.checklist {
                    if let old = jobs[index].checklist.firstIndex(where: { $0.id == check.id }) {
                        if let completed = check.completed,
                           jobs[index].checklist[old].completed.map({ $0 < completed }) ?? true {
                            jobs[index].checklist[old].completed = completed
                        }
                    } else {
                        jobs[index].checklist.append(check)
                    }
                }
                if let incomingRooms = incoming.wallRooms {
                    var rooms = jobs[index].wallRooms ?? []
                    for room in incomingRooms {
                        if let existing = rooms.firstIndex(where: { $0.id == room.id }) {
                            for pin in room.pins {
                                if let match = rooms[existing].pins.firstIndex(where: { $0.id == pin.id }) {
                                    if pin.hasProof { rooms[existing].pins[match].hasProof = true }
                                } else if rooms[existing].walls[pin.side]?.contains(pin.point) == true {
                                    rooms[existing].pins.append(pin)
                                }
                            }
                        } else {
                            rooms.append(room)
                        }
                    }
                    jobs[index].wallRooms = rooms
                }
            } else {
                var job = incoming
                if imported { job.shared = true }
                jobs.append(job)
            }
        }
        var known = Set(shots.map(\.id))
        shots.append(contentsOf: incomingShots.filter { known.insert($0.id).inserted })
    }
}

enum SiteError: LocalizedError {
    case storage, photo, archive, code, limit, empty, camera, wall
    var errorDescription: String? {
        switch self {
        case .storage: return L.t("error.storage")
        case .photo: return L.t("error.photo")
        case .archive: return L.t("error.archive")
        case .code: return L.t("error.code")
        case .limit: return L.t("error.limit")
        case .empty: return L.t("error.empty")
        case .camera: return L.t("error.camera")
        case .wall: return L.t("wall.invalid")
        }
    }
}
