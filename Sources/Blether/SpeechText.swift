import Foundation

enum SpeechText {
    /// Flatten markdown so a voice does not read asterisks and backticks aloud.
    /// A straight port of strip_markdown in claude-speaks' text_util.py; crude on purpose.
    static func stripMarkdown(_ text: String) -> String {
        var s = text
        s = replace(s, #"```[\s\S]*?```"#, with: "")
        s = replace(s, #"\[([^\]]+)\]\([^)]+\)"#, with: "$1")
        s = replace(s, #"`([^`]+)`"#, with: "$1")
        s = replace(s, #"^#{1,6}\s+"#, with: "", options: .anchorsMatchLines)
        s = replace(s, #"^\s*[-*]\s+"#, with: "", options: .anchorsMatchLines)
        s = replace(s, #"^\s*\d+\.\s+"#, with: "", options: .anchorsMatchLines)
        s = s.replacingOccurrences(of: "*", with: "")
        s = replace(s, #"\n{3,}"#, with: "\n\n")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Shortens file paths and web links so a voice does not read every folder aloud:
    /// `Sources/Blether/Speech/ReplyPlanner.swift:42` becomes "ReplyPlanner" and
    /// `https://huggingface.co/Ekam/Libra-TTS` becomes "huggingface.co". A word counts as a path
    /// only if it has a slash and ends in a file extension, or starts with `/` or `~/`, so "and/or",
    /// "24/7" and "TCP/IP" are left alone. Punctuation around the word is kept.
    static func shortenPaths(_ text: String) -> String {
        let regex = try! NSRegularExpression(pattern: #"\S*/\S*"#)
        var result = ""
        var last = text.startIndex
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let range = Range(match.range, in: text) else { continue }
            result += text[last..<range.lowerBound]
            result += shortenedWord(String(text[range]))
            last = range.upperBound
        }
        return result + text[last...]
    }

    private static func shortenedWord(_ word: String) -> String {
        let opening = word.prefix { "(\"'[<".contains($0) }
        let afterOpening = word.dropFirst(opening.count)
        let closing = String(afterOpening.reversed().prefix { ".,;:!?)\"']>".contains($0) }.reversed())
        let core = String(afterOpening.dropLast(closing.count))

        if let host = webHost(core) { return opening + host + closing }

        // A line number or range after a path: file.swift:42, file.swift:42-50, file.swift:42:7.
        let path = core.replacingOccurrences(of: #":\d+([-:]\d+)*$"#, with: "", options: .regularExpression)
        guard path.range(of: #"^[\w.@+~/-]+$"#, options: .regularExpression) != nil else { return word }
        let components = path.split(separator: "/")
        guard let file = components.last else { return word }
        let rooted = path.hasPrefix("/") || path.hasPrefix("~/")
        let hasExtension = !path.hasSuffix("/") && file.range(of: #"^(\.[A-Za-z][\w-]*|[^.].*\.[A-Za-z][A-Za-z0-9]*)$"#, options: .regularExpression) != nil
        guard rooted || hasExtension else { return word }
        let name = file.hasPrefix(".") ? Substring(file) : file.prefix { $0 != "." }
        return opening + name + closing
    }

    /// "huggingface.co" for `https://huggingface.co/Ekam/Libra-TTS`; nil when `word` is not a web link.
    private static func webHost(_ word: String) -> String? {
        guard let match = word.range(of: #"^https?://[^/?#\s]+"#, options: .regularExpression) else { return nil }
        var host = word[match].split(separator: "/").last.map(String.init) ?? ""
        if host.hasPrefix("www.") { host.removeFirst(4) }
        return host.isEmpty ? nil : host
    }

    /// Last-resort length bound before synthesis. Cuts at the last space under the limit and
    /// marks the cut with an ellipsis. Port of cap_length in claude-speaks' text_util.py.
    static func cap(_ text: String, limit: Int) -> String {
        guard text.count > limit else { return text }
        let head = String(text.prefix(limit))
        let cut = head.lastIndex(of: " ").map { String(head[..<$0]) } ?? head
        return cut + "…"
    }

    /// First non-blank line, trimmed. Some models answer the reply instead of writing the
    /// one-line quip asked for; the babble is multi-line and its first line is usually usable.
    static func firstLine(_ text: String) -> String {
        for line in text.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty { return trimmed }
        }
        return ""
    }

    private static func replace(_ text: String, _ pattern: String, with template: String, options: NSRegularExpression.Options = []) -> String {
        // Patterns are literals in this file, so a failure to compile is a programming error.
        let regex = try! NSRegularExpression(pattern: pattern, options: options)
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}
