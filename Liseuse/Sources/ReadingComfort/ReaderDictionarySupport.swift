import Foundation
import SwiftUI
import UIKit

/// Identifies a single offline dictionary lookup presentation for a selected reading term.
struct DictionaryLookupRequest: Identifiable, Equatable, Hashable, Sendable {
    let id: UUID
    let term: String

    init(id: UUID = UUID(), term: String) {
        self.id = id
        self.term = term
    }
}

/// Validates and normalizes text selections eligible for offline iOS dictionary lookup.
enum ReaderDictionaryPolicy {
    static let maxWordCount: Int = 4
    static let maxCharacterCount: Int = 60

    private static let trimCharacterSet: CharacterSet = {
        var set = CharacterSet.whitespacesAndNewlines
        set.formUnion(.punctuationCharacters)
        set.insert(charactersIn: "«»“”‘’\"'")
        return set
    }()

    static func normalizedTerm(from rawSelection: String?) -> String? {
        guard let rawSelection else {
            return nil
        }

        if rawSelection.unicodeScalars.contains(where: {
            $0 == "\n" || $0 == "\r" || CharacterSet.newlines.contains($0)
        }) {
            return nil
        }

        let trimmed = rawSelection.trimmingCharacters(in: trimCharacterSet)
        let words = trimmed.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty, words.count <= maxWordCount else {
            return nil
        }

        let collapsed = words.joined(separator: " ")
        guard !collapsed.isEmpty, collapsed.count <= maxCharacterCount else {
            return nil
        }

        guard collapsed.rangeOfCharacter(from: .alphanumerics) != nil else {
            return nil
        }

        return collapsed
    }

    static func isLookupCandidate(_ rawSelection: String?) -> Bool {
        normalizedTerm(from: rawSelection) != nil
    }
}

/// Modal sheet wrapping Apple's strictly offline `UIReferenceLibraryViewController`.
/// If no local dictionary is installed for the term, iOS natively presents its offline dictionary manager.
struct OfflineDictionarySheet: View {
    let term: String
    let theme: ReadingTheme

    @Environment(EyeProtectionController.self) private var eyeProtection: EyeProtectionController?

    init(term: String, theme: ReadingTheme) {
        self.term = term
        self.theme = theme
    }

    private var isDarkSurface: Bool {
        theme == .nuit
    }

    var body: some View {
        ReferenceLibraryViewControllerRepresentable(term: term)
            .ignoresSafeArea()
            .preferredColorScheme(isDarkSurface ? .dark : .light)
            .optionalEyeProtectionOverlay(eyeProtection, isDarkSurface: isDarkSurface)
    }
}

private struct ReferenceLibraryViewControllerRepresentable: UIViewControllerRepresentable {
    let term: String

    func makeUIViewController(context: Context) -> UIReferenceLibraryViewController {
        UIReferenceLibraryViewController(term: term)
    }

    func updateUIViewController(
        _ uiViewController: UIReferenceLibraryViewController,
        context: Context
    ) {}
}
