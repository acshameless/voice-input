using System.Text.RegularExpressions;

namespace VoiceInput.Services;

/// <summary>
/// Zero-latency linguistic & pause-aware smart punctuator for ZH/EN/JA/KO/FR.
/// Infers commas at natural pause connectors and terminal punctuation (。？！.?) from tone.
/// </summary>
public static class SmartPunctuator
{
    private const string TerminalChars = "。？！.?!…；;：:";

    private static readonly string[] ZhQuestionSuffixes =
    {
        "吗", "呢", "么", "对吧", "是吧", "好吗", "行吗", "可以吗", "对不对", "是不是",
        "有没有", "能不能", "好不好", "行不行", "懂了吗", "明白吗", "知道吗"
    };

    private static readonly string[] ZhQuestionKeywords =
    {
        "为什么", "怎么", "怎样", "什么", "哪里", "哪儿", "哪个", "多少", "几个",
        "是不是", "能不能", "可不可以", "有没有", "是否", "难道", "到底"
    };

    private static readonly string[] ZhExclamationSuffixes =
    {
        "太棒了", "太好了", "真厉害", "真不错", "太爽了", "太赞了", "天哪", "哇塞", "加油"
    };

    private static readonly string[] ZhPauseConnectors =
    {
        "然后", "但是", "不过", "所以", "另外", "而且", "其实", "就是说", "也就是说",
        "如果说", "比方说", "比如说", "同时", "最后", "总之", "还有就是"
    };

    private static readonly string[] EnQuestionPrefixes =
    {
        "what ", "why ", "how ", "where ", "when ", "who ", "which ",
        "is ", "are ", "was ", "were ", "do ", "does ", "did ",
        "can ", "could ", "would ", "will ", "should ", "have ", "has "
    };

    public static string Punctuate(string raw)
    {
        var text = raw.Trim();
        if (string.IsNullOrEmpty(text)) return "";

        if (ContainsCjk(text))
        {
            var lines = text.Replace("\r\n", "\n")
                .Split('\n', StringSplitOptions.RemoveEmptyEntries)
                .Select(s => s.Trim())
                .Where(s => s.Length > 0)
                .ToArray();
            if (lines.Length > 1)
            {
                text = string.Join("，", lines.Select((l, i) =>
                    i < lines.Length - 1 && (TerminalChars.Contains(l[^1]) || l[^1] == '，') ? l : l));
            }

            if (text.Length >= 14)
            {
                foreach (var conn in ZhPauseConnectors)
                {
                    int idx = text.IndexOf(conn, StringComparison.Ordinal);
                    if (idx >= 5 && !"，。？！、；：,.?!;: \n".Contains(text[idx - 1]))
                    {
                        text = text.Insert(idx, "，");
                    }
                }
            }

            if (!TerminalChars.Contains(text[^1]))
            {
                if (text.EndsWith("か") || text.EndsWith("까요") || text.EndsWith("나요") ||
                    ZhQuestionSuffixes.Any(text.EndsWith) || ZhQuestionKeywords.Any(text.Contains))
                    text += "？";
                else if (ZhExclamationSuffixes.Any(text.EndsWith))
                    text += "！";
                else
                    text += "。";
            }
        }
        else
        {
            text = Regex.Replace(text, "\\s+", " ");
            if (!TerminalChars.Contains(text[^1]))
            {
                var lower = text.ToLowerInvariant();
                text += EnQuestionPrefixes.Any(lower.StartsWith) ? "?" : ".";
            }
        }
        return text;
    }

    private static bool ContainsCjk(string s) => s.Any(c =>
        (c >= 0x4E00 && c <= 0x9FFF) ||
        (c >= 0x3040 && c <= 0x30FF) ||
        (c >= 0xAC00 && c <= 0xD7AF));
}
