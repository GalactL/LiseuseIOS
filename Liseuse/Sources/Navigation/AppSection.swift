import Foundation

enum AppSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case bibliotheque
    case sources
    case statistiques
    case reglages

    var id: String { rawValue }

    var title: String {
        switch self {
        case .bibliotheque:
            return "Bibliothèque"
        case .sources:
            return "Sources"
        case .statistiques:
            return "Statistiques"
        case .reglages:
            return "Réglages"
        }
    }

    var systemImage: String {
        switch self {
        case .bibliotheque:
            return "books.vertical"
        case .sources:
            return "globe"
        case .statistiques:
            return "chart.bar"
        case .reglages:
            return "gearshape"
        }
    }

    var emptyStateTitle: String {
        switch self {
        case .bibliotheque:
            return "Votre bibliothèque est vide"
        case .sources:
            return "Aucune source configurée"
        case .statistiques:
            return "Aucune séance enregistrée"
        case .reglages:
            return "Préférences locales"
        }
    }

    var emptyStateDescription: String {
        switch self {
        case .bibliotheque:
            return "Importez un document PDF depuis Fichiers ou ouvrez un PDF dans Liseuse pour commencer votre lecture."
        case .sources:
            return "Ajoutez des sites HTTPS autorisés ou importez un lien PDF sécurisé directement sur cet appareil."
        case .statistiques:
            return "Votre temps de lecture quotidien et vos séries apparaîtront ici, stockés uniquement sur votre appareil."
        case .reglages:
            return "Ajustez les thèmes de lecture, les sources autorisées et la gestion du coffre chiffré local."
        }
    }
}
