#!/bin/bash
# Apple clang + swiftc, no Theos. stdout is exactly the final absolute deb path.
# CC/SDK/SWIFTC, ROOTHIDE_INC/ROOTHIDE_LIB, LIPO/LDID/STRIP may be supplied by the caller.
set -euo pipefail
impl="$(cd "$(dirname "$0")/.." && pwd)"
cd "$impl"
: "${SCHEME:=roothide}" "${ARCHS:=arm64 arm64e}" "${BUNDLE_IPSW:=1}"
: "${CC:=$(xcrun --sdk iphoneos -f clang)}" "${SDK:=$(xcrun --sdk iphoneos --show-sdk-path)}"
: "${SWIFTC:=$(xcrun --sdk iphoneos -f swiftc)}" "${LIPO:=$(xcrun -f lipo)}" "${LDID:=ldid}"
: "${ROOTHIDE_INC:?set ROOTHIDE_INC to the pinned RootHide headers directory}"
: "${ROOTHIDE_LIB:?set ROOTHIDE_LIB to the directory containing libroothide.tbd}"
fail() { echo "package: $*" >&2; exit 1; }
[ "$SCHEME" = roothide ] || fail 'only SCHEME=roothide is supported'
case "$BUNDLE_IPSW" in 0|1) ;; *) fail 'BUNDLE_IPSW must be 0 or 1';; esac
for tool in "$CC" "$SWIFTC" "$LIPO" "$LDID" make dpkg-deb python3; do
  command -v "$tool" >/dev/null || fail "missing tool: $tool"
done
[ -d "$SDK" ] || fail 'SDK must be an iPhoneOS SDK directory'
[ -f "$ROOTHIDE_INC/roothide.h" ] || fail 'ROOTHIDE_INC must contain roothide.h'
[ -f "$ROOTHIDE_LIB/libroothide.tbd" ] || [ -f "$ROOTHIDE_LIB/libroothide.dylib" ] || fail 'ROOTHIDE_LIB must contain libroothide'
[ -f app/Makefile ] || fail 'app/Makefile must build app/build/HeaderDump.app'
[ -f app/HeaderDump.entitlements ] || fail 'app/HeaderDump.entitlements is required for signing'
compiler_version="$("$CC" --version)"
case "$compiler_version" in *'Apple clang'*) ;; *) fail 'use Apple clang from Xcode';; esac
read -r -a arch_list <<< "$ARCHS"
[ "${#arch_list[@]}" -gt 0 ] || fail 'ARCHS must not be empty'
for arch in "${arch_list[@]}"; do
  case "$arch" in
    arm64) ;;
    arm64e)
      # Fail instead of emitting arm64e ObjC metadata incompatible with iOS 15.
      printf 'int x;\n' | "$CC" -target arm64e-apple-ios15.0 -isysroot "$SDK" \
        -fno-ptrauth-objc-class-ro -x c -fsyntax-only - >&2 \
        || fail 'Apple clang must support -fno-ptrauth-objc-class-ro for arm64e'
      ;;
    *) fail "unsupported architecture: $arch";;
  esac
done
export CC SDK SWIFTC LIPO LDID ARCHS ROOTHIDE_INC ROOTHIDE_LIB SCHEME

if [ "$BUNDLE_IPSW" = 1 ]; then
  if [ ! -x third_party/ipsw/build/ipsw ] || ! python3 third_party/ipsw/build-inputs.py --check third_party/ipsw/build/UPSTREAM; then
    ./third_party/ipsw/build-ipsw.sh >&2
  fi
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/headerdump-package.XXXXXX")"
trap 'rm -rf "$work"' EXIT
stage="$work/stage"
# RootHide maps this prefix-free tree into the jbroot at installation time.
mkdir -p "$stage/DEBIAN" "$stage/usr/bin" "$stage/usr/lib/hdump/requests" \
  "$stage/usr/libexec/hdump" "$stage/Applications"

build_native() { # output name, executable|dylib, sources...
  local name="$1" kind="$2"
  shift 2
  local arch
  local built=()
  for arch in "${arch_list[@]}"; do
    local flags=(-target "$arch-apple-ios15.0" -isysroot "$SDK")
    [ "$arch" != arm64e ] || flags+=(-fno-ptrauth-objc-class-ro)
    if [ "$kind" = dylib ]; then
      flags+=(-dynamiclib -Wl,-install_name,/usr/lib/hdump/libhdumpruntime.dylib -Wl,-not_for_dyld_shared_cache)
    fi
    "$CC" "${flags[@]}" -Icli -Iruntime -I"$ROOTHIDE_INC" \
      -DTHEOS_PACKAGE_SCHEME_ROOTHIDE -fobjc-arc -fblocks -fmodules -O2 -Wall -Wno-unused-function \
      "$@" -framework Foundation -lz -L"$ROOTHIDE_LIB" -lroothide \
      -o "$work/$name.$arch" >&2
    built+=("$work/$name.$arch")
  done
  "$LIPO" -create "${built[@]}" -output "$work/$name" >&2
}

