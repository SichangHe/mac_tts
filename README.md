# wtts (Works TTS)
(authored by agents unless marked 🧑)

Local text to speech on Apple Silicon Macs: the server's Kokoro-82M (`af_heart`, Mandarin runs `zf_xiaobei`) run on the GPU through MLX/Metal, via [mlx-audio-swift](https://github.com/Blaizzy/mlx-audio-swift).
Counterpart of [Works STT](https://github.com/SichangHe/works-stt) (`wstt`).

Formerly `mac-tts` (that command name is no longer installed): the installer removes the old `mac-tts` symlink and the old `~/.local/lib/mac-tts`. Config file: `~/.config/wtts/config.toml` (optional; wtts never writes it, see "Text cleanup config"). Nothing else on disk besides the Hugging Face model cache.

Install (Apple Silicon, macOS 14+): `curl -fsSL https://raw.githubusercontent.com/SichangHe/works-tts/main/install.sh | sh`

- `wtts "text"` or `echo text | wtts`: speak aloud
- `wtts -o out.wav "text"`: write a 24 kHz WAV
- `wtts --lines DIR`: load the model once; each stdin line becomes `DIR/N.wav`, path printed on stdout after `ready`
- models download from Hugging Face on first use
- build: `scripts/build dist` (xcodebuild; SwiftPM cannot compile MLX's Metal shaders); keep `mlx.metallib` next to the binary
- test: `scripts/e2e out dist/wtts`, also run by CI on GitHub's macOS runners
- design notes: `splitChinese` mirrors the server's `split_chinese`; Chinese runs use voice `zf_xiaobei`, others `af_heart`; the build script patches MLX for macOS 14's Metal 3.1 exactly as works-stt does
- text cleanup: `Clean.swift` ports the server's `speech_clean.py` (numbers, `/` and `\`, Unicode punctuation, ellipses, quotes); `tests/clean-vectors.json` is the source of truth, copied to agent_managers `zulip-voice/speech-clean-vectors.json`; `scripts/clean-test` runs it (CI job `clean`)
- `config.default.toml` is embedded into the binary by `scripts/gen-default` (writes the committed `Sources/wtts/DefaultConfig.swift`; run it after editing `config.default.toml`; `scripts/build` and `scripts/clean-test` run it, CI fails if the committed file is stale; a plain `swift build` works as is); a copy lives in agent_managers as `zulip-voice/wtts-config.default.toml`, as do the user-config test files `tests/clean-user-*`

## Text cleanup config

Before speech, the text is cleaned (numbers spelled out, `vs` read `versus`, quoted text read `quote ... unquote` (block quotes `quote: ... unquote`), `/` and `\` read, Unicode punctuation, ellipses, quotes). Both wtts and the server's voice service (agent_managers `zulip-voice/speech_clean.py`) read the same files, so one dotfile `~/.config/wtts/config.toml` controls both (point `$WTTS_CONFIG` at another path to move it).

- `config.default.toml` (this repo; built into wtts) holds the defaults and is the reference for every key. It is used alone when your file is missing.
- Your `config.toml` is laid over it: a key you set replaces the default; `[clean.symbols]` entries add to or replace the default ones; `[[clean.replace]]` rules are added. Unset keys keep their defaults.
- The file is checked on every cleanup (wtts `--lines` and the server included) and re-read when its modification time changes: no restart, no reinstall. A file that fails to parse is reported on stderr and ignored (defaults apply); a bad rule is skipped.
- Supported TOML: comments, `[table]`, `[[array of tables]]`, one-line `key = value` with a `"basic"` string (escapes `\n \t \\ \" \uXXXX`), `'literal'` string, boolean, integer. No arrays, inline tables, or multi-line strings.

Keys of `[clean]` (all strings):

- `drop`: characters removed. `space`: characters turned into a space. `quotes`: quotation marks removed (apostrophes inside words stay).
- `dash`: replacement for em/en dashes (`—`, `–`, `―`); `dash_han` beside Chinese characters; `range` for an en dash between digits (`1–5`).
- `ellipsis`: replacement for an ellipsis (`…`, `⋯`, or two or more dots that are not part of a word, number, or path) mid-sentence; `ellipsis_end` at the end of the text (closing quotes and brackets may follow); `ellipsis_han` after Chinese characters (`……`, `......`, `。。。`). An ellipsis next to other punctuation is dropped (`Really…?` is `Really?`). It is never read as dots.
Keys of `[pauses]` (whole numbers, milliseconds; silence added to the audio so the listener has room to think):

- `question_ms` (default 1500): after each sentence ending in a question mark (`?` or `？`, closing brackets and quotes may follow).
- `paragraph_ms` (default 800): after a paragraph or bullet. The caller marks its end by putting U+2029 at the end of the text (a `--lines` line cannot hold a newline); nvim_zulip and the server's relay do. A question that ends the paragraph gets the longer of the two, not the sum. Tests: `tests/pause-vectors.json`.

- `[clean.symbols]`: `"symbol" = "words"`; each occurrence (spaces around it dropped) becomes the words, longest symbol first.
- `[clean.units]`: `unit = "words"` for a unit written right after a number (`FPS`, `ms`, `s`, `GB`, `x`...), `"singular|plural"` when they differ. "68.4 FPS" is read "sixty-eight point four frames per second"; the number is spelled as words (decimals digit by digit after `point`). A one-letter unit must touch the number (`5s`). A dimension (`14x14px`, `3 × 3`) is read "N by M unit"; a number glued to letters that are no unit (`16abc`) gets a space. Plain integers, versions, IPs, dates, times, ordinals and hex stay as they are.
- `[[clean.replace]]`: `literal = "text"` or `regex = "pattern"`, plus `with = "replacement"`. Run first, in file order, on the raw text. In a regex replacement `$1` is group 1 and `$$` a dollar sign. wtts uses ICU regex and the server uses Python `re`: stay with the common subset (classes, groups, `* + ? {n,m}`, `|`, lookahead).

Example `~/.config/wtts/config.toml`:

```toml
[clean]
ellipsis = " "          # no pause at all for a mid-sentence ellipsis
ellipsis_end = "."

[clean.symbols]
"=>" = " implies "
"~>" = " leads to "

[[clean.replace]]
literal = "AMH"
with = "A M H"

[[clean.replace]]
regex = "v(\\d+)\\.x"
with = "version $1 point x"
```
