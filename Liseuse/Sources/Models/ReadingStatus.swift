import Foundation

enum ReadingStatus: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case toRead
    case reading
    case paused
    case finished

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .toRead:
            return "À lire"
        case .reading:
            return "En cours"
        case .paused:
            return "En pause"
        case .finished:
            return "Terminé"
        }
    }
}
