import Foundation

// The text-cleanup config: `config.default.toml` (embedded as `defaultConfigTOML`, see scripts/gen-default) overlaid with
// the user's `~/.config/wtts/config.toml` (or `$WTTS_CONFIG`). The server's `speech_clean.py` reads the same files.
// 🧑 "Mac TTS should share some sort of. Dot file config file with AMH in some way to configure how to pre process. The. Text before sending them to the TTS model."

struct TOMLError: Error { let message: String }

/// Parsed TOML: `tables["a.b"]` for `[a.b]` (root keys under ""), `arrays["a.b"]` for each `[[a.b]]`.
struct TOMLDoc {
    var tables: [String: [String: Any]] = [:]
    var arrays: [String: [[String: Any]]] = [:]
}

/// The TOML subset config.toml uses: comments, `[table]`, `[[array of tables]]`, and `key = value` on one line with
/// a basic string (escapes `\" \\ \n \t \r \uXXXX \UXXXXXXXX`), a literal `'string'`, a boolean, or an integer.
func parseTOML(_ text: String) throws -> TOMLDoc {
    var doc = TOMLDoc()
    var cur = (name: "", array: false)
    for (n, raw) in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isNewline }).enumerated() {
        let line = Array(raw.trimmingCharacters(in: .whitespaces))
        func bad(_ m: String) -> TOMLError { TOMLError(message: "line \(n + 1): \(m)") }
        if line.isEmpty || line[0] == "#" { continue }
        if line[0] == "[" {
            let isArray = line.count > 1 && line[1] == "["
            let close = isArray ? "]]" : "]"
            let body = String(line.dropFirst(isArray ? 2 : 1))
            guard let r = body.range(of: close) else { throw bad("unclosed table header") }
            let rest = body[r.upperBound...].trimmingCharacters(in: .whitespaces)
            guard rest.isEmpty || rest.hasPrefix("#") else { throw bad("text after table header") }
            let name = body[..<r.lowerBound].replacingOccurrences(of: " ", with: "")
            guard !name.isEmpty else { throw bad("empty table name") }
            cur = (name, isArray)
            if isArray { doc.arrays[name, default: []].append([:]) } else { doc.tables[name, default: [:]] = doc.tables[name] ?? [:] }
            continue
        }
        var i = 0
        func skipSpaces() { while i < line.count, line[i] == " " || line[i] == "\t" { i += 1 } }
        func string() throws -> String {
            let q = line[i]
            i += 1
            var s = ""
            while i < line.count {
                let c = line[i]
                if c == q { i += 1; return s }
                if q == "\"" && c == "\\" {
                    i += 1
                    guard i < line.count else { break }
                    switch line[i] {
                    case "n": s += "\n"
                    case "t": s += "\t"
                    case "r": s += "\r"
                    case "\\": s += "\\"
                    case "\"": s += "\""
                    case "u", "U":
                        let len = line[i] == "u" ? 4 : 8
                        guard i + len < line.count,
                              let v = UInt32(String(line[(i + 1)...(i + len)]), radix: 16),
                              let u = Unicode.Scalar(v) else { throw bad("bad \\u escape") }
                        s.unicodeScalars.append(u)
                        i += len
                    default: throw bad("unknown escape \\\(line[i])")
                    }
                    i += 1
                    continue
                }
                s.append(c)
                i += 1
            }
            throw bad("unclosed string")
        }
        var key = ""
        if line[0] == "\"" || line[0] == "'" { key = try string() } else {
            while i < line.count, line[i] != "=", line[i] != " ", line[i] != "\t" { key.append(line[i]); i += 1 }
        }
        skipSpaces()
        guard !key.isEmpty, i < line.count, line[i] == "=" else { throw bad("expected key = value") }
        i += 1
        skipSpaces()
        guard i < line.count else { throw bad("missing value") }
        let value: Any
        if line[i] == "\"" || line[i] == "'" { value = try string() } else {
            var tok = ""
            while i < line.count, line[i] != "#", line[i] != " ", line[i] != "\t" { tok.append(line[i]); i += 1 }
            if tok == "true" { value = true } else if tok == "false" { value = false } else if let v = Int(tok) { value = v }
            else { throw bad("unsupported value \(tok)") }
        }
        skipSpaces()
        guard i == line.count || line[i] == "#" else { throw bad("text after value") }
        if cur.array { doc.arrays[cur.name]![doc.arrays[cur.name]!.count - 1][key] = value }
        else { doc.tables[cur.name, default: [:]][key] = value }
    }
    return doc
}

