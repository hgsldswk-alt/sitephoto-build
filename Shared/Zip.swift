import Foundation

enum Zip {
    typealias Entry = (name: String, bytes: Data)

    enum Source {
        case bytes(Data)
        case file(URL)

        func read() throws -> Data {
            switch self {
            case .bytes(let data): return data
            case .file(let url): return try Data(contentsOf: url, options: .mappedIfSafe)
            }
        }
    }

    typealias FileEntry = (name: String, source: Source)

    private static let table: [UInt32] = (0..<256).map { start in
        var value = UInt32(start)
        for _ in 0..<8 { value = (value >> 1) ^ (value & 1 == 1 ? 0xedb88320 : 0) }
        return value
    }

    static func crc(_ data: Data) -> UInt32 {
        ~data.reduce(UInt32.max) { ($0 >> 8) ^ table[Int(($0 ^ UInt32($1)) & 255)] }
    }

    static func write(_ entries: [Entry]) throws -> Data {
        var output = Data()
        try encode(count: entries.count, entryAt: { entries[$0] }) { output.append($0) }
        return output
    }

    static func writeFile(_ entries: [FileEntry], to url: URL) throws {
        let files = FileManager.default
        guard files.createFile(atPath: url.path, contents: nil,
                               attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        else { throw SiteError.storage }
        do {
            let handle = try FileHandle(forWritingTo: url)
            defer { try? handle.close() }
            try encode(count: entries.count, entryAt: { index in
                let item = entries[index]
                return (item.name, try item.source.read())
            }) { try handle.write(contentsOf: $0) }
            try handle.synchronize()
        } catch {
            try? files.removeItem(at: url)
            throw error
        }
    }

    private static func encode(count: Int, entryAt: (Int) throws -> Entry,
                               append: (Data) throws -> Void) throws {
        guard count < Int(UInt16.max) else { throw SiteError.archive }
        var position = 0
        var directory = Data()
        for index in 0..<count {
            let entry = try entryAt(index)
            let name = Data(entry.name.utf8)
            guard !name.isEmpty, name.count <= Int(UInt16.max),
                  entry.bytes.count < Int(UInt32.max),
                  position + entry.bytes.count + name.count + 30 < Int(UInt32.max) else { throw SiteError.archive }
            let offset = UInt32(position)
            let length = UInt32(entry.bytes.count)
            let checksum = crc(entry.bytes)
            var common = Data()
            common.le(UInt16(20))
            common.le(UInt16(0x0800))
            common.le(UInt16(0))
            common.le(UInt16(0))
            common.le(UInt16(33))
            common.le(checksum)
            common.le(length)
            common.le(length)
            common.le(UInt16(name.count))
            common.le(UInt16(0))

            var header = Data()
            header.le(UInt32(0x04034b50))
            header.append(common)
            header.append(name)
            try append(header)
            try append(entry.bytes)
            position += header.count + entry.bytes.count

            directory.le(UInt32(0x02014b50))
            directory.le(UInt16(20))
            directory.append(common)
            directory.le(UInt16(0))
            directory.le(UInt16(0))
            directory.le(UInt16(0))
            directory.le(UInt32(0))
            directory.le(offset)
            directory.append(name)
        }
        guard position + directory.count + 22 < Int(UInt32.max) else { throw SiteError.archive }
        try append(directory)
        var end = Data()
        end.le(UInt32(0x06054b50))
        end.le(UInt16(0))
        end.le(UInt16(0))
        end.le(UInt16(count))
        end.le(UInt16(count))
        end.le(UInt32(directory.count))
        end.le(UInt32(position))
        end.le(UInt16(0))
        try append(end)
    }

    static func read(_ data: Data) throws -> [String: Data] {
        try index(data).mapValues { data.subdata(in: $0) }
    }

    static func index(_ data: Data) throws -> [String: Range<Int>] {
        let end = data.count - 22
        guard end >= 0, data.number(end, 4) == 0x06054b50,
              data.number(end + 4, 4) == 0, data.number(end + 20, 2) == 0 else { throw SiteError.archive }
        let expected = data.number(end + 10, 2)
        let start = data.number(end + 16, 4)
        guard start + data.number(end + 12, 4) == end,
              data.number(end + 8, 2) == expected else { throw SiteError.archive }
        var offset = 0
        var central = start
        var entries: [String: Range<Int>] = [:]
        while offset < start {
            guard offset + 30 <= start, central + 46 <= end,
                  data.number(offset, 4) == 0x04034b50, data.number(central, 4) == 0x02014b50,
                  data.number(central + 42, 4) == offset,
                  data.number(offset + 6, 2) & ~0x0800 == 0, data.number(offset + 8, 2) == 0,
                  entries.count < expected else { throw SiteError.archive }
            let length = data.number(offset + 18, 4)
            let nameLength = data.number(offset + 26, 2)
            let nameOffset = offset + 30
            let body = nameOffset + nameLength + data.number(offset + 28, 2)
            guard body + length <= start, central + 46 + nameLength <= end,
                  data.number(offset + 22, 4) == length,
                  data.number(central + 28, 2) == nameLength,
                  data.number(central + 30, 4) == 0,
                  let name = String(data: data.subdata(in: nameOffset..<(nameOffset + nameLength)), encoding: .utf8),
                  Data(name.utf8) == data.subdata(in: (central + 46)..<(central + 46 + nameLength)),
                  !name.isEmpty, entries[name] == nil else { throw SiteError.archive }
            let range = body..<(body + length)
            let checksum = data.number(offset + 14, 4)
            guard Int(crc(data[range])) == checksum,
                  data.number(central + 16, 4) == checksum,
                  data.number(central + 20, 4) == length,
                  data.number(central + 24, 4) == length else { throw SiteError.archive }
            entries[name] = range
            offset = body + length
            central += 46 + nameLength
        }
        guard offset == start, central == end, entries.count == expected else { throw SiteError.archive }
        return entries
    }
}

private extension Data {
    mutating func le<T: FixedWidthInteger>(_ value: T) {
        var little = value.littleEndian
        Swift.withUnsafeBytes(of: &little) { append(contentsOf: $0) }
    }

    func number(_ offset: Int, _ length: Int) -> Int {
        (0..<length).reduce(0) { $0 | (Int(self[offset + $1]) << (8 * $1)) }
    }
}
