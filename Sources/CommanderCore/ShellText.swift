import Foundation

/// Text exchanged with the user's shell: quoted names and the cd command that the panels handle themselves.
public enum ShellText {
    private static let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_@%+:,./-")

    /// Control characters would act as keys pressed in the terminal.
    public static func check(_ text: String) throws {
        guard !text.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            throw CommanderError.message("Příkaz nebo cesta obsahuje řídicí znak, který nelze poslat do terminálu.")
        }
    }

    public static func quote(_ name: String) -> String {
        // A leading dash would be read as an option.
        let text = name.hasPrefix("-") ? "./" + name : name
        if !text.isEmpty, text.unicodeScalars.allSatisfy(plain.contains) { return text }
        return "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The folder of a plain cd command. Anything the shell would have to expand or chain returns nil.
    public static func changeDirectory(_ command: String) -> String? {
        let text = command.trimmingCharacters(in: .whitespaces)
        if text == "cd" { return "~" }
        guard text.hasPrefix("cd ") else { return nil }
        var result = ""
        var quote: Character?
        var escaped = false
        for character in text.dropFirst(3).drop(while: { $0 == " " }) {
            if escaped { result.append(character); escaped = false }
            else if character == "\\", quote != "'" { escaped = true }
            else if character == quote { quote = nil }
            else if let open = quote {
                if open == "\"", "$`".contains(character) { return nil }
                result.append(character)
            } else if "'\"".contains(character) { quote = character }
            else if " ;&|<>()$`*?[]{}#!".contains(character) { return nil }
            else { result.append(character) }
        }
        return quote == nil && !escaped && !result.isEmpty ? result : nil
    }
}
