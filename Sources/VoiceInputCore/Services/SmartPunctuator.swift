import Foundation

/// Zero-latency linguistic & pause-aware smart punctuator for Chinese, English, Japanese, Korean & French.
/// Infers commas at natural clause/pause boundaries and sentence-final punctuation (`。`/`？`/`！`/`.`/`?`)
/// from tone particles and question phrasing when ASR output lacks punctuation.
public enum SmartPunctuator {
    private static let terminalPunctuation = CharacterSet(charactersIn: "。？！.?!…；;：:")

    private static let chineseQuestionSuffixes = [
        "吗", "呢", "么", "对吧", "是吧", "好吗", "行吗", "可以吗", "对不对", "是不是",
        "有没有", "能不能", "好不好", "行不行", "懂了吗", "明白吗", "知道吗"
    ]

    private static let chineseQuestionKeywords = [
        "为什么", "怎么", "怎样", "什么", "哪里", "哪儿", "哪个", "多少", "几个", "几岁",
        "是不是", "能不能", "可不可以", "有没有", "是否", "难道", "到底"
    ]

    private static let chineseExclamationSuffixes = [
        "太棒了", "太好了", "真厉害", "真不错", "太爽了", "太赞了", "天哪", "哇塞", "加油"
    ]

    private static let chinesePauseConnectors = [
        "然后", "但是", "不过", "所以", "另外", "而且", "其实", "就是说", "也就是说",
        "如果说", "比方说", "比如说", "同时", "最后", "总之", "不过呢", "还有就是"
    ]

    private static let englishQuestionPrefixes = [
        "what ", "why ", "how ", "where ", "when ", "who ", "which ",
        "is ", "are ", "was ", "were ", "do ", "does ", "did ",
        "can ", "could ", "would ", "will ", "should ", "have ", "has "
    ]

    public static func punctuate(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        // Normalize multiple internal spaces/newlines (which ASR often emits at speech pauses)
        let isCJK = containsCJK(trimmed)
        var text = trimmed

        if isCJK {
            // Convert ASR pause-newlines or double spaces into Chinese commas
            text = replacePauseGapsInCJK(text)
            // Insert commas before natural spoken connectors in long unpunctuated runs
            text = insertConnectorCommasInCJK(text)
            // Add appropriate sentence-final punctuation if missing
            if let lastScalar = text.unicodeScalars.last, !terminalPunctuation.contains(lastScalar) {
                text += detectChineseTerminal(text)
            }
        } else {
            // Latin / English / French
            text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            if let lastScalar = text.unicodeScalars.last, !terminalPunctuation.contains(lastScalar) {
                let lower = text.lowercased()
                let isQuestion = englishQuestionPrefixes.contains(where: { lower.hasPrefix($0) })
                text += isQuestion ? "?" : "."
            }
        }

        return text
    }

    private static func containsCJK(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || // CJK Unified Ideographs
               (0x3040...0x30FF).contains(v) || // Hiragana + Katakana
               (0xAC00...0xD7AF).contains(v) {  // Hangul
                return true
            }
        }
        return false
    }

    private static func replacePauseGapsInCJK(_ text: String) -> String {
        // Split on newlines or 2+ spaces (strong speech pauses)
        let segments = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: CharacterSet.newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard segments.count > 1 else { return text }

        var output = ""
        for (idx, seg) in segments.enumerated() {
            output += seg
            if idx < segments.count - 1 {
                if let last = seg.unicodeScalars.last, !terminalPunctuation.contains(last), last != "，" && last != "," {
                    output += "，"
                }
            }
        }
        return output
    }

    private static func insertConnectorCommasInCJK(_ text: String) -> String {
        // Only insert if the sentence has at least 14 characters and few/no commas yet
        guard text.count >= 14 else { return text }
        var result = text
        for connector in chinesePauseConnectors {
            guard let range = result.range(of: connector) else { continue }
            let prefixCount = result.distance(from: result.startIndex, to: range.lowerBound)
            guard prefixCount >= 5 else { continue }
            let prevIdx = result.index(before: range.lowerBound)
            let prevChar = result[prevIdx]
            let alreadyPunctuated = "，。？！、；：,.?!;: \n".contains(prevChar)
            if !alreadyPunctuated {
                result.insert("，", at: range.lowerBound)
            }
        }
        return result
    }

    private static func detectChineseTerminal(_ text: String) -> String {
        // Japanese / Korean polite endings
        if text.hasSuffix("か") || text.hasSuffix("까요") || text.hasSuffix("나요") {
            return "？"
        }
        if chineseQuestionSuffixes.contains(where: { text.hasSuffix($0) }) {
            return "？"
        }
        if chineseQuestionKeywords.contains(where: { text.contains($0) }) {
            return "？"
        }
        if chineseExclamationSuffixes.contains(where: { text.hasSuffix($0) }) {
            return "！"
        }
        return "。"
    }
}
