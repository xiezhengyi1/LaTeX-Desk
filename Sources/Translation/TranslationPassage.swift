import Foundation

enum TranslationTarget: String {
    case chinese = "Simplified Chinese"
    case english = "English"

    init(source: String) {
        var latin = 0
        var han = 0
        for scalar in source.unicodeScalars {
            switch scalar.value {
            case 65...90, 97...122: latin += 1
            case 0x3400...0x9FFF, 0x20000...0x2FA1F: han += 1
            default: break
            }
        }
        self = han > 0 && han * 3 >= latin ? .english : .chinese
    }
}

struct TranslationPassage {
    let text: String
    let separator: String

    static func split(_ text: String, byteLimit: Int) -> [Self] {
        guard text.utf8.count > byteLimit else { return [Self(text: text, separator: "")] }
        var sentenceEnds = Set<String.Index>()
        text.enumerateSubstrings(in: text.startIndex..<text.endIndex, options: [.bySentences, .substringNotRequired]) {
            _, range, _, _ in _ = sentenceEnds.insert(range.upperBound)
        }

        var parts = [Self]()
        var start = text.startIndex
        while start < text.endIndex {
            var end = start
            var bytes = 0
            var paragraphEnd: String.Index?
            var sentenceEnd: String.Index?
            var wordEnd: String.Index?
            var lineBreaks = 0
            while end < text.endIndex {
                let next = text.index(after: end)
                let width = text[end..<next].utf8.count
                if end != start && bytes + width > byteLimit { break }
                let character = text[end]
                lineBreaks = character.isNewline ? lineBreaks + 1 : character.isWhitespace ? lineBreaks : 0
                if bytes >= byteLimit / 2, character.isWhitespace { wordEnd = end }
                bytes += width
                end = next
                if bytes >= byteLimit / 2 {
                    if lineBreaks >= 2 { paragraphEnd = end }
                    if sentenceEnds.contains(end) { sentenceEnd = end }
                }
            }
            let cut = end == text.endIndex ? end : paragraphEnd ?? sentenceEnd ?? wordEnd ?? end
            var contentEnd = cut
            while contentEnd > start, text[text.index(before: contentEnd)].isWhitespace {
                text.formIndex(before: &contentEnd)
            }
            var nextStart = cut
            while nextStart < text.endIndex, text[nextStart].isWhitespace { text.formIndex(after: &nextStart) }
            if contentEnd > start {
                parts.append(Self(text: String(text[start..<contentEnd]), separator: String(text[contentEnd..<nextStart])))
            }
            start = nextStart
        }
        return parts
    }
}
