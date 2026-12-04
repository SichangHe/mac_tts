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

let enTeens = ["ten", "eleven", "twelve", "thirteen", "fourteen", "fifteen", "sixteen", "seventeen", "eighteen", "nineteen"]
let enTens = ["", "", "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety"]

/// English reading of a non-negative integer (63 -> sixty-three, 1005 -> one thousand five); `digits` read one by one from 10^15 up.
func enInt(_ digits: String) -> String {
    guard digits.count < 16, let n = UInt64(digits) else { return digits.map { enDigits[Int(String($0))!] }.joined(separator: " ") }
    func below1000(_ n: Int) -> String {
        var parts: [String] = []
        if n >= 100 { parts.append(enDigits[n / 100] + " hundred") }
        let r = n % 100
        if r >= 20 { parts.append(enTens[r / 10] + (r % 10 > 0 ? "-" + enDigits[r % 10] : "")) }
        else if r >= 10 { parts.append(enTeens[r - 10]) }
        else if r > 0 || n == 0 { parts.append(enDigits[r]) }
        return parts.joined(separator: " ")
    }
    let scales = ["", " thousand", " million", " billion", " trillion"]
    var parts: [String] = [], rest = n, k = 0
    repeat {
        let g = Int(rest % 1000)
        if g > 0 || n == 0 { parts.insert(below1000(g) + scales[k], at: 0) }
        rest /= 1000; k += 1
    } while rest > 0
    return parts.joined(separator: " ")
}

/// English words of the digits `num` (commas allowed, optional fraction): "63.75" is "sixty-three point seven five".
func enWords(_ num: String) -> String {
    let parts = num.replacingOccurrences(of: ",", with: "").split(separator: ".", omittingEmptySubsequences: false)
    return enInt(String(parts[0])) + (parts.count > 1 ? " point " + parts[1].map { enDigits[Int(String($0))!] }.joined(separator: " ") : "")
}

/// Dimensions ("14x14px", "3 × 3") read "N by M unit"; a number glued to letters that are no unit ("16abc") gets a space, so the engine never reads a digit-letter blob.
/// Left alone: units, ordinals (1st), hex (0x1F), and letters followed by a digit (2026-12-01T10:00).
func splitGlued(_ text: String, _ units: [String: String]) -> String {
    let spaced = units.keys.filter { $0.count > 1 }.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|")
    let num = #"[0-9]+(?:,[0-9]{3})*(?:\.[0-9]+)?"#
    let t = sub(#"(?<![A-Za-z0-9_.:/])("# + num + #")[ ]?[x×X][ ]?("# + num + #")(?:[ ]?("# + (spaced.isEmpty ? "(?!)" : spaced) + #"))?(?![A-Za-z0-9_])"#, text) { m in
        if m.g(0).hasPrefix("0x") { return m.g(0) }
        let unit = m.g(3)
        return enWords(m.g(1)) + " by " + enWords(m.g(2)) + (unit.isEmpty ? "" : " " + String((units[unit] ?? "").split(separator: "|").last ?? ""))
    }
    return sub(#"(?<![A-Za-z0-9_.:/])([0-9]+(?:[.,][0-9]+)*)([A-Za-z]+)(?![A-Za-z0-9_])"#, t) { m in
        let n = m.g(1), letters = m.g(2)
        if units[letters] != nil || ["st", "nd", "rd", "th"].contains(letters.lowercased()) || (n == "0" && "xX".contains(letters.first!)) { return m.g(0) }
        return n + " " + letters
    }
}

