import Testing
@testable import CommanderCore

struct ShellTextTests {
    @Test(arguments: [
        ("a.txt", "a.txt"), ("my file", "'my file'"), ("it's", "'it'\\''s'"), ("-rf", "./-rf"), ("$HOME", "'$HOME'"),
        ("žluť", "'žluť'"), ("a;b", "'a;b'"), ("", "''"),
    ]) func quotesNames(name: String, expected: String) {
        #expect(ShellText.quote(name) == expected)
    }

    @Test(arguments: [
        ("cd", "~"), (" cd  .. ", ".."), ("cd 'my folder'", "my folder"), ("cd my\\ folder", "my folder"), ("cd \"a b\"/c", "a b/c"),
        ("cd -", "-"), ("cd a && ls", nil), ("cd $HOME", nil), ("cd a b", nil), ("cd 'open", nil), ("cdrecord", nil), ("ls", nil),
    ] as [(String, String?)]) func recognizesPlainFolderChanges(command: String, expected: String?) {
        #expect(ShellText.changeDirectory(command) == expected)
    }

    @Test func rejectsControlCharacters() {
        #expect(throws: (any Error).self) { try ShellText.check("a\nb") }
        #expect(throws: (any Error).self) { try ShellText.check("a\u{3}") }
        #expect(throws: Never.self) { try ShellText.check("echo žluť 'a b'") }
    }
}
