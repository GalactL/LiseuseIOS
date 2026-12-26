import OSLog

enum VaultLogger {
    private static let logger = Logger(subsystem: "com.galactl.liseuse", category: "vault")

    static func info(_ staticMessage: StaticString) {
        let message = staticMessage.description
        logger.info("\(message, privacy: .public)")
    }

    static func warning(_ staticMessage: StaticString) {
        let message = staticMessage.description
        logger.warning("\(message, privacy: .public)")
    }

    static func error(_ staticMessage: StaticString, code: String) {
        let message = staticMessage.description
        logger.error("\(message, privacy: .public) [code=\(code, privacy: .private)]")
    }
}
