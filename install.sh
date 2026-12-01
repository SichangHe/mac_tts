#!/bin/sh
# Installs wtts (Works TTS) from the latest release and downloads the voice model.
#   curl -fsSL https://raw.githubusercontent.com/SichangHe/works-tts/main/install.sh | sh
# Environment: WTTS_VERSION (tag, default latest), WTTS_PREFIX (default ~/.local),
#              WTTS_SKIP_SETUP=1 to skip the model download.
set -eu
# The old `MAC_TTS_*` names still work.
WTTS_VERSION=${WTTS_VERSION:-${MAC_TTS_VERSION:-}} WTTS_PREFIX=${WTTS_PREFIX:-${MAC_TTS_PREFIX:-}}
WTTS_SKIP_SETUP=${WTTS_SKIP_SETUP:-${MAC_TTS_SKIP_SETUP:-}}

repo=SichangHe/works-tts
prefix=${WTTS_PREFIX:-$HOME/.local}
asset=wtts-macos-arm64.tar.gz

[ "$(uname -s)" = Darwin ] || { echo "wtts runs on macOS only" >&2; exit 1; }
[ "$(/usr/sbin/sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ] || { echo "wtts needs an Apple Silicon Mac" >&2; exit 1; }
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || { echo "wtts needs macOS 14 or newer" >&2; exit 1; }

if [ -n "${WTTS_VERSION:-}" ]; then base=https://github.com/$repo/releases/download/$WTTS_VERSION
else base=https://github.com/$repo/releases/latest/download; fi

work=$(mktemp -d "${TMPDIR:-/tmp}/wtts-install.XXXXXX")
trap 'rm -rf "$work"' EXIT
echo "downloading $base/$asset"
curl -fSL --retry 3 -o "$work/$asset" "$base/$asset"
curl -fsSL --retry 3 -o "$work/$asset.sha256" "$base/$asset.sha256"
(cd "$work" && shasum -a 256 -c "$asset.sha256")
tar -xzf "$work/$asset" -C "$work"

# The binary and its mlx.metallib live in their own directory: wstt keeps a different
# mlx.metallib next to itself in $prefix/bin, and MLX loads the one beside the executable.
lib=$prefix/lib/wtts
mkdir -p "$lib" "$prefix/bin"
install -m 755 "$work/wtts" "$lib/wtts"
install -m 644 "$work/mlx.metallib" "$lib/mlx.metallib"
printf '#!/bin/sh\nexec "%s/wtts" "$@"\n' "$lib" > "$prefix/bin/wtts"
chmod 755 "$prefix/bin/wtts"
# Old name, kept working; the old install directory is replaced.
# The old name is no longer provided; remove the symlink earlier installers made.
[ -L "$prefix/bin/mac-tts" ] && rm "$prefix/bin/mac-tts"
rm -rf "$prefix/lib/mac-tts"
echo "installed $prefix/bin/wtts"

if [ "${WTTS_SKIP_SETUP:-}" != 1 ]; then
    echo "downloading the voice model and speaking a test sentence"
    "$prefix/bin/wtts" "works text to speech is ready."
fi

case ":$PATH:" in
    *":$prefix/bin:"*) ;;
    *) echo "add to your shell profile: export PATH=\"$prefix/bin:\$PATH\"" ;;
esac
