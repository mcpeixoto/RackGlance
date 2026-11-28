import Foundation

public enum SSHConfigImport {
    /// Host aliases from ~/.ssh/config text that are concrete (no * ? !), skipping "Host *" blocks; one entry per alias (a "Host a b" line yields a and b), de-duplicated, original order. Handles `Include` by ignoring it, comments, case-insensitive keywords, `Host=foo`, tabs.
    public static func hostAliases(from config: String) -> [String] {
        var result: [String] = []
        var seen: Set<String> = []
        for rawLine in config.split(omittingEmptySubsequences: true, whereSeparator: \.isNewline) {
            let line = stripComment(String(rawLine)).trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, let (keyword, rest) = splitKeyword(line), keyword.lowercased() == "host" else { continue }
            for token in tokens(rest) {
                guard !token.isEmpty, !token.contains(where: { "*?!".contains($0) }), seen.insert(token).inserted else { continue }
                result.append(token)
            }
        }
        return result
    }

    /// ssh treats `#` as a comment only at the start of a token, so `foo#bar` is a real name.
    private static func stripComment(_ line: String) -> String {
        var previous: Character = " "
        for (i, ch) in zip(line.indices, line) {
            if ch == "#" && (previous == " " || previous == "\t") { return String(line[..<i]) }
            previous = ch
        }
        return line
    }

    /// The keyword ends at whitespace or `=`; ssh allows `Host=foo`, `Host = foo` and `Host\tfoo`.
    private static func splitKeyword(_ line: String) -> (String, String)? {
        guard let end = line.firstIndex(where: { $0 == " " || $0 == "\t" || $0 == "=" }) else { return nil }
        let keyword = String(line[..<end])
        var rest = line[end...].drop(while: { $0 == " " || $0 == "\t" })
        if rest.first == "=" { rest = rest.dropFirst().drop(while: { $0 == " " || $0 == "\t" }) }
        guard !keyword.isEmpty else { return nil }
        return (keyword, String(rest))
    }

    /// Whitespace-separated, with double quotes grouping a token as ssh does.
    private static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        var quoted = false
        for ch in s {
            if ch == "\"" { quoted.toggle(); continue }
            if !quoted && (ch == " " || ch == "\t") {
                if !current.isEmpty { out.append(current); current = "" }
            } else {
                current.append(ch)
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
