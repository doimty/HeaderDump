#!/bin/bash
# Cross-build the pinned upstream CLI for a physical iOS device. Never execute it here.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
readonly IPSW_TAG=v3.1.600
readonly IPSW_COMMIT=e05f48de3c182ac51c37c738d63c195f949aafaf
readonly IPSW_REPO=https://github.com/blacktop/ipsw.git
: "${CC:=$(xcrun --sdk iphoneos -f clang)}"
: "${SDK:=$(xcrun --sdk iphoneos --show-sdk-path)}"
: "${STRIP:=$(xcrun -f strip)}" "${LIPO:=$(xcrun -f lipo)}" "${LDID:=ldid}"
for tool in git go python3 "$CC" "$STRIP" "$LIPO" "$LDID"; do
  command -v "$tool" >/dev/null || { echo "ipsw: missing tool: $tool" >&2; exit 1; }
done
[ -d "$SDK" ] || { echo "ipsw: SDK must be an iPhoneOS SDK directory" >&2; exit 1; }
compiler_version="$("$CC" --version)"
case "$compiler_version" in *'Apple clang'*) ;; *) echo 'ipsw: use Apple clang from xcrun --sdk iphoneos' >&2; exit 1;; esac
work="$(mktemp -d "${TMPDIR:-/tmp}/headerdump-ipsw.XXXXXX")"
trap 'rm -rf "$work"' EXIT

git clone --quiet --depth 1 --single-branch --branch "$IPSW_TAG" "$IPSW_REPO" "$work/src" >&2
[ "$(git -C "$work/src" describe --tags --exact-match HEAD)" = "$IPSW_TAG" ]
[ "$(git -C "$work/src" rev-parse HEAD)" = "$IPSW_COMMIT" ] || { echo 'ipsw: pinned tag commit changed' >&2; exit 1; }
# Check the CLI contract in the pinned source without running the iOS executable.
python3 - "$work/src" <<'CHECK_FLAGS'
from pathlib import Path
import re
import sys
root = Path(sys.argv[1]) / 'cmd/ipsw/cmd'
commands = [p for p in root.rglob('*.go')
            if re.search(r'Use\s*:\s*"class-dump\b', p.read_text())]
if len(commands) != 1:
    raise SystemExit('ipsw: cannot identify the pinned class-dump command')
text = commands[0].read_text()
for flag, kind in [('headers', 'Bool'), ('output', 'String'), ('arch', 'String')]:
    if not re.search(r'\.' + kind + r'\w*\(\s*"' + flag + r'"', text):
        raise SystemExit('ipsw: class-dump no longer provides --' + flag)
print('ipsw: checked class-dump --headers --output --arch in ' + str(commands[0]), file=sys.stderr)
CHECK_FLAGS

# Exact subtype matching prevents --arch arm64 from choosing an earlier arm64e slice.
# The apsd stub must also use iOS's flat framework layout, not macOS Versions/A.
# Header file write errors must reach the CLI instead of accepting partial output.
python3 "$here/patch-source.py" "$work/src"

# Compile only the patched header writer with the host Go stdlib. No upstream
# dependencies or iOS executable are needed for naming/reference regressions.
mkdir -p "$work/header-tests"
python3 - "$work/src/internal/commands/macho/objc.go" "$work/header-tests/header.go" <<'HEADER_FIXTURE'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
def structure(name):
    start = source.index('type ' + name + ' struct {\n')
    end = source.index('\n}', start) + 2
    return source[start:end] + '\n'
start = source.index('// headerFileName keeps generated leaf names')
end = source.index('\nfunc (o *ObjC) processForwardDeclarations', start)
# Each umbrella-list addition must use the same production mapping as imports.
assert source.count('headers = append(headers, headerFileName(filepath.Base(fname)))') == 3
fixture = '''package macho
import ("crypto/sha256"; "fmt"; "os"; "path/filepath"; "strings"; "unicode/utf8")
var log = struct { Infof func(string, ...any) }{Infof: func(string, ...any) {}}
'''
fixture += structure('Imports') + structure('headerInfo') + source[start:end]
Path(sys.argv[2]).write_text(fixture)
HEADER_FIXTURE
cp "$here/header-names_test.go" "$work/header-tests/header_test.go"
(
  cd "$work/header-tests"
  GOOS="$(go env GOHOSTOS)" GOARCH="$(go env GOHOSTARCH)" CGO_ENABLED=0 GOWORK=off GO111MODULE=off \
    go test -count=1 -v .
) >&2

# A wrapper keeps SDK paths with spaces intact and also covers Go's external linker.
cat > "$work/ios-clang" <<'CLANG'
#!/bin/bash
exec "$HD_IPSW_CLANG" -target arm64-apple-ios15.0 -isysroot "$HD_IPSW_SDK" -fblocks "$@"
CLANG
chmod 0755 "$work/ios-clang"
export HD_IPSW_CLANG="$CC" HD_IPSW_SDK="$SDK"
(
  cd "$work/src"
  # ios supplies the ios/darwin build constraints; no speculative feature tags.
  GOOS=ios GOARCH=arm64 CGO_ENABLED=1 CC="$work/ios-clang" SDKROOT="$SDK" \
    go build -trimpath -buildmode=exe -ldflags='-s -w -linkmode=external' \
    -o "$work/ipsw" ./cmd/ipsw
) >&2
"$LIPO" "$work/ipsw" -verify_arch arm64
# iOS frameworks are flat bundles; any Versions/ load command would abort in dyld.
if otool -L "$work/ipsw" | grep -q '\.framework/Versions/'; then
  otool -L "$work/ipsw" >&2; echo 'ipsw: links a macOS-layout framework' >&2; exit 1
fi
"$STRIP" -S -x "$work/ipsw"
"$LDID" -S"$here/ipsw.entitlements" "$work/ipsw"
mkdir -p "$here/build"
install -m 0755 "$work/ipsw" "$here/build/ipsw"
install -m 0644 "$work/src/LICENSE" "$here/build/LICENSE"
{
  printf 'Repository: %s\nTag: %s\nCommit: ' "$IPSW_REPO" "$IPSW_TAG"
  git -C "$work/src" rev-parse HEAD
  printf 'Patches: exact-class-dump-arch, ios-flat-applepushservice, ios-sdk-dyld-split, objc-header-write-errors\n'
  python3 "$here/build-inputs.py"
} > "$here/build/UPSTREAM"
printf '%s\n' "$here/build/ipsw"
