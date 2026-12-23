import Foundation

enum Launch {
    static let freePeriod = false
    static let arguments = ProcessInfo.processInfo.arguments
    #if DEBUG
    static let testing = arguments.contains("-seed")
    #else
    static let testing = false
    #endif

    static let state = arguments.first(where: { $0.hasPrefix("-state-") }).map {
        String($0.dropFirst(7))
    } ?? "compare"
}

enum L {
    static func t(_ key: String) -> String {
        Bundle.main.localizedString(forKey: key, value: nil, table: nil)
    }

    static func f(_ key: String, _ args: CVarArg...) -> String {
        String(format: t(key), locale: .current, arguments: args)
    }
}
