import Foundation

// Port of the server's `speech_clean.py` and `spoken_numbers.py` (agent_managers/zulip-voice), which define the rules.
// 🧑 "We should have Mac TTS share some code with current AMH. A pre-processing about numbers, perhaps slash and backslash. And things like Unicode punctuation. Because the current model produces glitchy sounds when it sees. Unicode, punctuations"
// `tests/clean-vectors.json` in this repo is the source of truth for the behavior; `scripts/clean-test` runs it.

/// A regex match with its capture groups and the text around it.
struct Hit {
    let ns: NSString, m: NSTextCheckingResult
    func g(_ i: Int) -> String {
        let r = m.range(at: i)
        return r.location == NSNotFound ? "" : ns.substring(with: r)
    }
    var before: String { ns.substring(to: m.range.location) }
    var after: String { ns.substring(from: m.range.location + m.range.length) }
}

/// `text` with every match of `pattern` replaced by `f(hit)`.
func sub(_ pattern: String, _ text: String, _ f: (Hit) -> String) -> String {
    let re = try! NSRegularExpression(pattern: pattern)
    let ns = text as NSString
    var out = "", at = 0
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        out += ns.substring(with: NSRange(location: at, length: m.range.location - at)) + f(Hit(ns: ns, m: m))
        at = m.range.location + m.range.length
    }
    return out + ns.substring(from: at)
}

func sub(_ pattern: String, _ text: String, _ replacement: String) -> String {
    sub(pattern, text) { _ in replacement }
}