# The CLI needs the in-process generator, but never the injection constructor.
build_native hdump executable \
  cli/main.m cli/HDumpAssertion.m cli/HDumpDecrypt.m cli/HDumpFiles.m cli/HDumpLaunch.m \
  cli/HDumpModel.m cli/HDumpProcess.m cli/HDumpStatic.m \
  runtime/HDumpRuntime.m runtime/HDHeaderGenerator.m runtime/HDTypeDecoder.m
# The injected dylib only shares path/output helpers with the CLI.
build_native libhdumpruntime.dylib dylib runtime/*.m cli/HDumpFiles.m
install -m 0755 "$work/hdump" "$stage/usr/bin/hdump"
install -m 0755 "$work/libhdumpruntime.dylib" "$stage/usr/lib/hdump/libhdumpruntime.dylib"
"$LDID" -Scli/hdump.entitlements "$stage/usr/bin/hdump" >&2
"$LDID" -Scli/hdump.entitlements "$stage/usr/lib/hdump/libhdumpruntime.dylib" >&2

# The app owns its Swift build, including -Xcc -fno-ptrauth-objc-class-ro for arm64e.
# Pass the same toolchain, SDK, architectures and RootHide directories through env.
# Make's stamp does not track environment changes or removed resources. Release
# packages need a fresh app tree, just as native CLI/runtime slices are built fresh.
make -C "$impl/app" clean >&2
make -C "$impl/app" >&2
[ -f app/build/HeaderDump.app/Info.plist ] || fail 'app build did not produce app/build/HeaderDump.app/Info.plist'
[ -x app/build/HeaderDump.app/HeaderDump ] || fail 'app build did not produce app/build/HeaderDump.app/HeaderDump'
cp -R app/build/HeaderDump.app "$stage/Applications/HeaderDump.app"
"$LDID" -Sapp/HeaderDump.entitlements "$stage/Applications/HeaderDump.app/HeaderDump" >&2
chmod 0755 "$stage/Applications/HeaderDump.app/HeaderDump"

documentation="$stage/usr/share/doc/com.doimty.headerdump"
mkdir -p "$documentation"
install -m 0644 "$impl/../LICENSE" "$documentation/LICENSE"
install -m 0644 "$impl/../README.md" "$documentation/README.zh-CN.md"
python3 - "$impl/.." "$documentation/build-info.json" "$CC" "$SWIFTC" "$BUNDLE_IPSW" <<'BUILD_INFO'
import json
from pathlib import Path
import subprocess
import sys

repository, destination, clang, swiftc, bundled = sys.argv[1:]
def capture(*arguments):
    return subprocess.check_output(arguments, cwd=repository, text=True).strip()

commit = capture('git', 'rev-parse', 'HEAD')
dirty = bool(capture('git', 'status', '--porcelain', '--untracked-files=normal'))
tools = {'clang': capture(clang, '--version').splitlines()[0],
         'swift': capture(swiftc, '--version').splitlines()[0]}
if bundled == '1':
    tools['go'] = capture('go', 'version')
info = {'schemaVersion': 1, 'repository': 'https://github.com/doimty/HeaderDump',
        'commit': commit, 'dirty': dirty, 'bundledIPSW': bundled == '1', 'tools': tools}
Path(destination).write_text(json.dumps(info, ensure_ascii=False, indent=2) + '\n')
BUILD_INFO
if [ "$BUNDLE_IPSW" = 1 ]; then
  install -m 0755 third_party/ipsw/build/ipsw "$stage/usr/libexec/hdump/ipsw"
  "$LIPO" "$stage/usr/libexec/hdump/ipsw" -verify_arch arm64 >&2
  "$LDID" -Sthird_party/ipsw/ipsw.entitlements "$stage/usr/libexec/hdump/ipsw" >&2
  install -m 0644 third_party/ipsw/build/LICENSE "$documentation/ipsw.LICENSE"
  install -m 0644 third_party/ipsw/build/UPSTREAM "$documentation/ipsw.UPSTREAM"
fi
install -m 0755 layout/DEBIAN/postinst "$stage/DEBIAN/postinst"
install -m 0644 layout/DEBIAN/control "$stage/DEBIAN/control"
size="$(du -sk "$stage" | awk '{print $1}')"
printf 'Installed-Size: %s\n' "$size" >> "$stage/DEBIAN/control"
find "$stage" -type d -exec chmod 0755 {} +
version="$(sed -n 's/^Version: //p' layout/DEBIAN/control)"
[ -n "$version" ] || fail 'missing package version'
out_dir="$impl/../out"
mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"
deb="$out_dir/com.doimty.headerdump_${version}_iphoneos-arm64e.deb"
dpkg-deb -Zgzip --root-owner-group -b "$stage" "$deb" >&2
printf '%s\n' "$deb"
