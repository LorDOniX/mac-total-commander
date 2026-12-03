import Foundation
import Testing
@testable import CommanderCore

struct FileNamePatternTests {
    @Test func masksMatchUnicodeAlternativesAndLiteralCharacters() throws {
        let documents = try FileNamePattern("*.txt; *.md")
        #expect(documents.matches("ČESKÝ.TXT"))
        #expect(documents.matches("notes.md"))
        #expect(!documents.matches("notes.md.zip"))
        #expect(!documents.matches("image.png"))
        #expect(try FileNamePattern("Žlu?oučký.*").matches("žluťoučký.txt".decomposedStringWithCanonicalMapping))
        #expect(try FileNamePattern("[a]+(1).txt").matches("[a]+(1).txt"))
        #expect(try !FileNamePattern("[a]+(1).txt").matches("aaaa1.txt"))
        #expect(try FileNamePattern("*.*").matches("README"))
        #expect(try FileNamePattern("*").matches("a\nb.txt"))
        #expect(throws: (any Error).self) { try FileNamePattern(" ; ") }
    }
}
