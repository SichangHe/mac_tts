# wtts (Works TTS)
(authored by agents unless marked 🧑)

Local text to speech on Apple Silicon Macs: the server's Kokoro-82M (`af_heart`, Mandarin runs `zf_xiaobei`) run on the GPU through MLX/Metal, via [mlx-audio-swift](https://github.com/Blaizzy/mlx-audio-swift).
Counterpart of [Works STT](https://github.com/SichangHe/works-stt) (`wstt`).

Formerly `mac-tts`: the installer keeps `mac-tts` as a symlink to `wtts` and removes the old `~/.local/lib/mac-tts`. Config directory: `~/.config/wtts/` (reserved; wtts has no config file yet and writes nothing there). Nothing else on disk besides the Hugging Face model cache.

Install (Apple Silicon, macOS 14+): `curl -fsSL https://raw.githubusercontent.com/SichangHe/works-tts/main/install.sh | sh`

- `wtts "text"` or `echo text | wtts`: speak aloud
- `wtts -o out.wav "text"`: write a 24 kHz WAV
- `wtts --lines DIR`: load the model once; each stdin line becomes `DIR/N.wav`, path printed on stdout after `ready`
- models download from Hugging Face on first use
- build: `scripts/build dist` (xcodebuild; SwiftPM cannot compile MLX's Metal shaders); keep `mlx.metallib` next to the binary
- test: `scripts/e2e out dist/wtts`, also run by CI on GitHub's macOS runners
- design notes: `splitChinese` mirrors the server's `split_chinese`; Chinese runs use voice `zf_xiaobei`, others `af_heart`; the build script patches MLX for macOS 14's Metal 3.1 exactly as works-stt does
- text cleanup: `Clean.swift` ports the server's `speech_clean.py` (numbers, `/` and `\`, Unicode punctuation, quotes); `tests/clean-vectors.json` is the source of truth, copied to agent_managers `zulip-voice/speech-clean-vectors.json`; `scripts/clean-test` runs it (CI job `clean`)
