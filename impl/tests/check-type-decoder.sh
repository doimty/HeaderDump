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
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -Dgetuid=HDTestGetUID -Dgeteuid=HDTestGetEUID -Dgetgid=HDTestGetGID -Dgetegid=HDTestGetEGID \
  -I"$impl/cli" -I"$impl/runtime" \
  "$impl/tests/HeaderGeneratorTests.m" "$impl/runtime/HDHeaderGenerator.m" \
  "$impl/runtime/HDTypeDecoder.m" -framework Foundation -o "$work/check-generator"
"$work/check-generator" "$work/header-fixtures"
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fblocks \
  -fsyntax-only -Werror "$work/header-fixtures/HDGeneratorFixture.h" \
  "$work/header-fixtures/HDGeneratorChild-Protocol.h" "$work/header-fixtures/NSCopying-Protocol.h" \
  "$work/header-fixtures/NSObject+Categories.h"
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/tests/host" -I"$impl/cli" "$impl/tests/SupervisorTests.m" \
  "$impl/cli/HDumpProcess.m" "$impl/cli/HDumpFiles.m" -framework Foundation -lz -o "$work/check-supervisor"
"$work/check-supervisor"
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/cli" "$impl/tests/FrontBoardLaunchTests.m" "$impl/cli/HDumpLaunch.m" \
  -framework Foundation -o "$work/check-frontboard"
"$work/check-frontboard"
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/tests/host" -I"$impl/cli" "$impl/tests/JSONFileTests.m" "$impl/cli/HDumpFiles.m" \
  -framework Foundation -lz -o "$work/check-json"
"$work/check-json" "$work/json-fixtures"
