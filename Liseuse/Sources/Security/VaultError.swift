import Foundation

enum VaultError: Error, LocalizedError, Equatable, Sendable {
    case emptyData
    case invalidPDFHeader
    case corruptedPDF
    case passwordProtectedPDF
    case emptyPDFPages
    case duplicateBook(existingID: UUID, sha256: String)
    case keyMismatch
    case corruptedEncryptedData
    case keychainFailure(status: Int32)
    case fileNotFound
    case ioFailure
    case catalogEncodingFailure
    case catalogDecodingFailure

    var errorDescription: String? {
        switch self {
        case .emptyData:
            return "Le fichier est vide et ne peut pas être importé."
        case .invalidPDFHeader:
            return "Ce fichier n'est pas un document PDF valide."
        case .corruptedPDF:
            return "Ce fichier PDF est corrompu ou illisible."
        case .passwordProtectedPDF:
            return "Ce PDF est protégé par un mot de passe et ne peut pas être importé."
        case .emptyPDFPages:
            return "Ce document PDF ne contient aucune page."
        case .duplicateBook:
            return "Ce document PDF est déjà présent dans votre bibliothèque."
        case .keyMismatch:
            return "La clé de chiffrement de cet appareil ne correspond plus au coffre-fort (par exemple après une réinstallation). Réinitialisez le coffre-fort pour repartir sur une base saine."
        case .corruptedEncryptedData:
            return "Les données chiffrées sont corrompues ou altérées et ne peuvent pas être déchiffrées."
        case .keychainFailure:
            return "Impossible d'accéder au trousseau sécurisé de l'appareil."
        case .fileNotFound:
            return "Le fichier demandé est introuvable dans le coffre-fort."
        case .ioFailure:
            return "Impossible d'enregistrer ou de lire les données locales en toute sécurité."
        case .catalogEncodingFailure:
            return "Impossible d'enregistrer le catalogue de la bibliothèque."
        case .catalogDecodingFailure:
            return "Impossible de lire le catalogue de la bibliothèque."
        }
    }
}