let han = #"\x{3400}-\x{4dbf}\x{4e00}-\x{9fff}\x{f900}-\x{faff}"#
let zhDigits = Array("零一二三四五六七八九"), enDigits = ["zero", "one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]

func isCJK(_ c: Character?) -> Bool {
    guard let v = c?.unicodeScalars.first?.value else { return false }
    return (0x3400...0x4dbf).contains(v) || (0x4e00...0x9fff).contains(v) || (0xf900...0xfaff).contains(v)
        || (0x3000...0x303f).contains(v) || (0xff00...0xffef).contains(v)
}

/// Chinese reading of a non-negative integer below 10^16 (12 -> 十二, 105 -> 一百零五, 20000 -> 两万).
func zhInt(_ n0: UInt64) -> String {
    if n0 == 0 { return "零" }
    let units = ["", "十", "百", "千"], big = ["", "万", "亿", "万亿"], pow10 = [1, 10, 100, 1000]
    var n = n0, groups: [Int] = []
    while n > 0 { groups.append(Int(n % 10000)); n /= 10000 }
    var out = "", needZero = false
    for gi in stride(from: groups.count - 1, through: 0, by: -1) {
        let g = groups[gi]
        if g == 0 { needZero = !out.isEmpty; continue }
        var part = "", zero = false
        for ui in stride(from: 3, through: 0, by: -1) {
            let d = g / pow10[ui] % 10
            if d == 0 { zero = !part.isEmpty } else {
                part += (zero ? "零" : "") + String(zhDigits[d]) + units[ui]
                zero = false
            }
        }
        if !out.isEmpty && (needZero || g < 1000) { out += "零" }
        out += part + big[gi]
        needZero = false
    }
    if out.hasPrefix("一十") { out.removeFirst() }
    if out.hasPrefix("二"), let next = out.dropFirst().first, "百千万亿".contains(next) { out = "两" + String(out.dropFirst()) }
    return out
}

/// Numbers written as digits, spelled out: Chinese reading next to Chinese text, else English words for decimals and percents.
func spellNumbers(_ text: String) -> String {
    let number = #"(?<![A-Za-z0-9_.:/])([-−]?)([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.([0-9]+))?(%?)(?![A-Za-z0-9_%]|[.:][0-9])"#
    return sub(number, text) { m in
        let sign = m.g(1), whole = m.g(2), frac = m.g(3), pct = m.g(4)
        let trim = CharacterSet.whitespacesAndNewlines
        let before = m.before.trimmingCharacters(in: trim).last, after = m.after.trimmingCharacters(in: trim).first
        let wholeDigits = whole.replacingOccurrences(of: ",", with: "")
        func zh(_ s: String) -> String { String(s.map { zhDigits[Int(String($0))!] }) }
        if isCJK(before) || isCJK(after) {
            let body: String
            if wholeDigits.count > 16 { body = zh(wholeDigits) }
            else if after == "年" && frac.isEmpty && whole.count == 4 { body = zh(whole) }
            else { body = zhInt(UInt64(wholeDigits)!) + (frac.isEmpty ? "" : "点" + zh(frac)) }
            return (sign.isEmpty ? "" : "负") + (pct.isEmpty ? body : "百分之" + body)
        }
        if frac.isEmpty && pct.isEmpty { return m.g(0) }
        let body = whole + (frac.isEmpty ? "" : " point " + frac.map { enDigits[Int(String($0))!] }.joined(separator: " "))
        return (sign.isEmpty ? "" : "minus ") + body + (pct.isEmpty ? "" : " percent")
    }
}

/// Invisible characters dropped, Unicode spaces and bullets to spaces, fullwidth digits and letters to ASCII.
func mapChars(_ text: String) -> String {
    let blank = Set("•‣◦▪▫●○■□★☆✓✔✗✘·《》〈〉【】〔〕".unicodeScalars)
    var out = ""
    for u in text.unicodeScalars {
        switch u.value {
        case 0x200b, 0x200c, 0x200d, 0x2060, 0xfeff, 0xad: break
        case 0xa0, 0x2000...0x200a, 0x202f, 0x205f, 0x3000: out += " "
        case 0xff10...0xff19, 0xff21...0xff3a, 0xff41...0xff5a: out.unicodeScalars.append(Unicode.Scalar(u.value - 0xfee0)!)
        case 0xff05: out += "%"
        case 0xff0e: out += "."
        case 0x2010, 0x2011, 0x2012: out += "-"
        default: if blank.contains(u) { out += " " } else { out.unicodeScalars.append(u) }
        }
    }
    return out
}

/// `/` and `\` read aloud inside words and paths, with URL schemes dropped and path dots read as `dot`.
func spellSlashes(_ text: String) -> String {
    let dot = #"(?<![0-9])\.(?=[A-Za-z0-9_/\\.])|(?<=[0-9])\.(?=[A-Za-z_/\\])"#
    var t = sub("(?<=[\(han)])/(?=[\(han)])", text, "、")
    t = sub(#"\s[/\\]\s"#, t, ", ")
    return sub(#"\S*[/\\]\S*"#, t) { m in
        var p = sub(#"^[A-Za-z][A-Za-z0-9+.-]*://"#, m.g(0), "")
        p = sub(dot, p, " dot ")
        return p.replacingOccurrences(of: "/", with: " slash ").replacingOccurrences(of: "\\", with: " backslash ")
    }
}

/// Quotation marks dropped (they become noise or a long pause in Kokoro), apostrophes inside words kept, whitespace collapsed.
func stripQuotes(_ text: String) -> String {
    let quotes = NSRegularExpression.escapedPattern(for: "\"“”„‟‘’‚‛'`´«»‹›「」『』﹁﹂＂＇〝〞〟")
    var t = sub(#"(?<=[A-Za-z])['’](?=[A-Za-z])"#, text, "\u{0}")
    t = sub("[\(quotes)]", t, "")
    t = sub(#"\s+"#, t.replacingOccurrences(of: "\u{0}", with: "'"), " ")
    return t.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The text to speak for `text`; same rules, same order as `clean` in the server's `speech_clean.py`.
func clean(_ text: String) -> String {
    var t = mapChars(text)
    t = sub(#"(?<=[0-9])\s*[–‒]\s*(?=[0-9])"#, t, " to ")
    t = sub("(?<=[\(han)])\\s*[—–―]+\\s*|\\s*[—–―]+\\s*(?=[\(han)])", t, "，")
    t = sub(#"\s*[—–―]+\s*"#, t, ", ")
    t = sub("(?<=[\(han)])\\s*[…⋯]+", t, "。")
    t = sub(#"(?:[…⋯]|(?<![\w./\\])\.{2,}(?![\w./\\])|(?<=[A-Za-z])\.{3,})+\s*$"#, t, ".")
    t = sub(#"\s*(?:[…⋯]|(?<![\w./\\])\.{2,}(?![\w./\\])|(?<=[A-Za-z])\.{3,})+\s*"#, t, ", ")
    t = sub(#"\s*(?:[→⇒➜➔➡⟶⟹]|->|=>)\s*"#, t, " to ")
    t = sub(#"\s*[←⇐⟵]\s*"#, t, " from ")
    t = sub(#"\s*[↔⇔]\s*"#, t, " and ")
    return stripQuotes(spellNumbers(spellSlashes(t)))
}
