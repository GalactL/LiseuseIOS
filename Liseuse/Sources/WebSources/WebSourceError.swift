import Foundation

enum WebSourceError: Error, LocalizedError, Equatable, Sendable {
    case invalidURL
    case nonHTTPSURL
    case credentialsInURL
    case localOrPrivateHost
    case blockedDomain(String)
    case downloadRedirectBlocked(String)
    case tooManyRedirects
    case fileTooLarge(maxBytes: Int64)
    case emptyDownload
    case unsupportedDownloadFormat
    case invalidServerResponse(statusCode: Int)
    case networkFailure
    case invalidSearchResponse
    case emptySearchQuery
    case noDownloadableFormat

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "L'adresse web fournie n'est pas valide."
        case .nonHTTPSURL:
            return "Seules les adresses sécurisées en HTTPS sont autorisées (HTTPS obligatoire)."
        case .credentialsInURL:
            return "Les adresses contenant un identifiant ou un mot de passe sont refusées par sécurité."
        case .localOrPrivateHost:
            return "Les adresses locales ou privées (localhost, réseau local ou IP privée) sont bloquées par sécurité."
        case .blockedDomain(let domain):
            return "Le domaine « \(domain) » n'est pas autorisé pour cette source. Si vous lui faites confiance, ajoutez-le dans Réglages → Sites autorisés."
        case .downloadRedirectBlocked(let domain):
            return "Le téléchargement a été redirigé vers un domaine non autorisé (« \(domain) »). Si vous lui faites confiance, ajoutez-le dans Réglages → Sites autorisés."
        case .tooManyRedirects:
            return "Le téléchargement a été interrompu après un trop grand nombre de redirections."
        case .fileTooLarge(let maxBytes):
            let megabyte: Int64 = 1024 * 1024
            let maxMegabytes = max(1, Int((maxBytes + megabyte - 1) / megabyte))
            return "Ce fichier dépasse la taille maximale autorisée de \(maxMegabytes) Mo."
        case .emptyDownload:
            return "Le fichier téléchargé est vide et ne peut pas être importé."
        case .unsupportedDownloadFormat:
            return "Ce fichier n'est pas un livre EPUB sans DRM ni un document PDF valide."
        case .invalidServerResponse(let statusCode):
            return "Le serveur distant a renvoyé une réponse invalide (code HTTP \(statusCode))."
        case .networkFailure:
            return "Impossible de joindre la source distante. Vérifiez votre connexion Internet et réessayez."
        case .invalidSearchResponse:
            return "La réponse renvoyée par le catalogue distant est invalide ou illisible."
        case .emptySearchQuery:
            return "Saisissez un titre, un auteur ou un mot-clé pour lancer la recherche."
        case .noDownloadableFormat:
            return "Aucun format EPUB sans DRM ou PDF téléchargeable n'est disponible pour cet ouvrage."
        }
    }
}
