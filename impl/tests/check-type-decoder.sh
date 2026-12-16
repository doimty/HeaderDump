#!/bin/bash
# Host-only Foundation regression checks, run on Codemagic's Mac. Never runs iOS code.
set -euo pipefail
impl="$(cd "$(dirname "$0")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/headerdump-decoder.XXXXXX")"
trap 'rm -rf "$work"' EXIT
compiler="$(xcrun --sdk macosx -f clang)"
sdk="$(xcrun --sdk macosx --show-sdk-path)"
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/runtime" "$impl/tests/TypeDecoderTests.m" "$impl/runtime/HDTypeDecoder.m" \
  -framework Foundation -o "$work/check-decoder"
"$work/check-decoder" "$work/generated.h"
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fsyntax-only \
  -Werror "$work/generated.h"
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/cli" "$impl/tests/MachOInspectionTests.m" "$impl/cli/HDumpModel.m" \
  -framework Foundation -o "$work/check-inspector"
"$work/check-inspector"
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/tests/host" -I"$impl/cli" "$impl/tests/ZipWriterTests.m" "$impl/cli/HDumpFiles.m" \
  -framework Foundation -lz -o "$work/check-zip"
"$work/check-zip" "$work/zip-fixtures"
python3 "$impl/tests/check-zip.py" "$work/zip-fixtures"
