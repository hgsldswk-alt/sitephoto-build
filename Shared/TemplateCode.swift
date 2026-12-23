import Foundation

struct TemplateCode: Equatable {
    static let tasks = ["demolition", "utilities", "installation", "paint", "cleanup", "inspection"]
    static let prefix = "SITE1:"
    static let limit = 200

    var style: StampStyle
    var showLogo: Bool
    var checklist: [String]

    func encode() throws -> String {
        let body = ([style.rawValue, showLogo ? "1" : "0"] + checklist).joined(separator: ",")
        let code = Self.prefix + body
        _ = try Self.decode(code)
        return code
    }

    static func decode(_ input: String) throws -> Self {
        guard input.utf8.count <= limit, input.hasPrefix(prefix),
              input.utf8.allSatisfy({ (32...126).contains($0) }) else { throw SiteError.code }
        let fields = input.dropFirst(prefix.count).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard fields.count >= 2, let style = StampStyle(rawValue: fields[0]),
              ["0", "1"].contains(fields[1]) else { throw SiteError.code }
        let tasks = Array(fields.dropFirst(2))
        guard Set(tasks).count == tasks.count, Set(tasks).isSubset(of: Set(Self.tasks)) else { throw SiteError.code }
        return Self(style: style, showLogo: fields[1] == "1", checklist: tasks)
    }
}
