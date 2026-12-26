import Foundation

struct RecommendedWebSourcePreset: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let shortDescription: String
    let baseURLString: String
    let allowedHosts: [String]

    func makeWebSource() -> WebSource {
        WebSource(
            name: name,
            baseURLString: baseURLString,
            allowedHosts: allowedHosts,
            isEnabled: true,
            isBuiltIn: false
        )
    }
}

enum RecommendedFrenchSources {
    static let all: [RecommendedWebSourcePreset] = [
        RecommendedWebSourcePreset(
            id: "beq",
            name: "Bibliothèque électronique du Québec (BEQ)",
            shortDescription: "Classiques francophones et littérature mondiale du domaine public en EPUB et PDF.",
            baseURLString: "https://beq.ebooksgratuits.com",
            allowedHosts: ["beq.ebooksgratuits.com", "ebooksgratuits.com"]
        ),
        RecommendedWebSourcePreset(
            id: "elg",
            name: "Ebooks libres et gratuits (ELG)",
            shortDescription: "Catalogue communautaire d'ouvrages francophones libres de droits sans DRM.",
            baseURLString: "https://www.ebooksgratuits.com",
            allowedHosts: ["ebooksgratuits.com"]
        ),
        RecommendedWebSourcePreset(
            id: "gallica",
            name: "Gallica (BnF)",
            shortDescription: "Bibliothèque numérique de la Bibliothèque nationale de France en accès libre.",
            baseURLString: "https://gallica.bnf.fr",
            allowedHosts: ["gallica.bnf.fr"]
        ),
        RecommendedWebSourcePreset(
            id: "wikisource-fr",
            name: "Wikisource francophone",
            shortDescription: "Textes du domaine public vérifiés par la communauté avec export EPUB et PDF.",
            baseURLString: "https://fr.wikisource.org",
            allowedHosts: ["fr.wikisource.org", "ws-export.wmcloud.org"]
        ),
        RecommendedWebSourcePreset(
            id: "noslivres",
            name: "Nos Livres",
            shortDescription: "Catalogue unifié regroupant les principales bibliothèques francophones libres.",
            baseURLString: "https://noslivres.net",
            allowedHosts: [
                "noslivres.net",
                "beq.ebooksgratuits.com",
                "ebooksgratuits.com",
                "gallica.bnf.fr"
            ]
        )
    ]
}