/// Numbers written as digits, spelled out: Chinese reading next to Chinese text, else English words for decimals, percents and numbers with a `[clean.units]` unit.
/// A number inside a version, IP, time or identifier is left alone; so is plain integer.
/// A one-letter unit (`s`, `x`) must touch the number; `1990s` and `the 80s` are not seconds.
func spellNumbers(_ raw: String, _ units: [String: String]) -> String {
    let text = splitGlued(raw, units)
    func alt(_ keys: [String]) -> String { keys.sorted { $0.count != $1.count ? $0.count > $1.count : $0 < $1 }.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") }
    let spaced = alt(units.keys.filter { $0.count > 1 }), glued = alt(units.keys.filter { $0.count == 1 })
    let number = #"(?<![A-Za-z0-9_.:/])([-−]?)([0-9]{1,3}(?:,[0-9]{3})+|[0-9]+)(?:\.([0-9]+))?(?:(%)|[ ]?("# + (spaced.isEmpty ? "(?!)" : spaced) + #")|("# + (glued.isEmpty ? "(?!)" : glued) + #"))?(?![A-Za-z0-9_%]|[.:][0-9])"#
    return sub(number, text) { m in
        let sign = m.g(1), whole = m.g(2), frac = m.g(3), pct = m.g(4), unit = m.g(5) + m.g(6)
        let trim = CharacterSet.whitespacesAndNewlines
        let before = m.before.trimmingCharacters(in: trim).last, after = m.after.trimmingCharacters(in: trim).first
        let wholeDigits = whole.replacingOccurrences(of: ",", with: "")
        func zh(_ s: String) -> String { String(s.map { zhDigits[Int(String($0))!] }) }
        let chinese = isCJK(before) || isCJK(after)
        if !unit.isEmpty && (chinese || (unit == "s" && frac.isEmpty && wholeDigits.count >= 4) || (unit == "s" && m.before.trimmingCharacters(in: trim).range(of: #"\bthe$"#, options: .regularExpression) != nil)) { return m.g(0) }
        if chinese {
            let body: String
            if wholeDigits.count > 16 { body = zh(wholeDigits) }
            else if after == "年" && frac.isEmpty && whole.count == 4 { body = zh(whole) }
            else { body = zhInt(UInt64(wholeDigits)!) + (frac.isEmpty ? "" : "点" + zh(frac)) }
            return (sign.isEmpty ? "" : "负") + (pct.isEmpty ? body : "百分之" + body)
        }
        if frac.isEmpty && pct.isEmpty && unit.isEmpty { return m.g(0) }
        let body = enInt(wholeDigits) + (frac.isEmpty ? "" : " point " + frac.map { enDigits[Int(String($0))!] }.joined(separator: " "))
        let forms = (units[unit] ?? "").split(separator: "|", omittingEmptySubsequences: false)
        let words = !pct.isEmpty ? "percent" : unit.isEmpty ? "" : String(wholeDigits == "1" && frac.isEmpty ? forms.first! : forms.last!)
        return (sign.isEmpty ? "" : "minus ") + body + (words.isEmpty ? "" : " " + words)
    }
}

/// Config-dropped characters removed, config spaces and bullets to spaces, fullwidth digits and letters to ASCII.
func mapChars(_ text: String, _ cfg: CleanConfig) -> String {
    let drop = Set(cfg.drop.unicodeScalars), blank = Set(cfg.space.unicodeScalars)
    var out = ""
    for u in text.unicodeScalars {
        if drop.contains(u) { continue }
        if blank.contains(u) { out += " "; continue }
        switch u.value {
        case 0xff10...0xff19, 0xff21...0xff3a, 0xff41...0xff5a: out.unicodeScalars.append(Unicode.Scalar(u.value - 0xfee0)!)
        case 0xff05: out += "%"
        case 0xff0e: out += "."
        case 0x2010, 0x2011, 0x2012: out += "-"
        default: out.unicodeScalars.append(u)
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
func stripQuotes(_ text: String, _ cfg: CleanConfig) -> String {
    let quotes = NSRegularExpression.escapedPattern(for: cfg.quotes)
    var t = sub(#"(?<=[A-Za-z])['’](?=[A-Za-z])"#, text, "\u{0}")
    if !cfg.quotes.isEmpty { t = sub("[\(quotes)]", t, "") }
    t = sub(#"\s+"#, t.replacingOccurrences(of: "\u{0}", with: "'"), " ")
    return t.trimmingCharacters(in: .whitespacesAndNewlines)
}

/// An ellipsis: `…`, `⋯`, or dots that are not part of a word, number, or path; also `...` after a letter,
/// `..` after a letter or digit before a space or the end, and `...` after a digit before a space or the end ("3... 2... 1...").
let ellipsisMark = #"(?:[…⋯]|(?<![\w./\\])\.{2,}(?![\w./\\])|(?<=[A-Za-z])\.{3,}|(?<=[A-Za-z0-9])\.{2}(?=\s|$)|(?<=[0-9])\.{3,}(?=\s|$))"#

/// `template` with `$1` replaced by group 1 of the match, `$$` by a dollar sign.
func expand(_ template: String, _ m: Hit) -> String {
    var out = "", it = template.makeIterator()
    while let c = it.next() {
        guard c == "$" else { out.append(c); continue }
        guard let d = it.next() else { out.append(c); break }
        if d == "$" { out.append("$") }
        else if d.isASCII, let n = d.wholeNumberValue, n < m.m.numberOfRanges { out += m.g(n) }
        else { out.append(c); out.append(d) }
    }
    return out
}

/// The text to speak for `text`; same rules, same order as `clean` in the server's `speech_clean.py`.
func clean(_ text: String, _ cfg: CleanConfig = currentConfig()) -> String {
    var t = text
    for r in cfg.replace {
        if r.regex { t = sub(r.find, t) { expand(r.with, $0) } } else { t = t.replacingOccurrences(of: r.find, with: r.with) }
    }
    t = mapChars(t, cfg)
    t = sub(#"(?<=[0-9])\s*[–‒]\s*(?=[0-9])"#, t, cfg.range)
    t = sub("(?<=[\(han)])\\s*[—–―]+\\s*|\\s*[—–―]+\\s*(?=[\(han)])", t, cfg.dashHan)
    t = sub(#"\s*[—–―]+\s*"#, t, cfg.dash)
    // An ellipsis next to other punctuation is dropped: "Really…?" is "Really?".
    t = sub("\\s*\(ellipsisMark)+(?![.…⋯])\\s*(?=[.,!?;:，。！？；：、])", t, "")
    t = sub("(?<=[.,!?;:，。！？；：、])\\s*\(ellipsisMark)+", t, "")
    t = sub("(?<=[\(han)])\\s*(?:[…⋯]|\\.{2,}|。{2,})+", t, cfg.ellipsisHan)
    // At the end of the text (closing quotes and brackets may follow): split those off, rewrite the ellipsis, put them back.
    let closers = cfg.quotes + ")]）】"
    var tail = ""
    while let ch = t.last, ch.isWhitespace || closers.contains(ch) { tail = String(ch) + tail; t.removeLast() }
    t = sub("\\s*\(ellipsisMark)+$", t, cfg.ellipsisEnd) + tail
    t = sub("\\s*\(ellipsisMark)+\\s*", t, cfg.ellipsis)
    for (symbol, word) in cfg.symbols {
        t = sub("\\s*" + NSRegularExpression.escapedPattern(for: symbol) + "\\s*", t, word)
    }
    return stripQuotes(spellNumbers(spellSlashes(t), cfg.units), cfg)
}
