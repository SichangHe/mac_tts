import Foundation

// Runs `Sources/wtts/Clean.swift` over the shared vectors; prints only failures.
// usage: clean-test VECTORS.json [CONFIG.toml]: with CONFIG, that file is overlaid on the defaults (default config only otherwise).
// Also checks that `currentConfig()` follows `$WTTS_CONFIG` and picks up edits to the file.
struct Vectors: Decodable {
    struct Case: Decodable { let `in`: String; let out: String }
    let cases: [Case]
}
func load(_ path: String) -> CleanConfig {
    var docs = [try! parseTOML(defaultConfigTOML)]
    if CommandLine.arguments.count > 2 { docs.append(try! parseTOML(String(contentsOfFile: CommandLine.arguments[2], encoding: .utf8))) }
    return buildConfig(docs)
}
let cfg = load(CommandLine.arguments[1])
let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var failed = false
func check(_ got: String, _ want: String, _ label: String) {
    if got != want { print("\(label.debugDescription): got \(got.debugDescription), want \(want.debugDescription)"); failed = true }
}
for c in vectors.cases { check(clean(c.in, cfg), c.out, c.in) }

struct PauseCase: Decodable { let `in`: String; let text: String; let paragraph: Bool; let question: Bool }
struct PauseVectors: Decodable { let cases: [PauseCase] }
if CommandLine.arguments.count == 2 {
    let file = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent().appendingPathComponent("pause-vectors.json")
    for c in try JSONDecoder().decode(PauseVectors.self, from: Data(contentsOf: file)).cases {
        let (text, paragraph) = splitParagraphMark(c.in)
        check(text, c.text, "pause text of " + c.in)
        check(String(paragraph), String(c.paragraph), "pause paragraph of " + c.in)
        check(String(endsWithQuestion(c.text)), String(c.question), "pause question of " + c.in)
    }
}
check("\(cfg.questionMs)/\(cfg.paragraphMs)", CommandLine.arguments.count == 2 ? "1500/800" : "700/0", "pause defaults and overlay")

if CommandLine.arguments.count == 2 {
    let path = NSTemporaryDirectory() + "wtts-reload-\(getpid()).toml"
    defer { try? FileManager.default.removeItem(atPath: path) }
    setenv("WTTS_CONFIG", path, 1)
    check(clean("Wait... what"), "Wait, what", "reload: no file")
    func write(_ text: String, _ age: Double) {
        try! text.write(toFile: path, atomically: true, encoding: .utf8)
        try! FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: age)], ofItemAtPath: path)
    }
    write("[clean]\nellipsis = \" -- \"\n", -20)
    check(clean("Wait... what"), "Wait -- what", "reload: first edit")
    write("[clean]\nellipsis = \" ; \"\n", -10)
    check(clean("Wait... what"), "Wait ; what", "reload: second edit")
    write("[clean\nbroken", -5)
    check(clean("Wait... what"), "Wait, what", "reload: broken file falls back to defaults")
}
exit(failed ? 1 : 0)
