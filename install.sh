#!/usr/bin/env bash
# herdr-voice installer for macOS and Linux.
#   curl -fsSL https://raw.githubusercontent.com/x-zh/herdr-voice/main/install.sh | bash
# Run it again to update. Open the Herdr app first.
set -euo pipefail

FROM=https://raw.githubusercontent.com/x-zh/herdr-voice/main/mod/voice
BASE="$HOME/.herdr-voice"
MODEL="$BASE/models/ggml-large-v3-turbo-q5_0.bin" SIZE="550 MB"
MOD="${HERDR_APP_HOME:-$HOME/.config/herdr-app}/mods/voice"
PATH="$PATH:$HOME/.local/bin:/Applications/Herdr.app/Contents/MacOS"

say() { printf '\033[1m==>\033[0m %s\n' "$*"; }
die() { printf '\033[31merror:\033[0m %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
download() { curl -fL --progress-bar -o "$2.part" "$1" && mv "$2.part" "$2"; }

herdr-app status >/dev/null 2>&1 || die "The Herdr app isn't running. Install it (https://herdr.dev), open it, then run this again."

mkdir -p "$BASE/bin" "$BASE/models" "$MOD"

# ffmpeg records the mic; whisper.cpp turns speech into text.
if [ "$(uname -s)" = Darwin ]; then
  if have brew; then
    have ffmpeg || { say "Installing ffmpeg"; brew install ffmpeg </dev/null; }
    have whisper-server || { say "Installing whisper.cpp"; brew install whisper-cpp </dev/null; }
  fi
  have ffmpeg && have whisper-server || die "ffmpeg and whisper.cpp are needed. Install Homebrew (https://brew.sh) and run this again."
  FFMPEG="$(command -v ffmpeg)" SERVER="$(command -v whisper-server)"
else
  # The mic comes through PulseAudio (or PipeWire, which speaks it too). Not every ffmpeg can: Homebrew's may not.
  find_ffmpeg() {
    for FFMPEG in "$(command -v ffmpeg)" /usr/bin/ffmpeg; do
      [ -x "$FFMPEG" ] && "$FFMPEG" -hide_banner -demuxers 2>/dev/null | grep -w pulse >/dev/null && return
    done
    return 1
  }
  root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo "$@"; fi </dev/null; } # (sudo asks for the password on the terminal)
  if ! find_ffmpeg; then
    say "Installing ffmpeg"
    if have apt-get; then root apt-get update && root apt-get install -y ffmpeg
    elif have dnf; then root dnf install -y ffmpeg-free
    elif have pacman; then root pacman -S --needed --noconfirm ffmpeg
    elif have zypper; then root zypper --non-interactive install ffmpeg
    fi || true
    find_ffmpeg || die "An ffmpeg that can record from PulseAudio is needed. Install it with your package manager, then run this again."
  fi

  # Your own whisper-server if there is one (built for your GPU, say), else whisper.cpp's build, which uses the CPU.
  SERVER="$(command -v whisper-server || echo "$BASE/bin/whisper-server")"
  if [ ! -x "$SERVER" ]; then
    case "$(uname -m)" in
      x86_64 | amd64) build=whisper-bin-ubuntu-x64 ;;
      aarch64 | arm64) build=whisper-bin-ubuntu-arm64 ;;
      *) die "whisper.cpp has no build for $(uname -m). Build it (https://github.com/ggml-org/whisper.cpp), put whisper-server on your PATH, then run this again." ;;
    esac
    say "Downloading whisper.cpp ($build)"
    download "https://github.com/ggml-org/whisper.cpp/releases/download/b5907/$build.tar.gz" "$BASE/$build.tar.gz"
    tar -xzf "$BASE/$build.tar.gz" -C "$BASE/bin" --strip-components=1
    rm "$BASE/$build.tar.gz"
  fi
  # On a CPU the large model takes longer than the talking did.
  [ "$SERVER" != "$BASE/bin/whisper-server" ] || MODEL="$BASE/models/ggml-small-q5_1.bin" SIZE="190 MB"
  why="$("$SERVER" --help 2>&1)" || die "whisper-server doesn't run here:
$why
If a library is missing (libgomp, say), install it. If your system is too old for this build, build whisper.cpp yourself and put whisper-server on your PATH. Then run this again."
fi

[ -f "$MODEL" ] || { say "Downloading the speech model ($SIZE)"; download "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/${MODEL##*/}" "$MODEL"; }

# Where things are. Yours to edit: never overwritten.
[ -f "$BASE/config.json" ] || printf '{\n  "ffmpeg": "%s",\n  "server": "%s",\n  "model": "%s"\n}\n' \
  "$FFMPEG" "$SERVER" "$MODEL" > "$BASE/config.json"

# The mod: from this checkout, or downloaded.
say "Installing the mod into $MOD"
HERE="$(dirname "${BASH_SOURCE[0]:-.}")/mod/voice"
for f in mod.json main.js; do
  if [ -f "$HERE/$f" ]; then cp "$HERE/$f" "$MOD/$f"; else download "$FROM/$f" "$MOD/$f"; fi
done

# Open it. It sends Space in terminals to itself, and Herdr reopens it on every start.
for i in 1 2 3 4 5 6 7 8; do # Herdr takes a moment to notice a new mod
  herdr-app do mod.open --name voice >/dev/null 2>&1 || true
  sleep 1
  herdr-app status 2>/dev/null | grep -q '"voice"' && break
  [ "$i" -lt 8 ] || die "The mod didn't start. This says why: herdr-app check $MOD"
done

cat <<EOF

Done. In any Herdr terminal, hold Space and talk; let go to type it.
Tapping Space types a space as usual.
Settings: $BASE/config.json (see README)
EOF
[ "$(uname -s)" != Darwin ] || echo "macOS asks Herdr for the microphone the first time: allow it, then hold Space again."