struct CleanConfig {
    var drop = "", space = "", quotes = ""
    /// Silence in milliseconds after a sentence ending in a question mark, and after a paragraph or bullet (`[pauses]`).
    var questionMs = 1500, paragraphMs = 800
    var dash = ", ", dashHan = "，", range = " to ", ellipsis = ", ", ellipsisEnd = ".", ellipsisHan = "。"
    /// Symbol and its replacement, longest symbol first.
    var symbols: [(String, String)] = []
    /// Unit written after a number and its words, `singular|plural` when they differ (`[clean.units]`).
    var units: [String: String] = [:]
    var replace: [(regex: Bool, find: String, with: String)] = []
}

func warn(_ msg: String) { FileHandle.standardError.write(Data("wtts: \(msg)\n".utf8)) }

/// The default config overlaid with each of `docs`.
func buildConfig(_ docs: [TOMLDoc]) -> CleanConfig {
    var c = CleanConfig()
    var symbols: [String: String] = [:]
    for doc in docs {
        let t = doc.tables["clean"] ?? [:]
        func str(_ k: String, _ set: (String) -> Void) { if let v = t[k] as? String { set(v) } }
        str("drop") { c.drop = $0 }
        str("space") { c.space = $0 }
        str("quotes") { c.quotes = $0 }
        str("dash") { c.dash = $0 }
        str("dash_han") { c.dashHan = $0 }
        str("range") { c.range = $0 }
        str("ellipsis") { c.ellipsis = $0 }
        str("ellipsis_end") { c.ellipsisEnd = $0 }
        str("ellipsis_han") { c.ellipsisHan = $0 }
        let p = doc.tables["pauses"] ?? [:]
        if let v = p["question_ms"] as? Int, v >= 0 { c.questionMs = v }
        if let v = p["paragraph_ms"] as? Int, v >= 0 { c.paragraphMs = v }
        for (k, v) in doc.tables["clean.symbols"] ?? [:] { if let w = v as? String { symbols[k] = w } }
        for (k, v) in doc.tables["clean.units"] ?? [:] { if let w = v as? String { c.units[k] = w } }
        for r in doc.arrays["clean.replace"] ?? [] {
            guard let with = r["with"] as? String else { warn("config: [[clean.replace]] needs `with`; skipped"); continue }
            if let f = r["literal"] as? String { c.replace.append((false, f, with)) }
            else if let f = r["regex"] as? String {
                if (try? NSRegularExpression(pattern: f)) == nil { warn("config: bad regex \(f.debugDescription); skipped"); continue }
                c.replace.append((true, f, with))
            } else { warn("config: [[clean.replace]] needs `literal` or `regex`; skipped") }
        }
    }
    c.symbols = symbols.sorted { $0.key.count != $1.key.count ? $0.key.count > $1.key.count : $0.key < $1.key }.map { ($0.key, $0.value) }
    return c
}

/// Marks the end of a paragraph or bullet at the end of a text: callers (nvim_zulip, the server's relay) append it to the last chunk of each block,
/// since a `--lines` line cannot hold a newline. U+2029 PARAGRAPH SEPARATOR.
let paragraphMark: Character = "\u{2029}"

/// `text` without trailing paragraph marks (and spaces around them), and whether there were any.
func splitParagraphMark(_ text: String) -> (text: String, paragraph: Bool) {
    var t = Substring(text), found = false
    while let last = t.last, last == paragraphMark || last.isWhitespace {
        if last == paragraphMark { found = true }
        t = t.dropLast()
    }
    return (found ? String(t) : text, found)
}

/// Whether the sentence `text` ends with a question mark (closing brackets and quotes may follow).
func endsWithQuestion(_ text: String) -> Bool {
    let t = text.trimmingCharacters(in: CharacterSet(charactersIn: ")]）】\"'”’」』»›").union(.whitespacesAndNewlines))
    return t.hasSuffix("?") || t.hasSuffix("？")
}

func configPath() -> String {
    ProcessInfo.processInfo.environment["WTTS_CONFIG"].flatMap { $0.isEmpty ? nil : $0 }
        ?? NSHomeDirectory() + "/.config/wtts/config.toml"
}

nonisolated(unsafe) private var configCache: (key: String, config: CleanConfig)?

/// The config in effect now; re-read whenever the user file's modification time changes, so edits apply to the next call.
func currentConfig() -> CleanConfig {
    let path = configPath()
    let mtime = (try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date)?.timeIntervalSince1970
    let key = path + "@" + (mtime.map { String($0) } ?? "none")
    if let c = configCache, c.key == key { return c.config }
    var docs = [try! parseTOML(defaultConfigTOML)]
    if mtime != nil {
        do { docs.append(try parseTOML(String(contentsOfFile: path, encoding: .utf8))) }
        catch { warn("\(path): \(error); using the default cleanup rules") }
    }
    let config = buildConfig(docs)
    configCache = (key, config)
    return config
}
