#!/usr/bin/env bash
# Golden images are rendered on Ubuntu, as CI does (macOS draws the edges of text differently). On any computer with Docker:
#   tool/goldens.sh            compare
#   tool/goldens.sh --update   render them again after an intended change, then look at the changed PNGs before committing
# The Linux copy of Flutter is kept in the Docker volume unicou-flutter-<version>, so only the first run downloads it.
set -euo pipefail
app="$(cd "$(dirname "$0")/.." && pwd)"
version="$(sed -n "s/^  FLUTTER_VERSION: '\(.*\)'/\1/p" "$app/../.github/workflows/ci.yml")"
[ -n "$version" ] || { echo "no FLUTTER_VERSION in .github/workflows/ci.yml" >&2; exit 1; }
update=''
if [ "${1:-}" = '--update' ]; then update='--update-goldens'; fi

# GOLDEN_PLATFORM=linux/amd64 is exactly CI's processor (slow on an Apple chip); by default the computer's own.
platform=()
suffix=''
if [ -n "${GOLDEN_PLATFORM:-}" ]; then
  platform=(--platform "$GOLDEN_PLATFORM")
  suffix="-${GOLDEN_PLATFORM##*/}"
fi

docker run --rm -i ${platform[@]+"${platform[@]}"} -v "unicou-flutter-$version$suffix:/opt" -v "$app:/src" \
  -e VERSION="$version" -e UPDATE="$update" ubuntu:24.04 bash -s <<'IN'
set -euo pipefail
apt-get update -qq >/dev/null
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git curl unzip xz-utils ca-certificates >/dev/null 2>&1
git config --global --add safe.directory '*'
if [ ! -f /opt/flutter/.ready ]; then
  rm -rf /opt/flutter
  git clone -q --depth 1 -b "$VERSION" https://github.com/flutter/flutter.git /opt/flutter
  /opt/flutter/bin/flutter --version >/dev/null
  touch /opt/flutter/.ready
fi
export PATH="/opt/flutter/bin:$PATH" PUB_CACHE=/opt/pub-cache
# A copy: the build folders of the computer outside stay as they are.
mkdir /work && cd /src && tar --exclude=./build --exclude=./.dart_tool --exclude=./ios --exclude=./android -cf - . | tar -xf - -C /work
cd /work
flutter pub get >/dev/null
code=0
flutter test --tags golden $UPDATE $(grep -rl "^@Tags(\['golden'\])" test) || code=$?
if [ -n "$UPDATE" ] && [ "$code" = 0 ]; then
  find test -path '*/goldens/*.png' | while read -r f; do cat "$f" > "/src/$f"; done
fi
exit "$code"
IN
