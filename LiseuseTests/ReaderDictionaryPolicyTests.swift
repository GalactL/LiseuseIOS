import Foundation
import XCTest
@testable import Liseuse

final class ReaderDictionaryPolicyTests: XCTestCase {
    func testDictionaryLookupRequestIdentityAndEquality() {
        let fixedID = UUID()
        let first = DictionaryLookupRequest(id: fixedID, term: "horizon")
        let second = DictionaryLookupRequest(id: fixedID, term: "horizon")
        let differentID = DictionaryLookupRequest(term: "horizon")

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.hashValue, second.hashValue)
        XCTAssertNotEqual(first.id, differentID.id)
        XCTAssertEqual(first.term, "horizon")
    }

    func testTrimsWhitespacePunctuationGuillemetsAndSmartQuotes() {
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "  « bonjour ! »  "), "bonjour")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "“résilience”,"), "résilience")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "‘éphémère’;"), "éphémère")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "\"clarté\"."), "clarté")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "'sérénité'?"), "sérénité")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "— (mélancolie) :"), "mélancolie")
    }

    func testPreservesFrenchAccentsHyphensApostrophesAndCollapsesInternalSpaces() {
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "« l'éléphant »"), "l'éléphant")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "aujourd’hui,"), "aujourd’hui")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "arc-en-ciel !"), "arc-en-ciel")
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: "œuvre"), "œuvre")
        XCTAssertEqual(
            ReaderDictionaryPolicy.normalizedTerm(from: "  coup   de\t foudre  "),
            "coup de foudre"
        )
        XCTAssertEqual(
            ReaderDictionaryPolicy.normalizedTerm(from: "le tour du monde"),
            "le tour du monde"
        )
    }

    func testRejectsNilBlankNewlinesAndPunctuationOnlySelections() {
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: nil))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: ""))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "    \t  "))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "bonjour\nmonde"))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "bonjour\rmonde"))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "bonjour\r\nmonde"))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "\nbonjour"))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "..."))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "« — »"))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "***"))
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "€$%"))

        XCTAssertFalse(ReaderDictionaryPolicy.isLookupCandidate(nil))
        XCTAssertFalse(ReaderDictionaryPolicy.isLookupCandidate("   "))
        XCTAssertFalse(ReaderDictionaryPolicy.isLookupCandidate("ligne 1\nligne 2"))
        XCTAssertFalse(ReaderDictionaryPolicy.isLookupCandidate("« ! »"))
    }

    func testEnforcesWordCountAndCharacterCountLimits() {
        XCTAssertEqual(ReaderDictionaryPolicy.maxWordCount, 4)
        XCTAssertEqual(ReaderDictionaryPolicy.maxCharacterCount, 60)

        // Exactly 4 words -> valid
        XCTAssertTrue(ReaderDictionaryPolicy.isLookupCandidate("un deux trois quatre"))
        XCTAssertEqual(
            ReaderDictionaryPolicy.normalizedTerm(from: "un deux trois quatre"),
            "un deux trois quatre"
        )

        // 5 words -> rejected
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: "un deux trois quatre cinq"))
        XCTAssertFalse(ReaderDictionaryPolicy.isLookupCandidate("un deux trois quatre cinq"))

        // Exactly 60 characters -> valid
        let sixtyChars = String(repeating: "a", count: 60)
        XCTAssertEqual(ReaderDictionaryPolicy.normalizedTerm(from: sixtyChars), sixtyChars)
        XCTAssertTrue(ReaderDictionaryPolicy.isLookupCandidate(sixtyChars))

        // 61 characters -> rejected
        let sixtyOneChars = String(repeating: "a", count: 61)
        XCTAssertNil(ReaderDictionaryPolicy.normalizedTerm(from: sixtyOneChars))
        XCTAssertFalse(ReaderDictionaryPolicy.isLookupCandidate(sixtyOneChars))
    }
}
