import Foundation
import UIKit

@MainActor
extension Store {
    func wallImage(_ pin: WallPin, proof: Bool = false) -> URL {
        photoFolder.appendingPathComponent(pin.filename(proof: proof))
    }

    func saveRoom(_ room: WallRoom, for jobID: UUID, pro: Bool) throws {
        guard room.valid else { throw SiteError.wall }
        var next = library
        let job = try wallJob(jobID, in: next, pro: pro)
        var rooms = next.jobs[job].wallRooms ?? []
        if let index = rooms.firstIndex(where: { $0.id == room.id }) {
            var updated = room
            updated.pins = rooms[index].pins
            guard updated.valid else { throw SiteError.wall }
            rooms[index] = updated
        } else {
            rooms.append(room)
        }
        next.jobs[job].wallRooms = rooms
        try commit(next)
    }

    func saveWallPin(_ pin: WallPin, image: Data? = nil, proof: Bool = false,
                     jobID: UUID, roomID: UUID, pro: Bool) throws {
        var next = library
        let job = try wallJob(jobID, in: next, pro: pro)
        guard var rooms = next.jobs[job].wallRooms, let index = rooms.firstIndex(where: { $0.id == roomID }),
              rooms[index].walls[pin.side]?.contains(pin.point) == true else { throw SiteError.wall }
        var saved = pin
        if let existing = rooms[index].pins.firstIndex(where: { $0.id == pin.id }) {
            let old = rooms[index].pins[existing]
            guard old.side == pin.side, image == nil || (proof && !old.hasProof) else { throw SiteError.wall }
            saved.hasProof = old.hasProof || proof
            rooms[index].pins[existing] = saved
        } else {
            guard image != nil, !proof else { throw SiteError.wall }
            rooms[index].pins.append(saved)
        }
        next.jobs[job].wallRooms = rooms
        let url = wallImage(saved, proof: proof)
        if let image {
            guard Imaging.validOriginal(image) else { throw SiteError.photo }
            try write(image, to: url)
        }
        do { try commit(next) }
        catch {
            if image != nil { try? FileManager.default.removeItem(at: url) }
            throw error
        }
    }

    private func wallJob(_ id: UUID, in library: Library, pro: Bool) throws -> Int {
        guard let job = library.jobs.firstIndex(where: { $0.id == id }),
              library.jobs[job].archived == nil, !library.jobs[job].shared || pro else { throw SiteError.limit }
        return job
    }
}
