import Foundation

// Runs `Sources/mac-tts/Clean.swift` over the shared vectors; prints only failures.
struct Vectors: Decodable {
    struct Case: Decodable { let `in`: String; let out: String }
    let cases: [Case]
}
let vectors = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])))
var failed = false
for c in vectors.cases where clean(c.in) != c.out {
    print("\(c.in.debugDescription): got \(clean(c.in).debugDescription), want \(c.out.debugDescription)")
    failed = true
}
exit(failed ? 1 : 0)
