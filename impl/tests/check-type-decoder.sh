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
  -include "$impl/tests/host/GeneratorOverrides.h" \
  -I"$impl/cli" -I"$impl/runtime" \
  "$impl/tests/HeaderGeneratorTests.m" "$impl/runtime/HDHeaderGenerator.m" \
  "$impl/runtime/HDTypeDecoder.m" "$impl/runtime/HDumpRuntime.m" -framework Foundation -o "$work/check-generator"
"$work/check-generator" "$work/header-fixtures"
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fblocks \
  -fsyntax-only -Werror "$work/header-fixtures/HDGeneratorFixture.h" \
  "$work/header-fixtures/HDGeneratorDescendant.h" \
  "$work/header-fixtures/HD_HDGeneratorPoint.h" "$work/header-fixtures/HDUnion_HDGeneratorObjectUnion.h" \
  "$work/header-fixtures/HDGeneratorChild-Protocol.h" "$work/header-fixtures/NSCopying-Protocol.h" \
  "$work/header-fixtures/HDGeneratorDuplicateProperties-Protocol.h" \
  "$work/header-fixtures/HDGeneratorDuplicateMethods-Protocol.h" \
  "$work/header-fixtures/HDGeneratorDeallocMetadata-Protocol.h" \
  "$work/header-fixtures/HDGeneratorValidDealloc-Protocol.h" \
  "$work/header-fixtures/HDGeneratorInitProperties-Protocol.h" \
  "$work/header-fixtures/HDGeneratorSetterProperties-Protocol.h" \
  "$work/header-fixtures/NSObject+Categories.h" \
  || { echo "--- HDGeneratorFixture.h ---"; cat -n "$work/header-fixtures/HDGeneratorFixture.h"; exit 1; }
# Clients may already have imported Foundation before an ordinary app header.
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fblocks \
  -fsyntax-only -Werror -include Foundation/Foundation.h "$work/header-fixtures/HDGeneratorFixture.h"
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fblocks \
  -fsyntax-only -Werror -include Foundation/Foundation.h "$work/header-fixtures/HDGeneratorInitProperties-Protocol.h"
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fblocks \
  -fsyntax-only -Werror "$work/header-fixtures-FoundationString/NSString.h" \
  "$work/header-fixtures-FoundationProxy/NSProxy.h"
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fblocks \
  -fsyntax-only -Werror "$work/header-fixtures-LongHeaders/HDGeneratorLongHeaderChild.h" \
  "$work/header-fixtures-PreambleNames/HDGeneratorPreambleChild.h"
env -u SDKROOT "$compiler" -isysroot "$sdk" -x objective-c-header -fobjc-arc -fblocks \
  -fsyntax-only -Werror "$work/header-fixtures-CaseHeaders/HDGeneratorCaseMixedChild.h" \
  "$work/header-fixtures-CaseHeaders/HDGeneratorCaseUpperChild.h"
# Extract the completion decision only; the fixture never launches FrontBoard.
python3 - "$impl/cli/HDumpProcess.m" "$work/HDFrontBoardCompletion.inc" <<'FRONTBOARD_COMPLETION'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.index('static BOOL HDFrontBoardOutputSettled(')
end = source.index('static BOOL HDRunFrontBoardJob(', start)
Path(sys.argv[2]).write_text(source[start:end])
FRONTBOARD_COMPLETION
# The app bridge imports UIKit. Compile only its exact POSIX wait function in
# the existing supervisor host fixture, without linking the UIKit bridge/spawn.
python3 - "$impl/app/Bridge/HDBridge.m" "$work/HDAppWait.inc" <<'APP_WAIT'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.index('int hd_wait(pid_t pid) {')
Path(sys.argv[2]).write_text(source[start:])
APP_WAIT
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -include "$impl/tests/host/SupervisorOverrides.h" \
  -I"$impl/tests/host" -I"$impl/cli" -I"$work" "$impl/tests/SupervisorTests.m" \
  "$impl/cli/HDumpProcess.m" "$impl/cli/HDumpFiles.m" -framework Foundation -lz -o "$work/check-supervisor"
"$work/check-supervisor"
for scenario in byte eof eintr eagain reset; do
  "$work/check-supervisor" "--cancel-$scenario"
done
"$work/check-supervisor" --cancel-suspended-spawn
"$work/check-supervisor" --cancel-deadline-int
"$work/check-supervisor" --cancel-deadline-term
"$work/check-supervisor" --helper-completion-cancel
"$work/check-supervisor" --supervisor-completion-cancel
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -include "$impl/tests/host/FrontBoardOverrides.h" \
  -I"$impl/cli" "$impl/tests/FrontBoardLaunchTests.m" "$impl/cli/HDumpLaunch.m" \
  -framework Foundation -o "$work/check-frontboard"
"$work/check-frontboard"
# Compile only the exact permission helper against process/syscall boundaries;
# never run FairPlay, fork or ptrace in the Mac regression.
python3 - "$impl/cli/HDumpDecrypt.m" "$work/HDDecryptPermission.inc" <<'DECRYPT_PERMISSION'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.index('#define HD_CS_OPS_STATUS ')
end = source.index('int HDArm64SliceRank(', start)
Path(sys.argv[2]).write_text(source[start:end])
DECRYPT_PERMISSION
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$work" "$impl/tests/DecryptPermissionTests.m" -framework Foundation -o "$work/check-decrypt-permission"
"$work/check-decrypt-permission"
# The scheduler fixture does not link the real dyld constructor. Type-check that
# production entry separately without linking/running it on the Mac host.
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -fsyntax-only -I"$impl/tests/host" -I"$impl/cli" -I"$impl/runtime" \
  "$impl/runtime/HDInjection.m"
# Compile the exact finalizer/runner without linking the dyld constructor or a target.
python3 - "$impl/runtime/HDInjection.m" "$work/HDInjectionCompletion.inc" <<'INJECTION_COMPLETION'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.index('static void HDFinishInjectedDump(')
end = source.index('// Runs asynchronously after the constructor returned.', start)
Path(sys.argv[2]).write_text(source[start:end])
INJECTION_COMPLETION
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/tests/host" -I"$impl/cli" -I"$impl/runtime" -I"$work" \
  "$impl/tests/InjectionCompletionTests.m" "$impl/cli/HDumpFiles.m" \
  -framework Foundation -lz -o "$work/check-injection-completion"
python3 - "$work/check-injection-completion" "$work" <<'CHECK_INJECTION_COMPLETION'
import json
from pathlib import Path
import subprocess
import sys
tool, root = sys.argv[1:]
for scenario, expected in [('success', 0), ('failure', 70), ('timeout', 124),
                           ('timeout-summary-failure', 124), ('timeout-done-failure', 124),
                           ('timeout-encoding-retry', 124), ('timeout-encoding-failure', 124),
                           ('launch-timely', 0), ('launch-deadline-preparation', 124),
                           ('launch-expired-preparation', 124), ('launch-deadline-ready', 124),
                           ('launch-expired-ready', 124), ('completion-before-deadline', 0),
                           ('completion-deadline-return', 124), ('completion-expired-return', 124),
                           ('completion-deadline-encoding', 124), ('completion-expired-encoding', 124),
                           ('completion-deadline-write', 124), ('completion-expired-write', 124),
                           ('completion-deadline-done-write', 124), ('completion-expired-done-write', 124),
                           ('completion-watchdog-done', 124), ('completion-timely-commit', 0),
                           ('completion-deadline-commit', 124), ('completion-expired-commit', 124),
                           ('completion-receipt-stall', 124), ('completion-receipt-published-stall', 124),
                           ('completion-watchdog-receipt', 124)]:
    directory = Path(root) / ('completion-' + scenario)
    result = subprocess.run([tool, scenario, str(directory)], timeout=5)
    assert result.returncode == expected, (scenario, result.returncode, expected)
    summary, marker = directory / 'summary.json', directory / 'done.json'
    success = scenario in ('success', 'launch-timely', 'completion-before-deadline', 'completion-timely-commit')
    terminal = directory / '.terminal'
    assert not (terminal / 'pending.json').exists(), scenario
    timeout = expected == 124
    stalled = scenario in ('completion-receipt-stall', 'completion-receipt-published-stall')
    winner = 'finishing.json' if stalled else 'timeout.json' if timeout else 'complete.json'
    assert json.loads((terminal / winner).read_text()) == {'token': 'fixture'}, scenario
    assert all(not (terminal / name).exists() for name in ('finishing.json', 'complete.json', 'timeout.json') if name != winner), scenario
    receipt = terminal / 'checked.json'
    has_receipt = not timeout or scenario.endswith('-commit') or scenario in ('completion-receipt-published-stall', 'completion-watchdog-receipt')
    if has_receipt:
        check = json.loads(receipt.read_text())
        assert check['token'] == 'fixture', (scenario, check)
        assert type(check['deadline']) in (int, float) and type(check['checkedAt']) in (int, float), (scenario, check)
        if scenario.endswith('-commit'):
            observed = 55 if '-expired-' in scenario else 54 if '-deadline-' in scenario else 53
            assert check == {'token': 'fixture', 'deadline': 54, 'checkedAt': observed}, (scenario, check)
        else:
            assert check['deadline'] >= 0 and check['checkedAt'] >= 0, (scenario, check)
    else:
        assert not receipt.exists(), scenario
    if scenario in ('completion-watchdog-done', 'completion-watchdog-receipt') or (timeout and (scenario.endswith('-commit') or stalled)):
        # The timeout or expired/missing receipt rejects both provisional OK
        # files; no rewriting can race it back into an accepted success.
        assert json.loads(summary.read_text())['ok'] is True, scenario
        state = json.loads(marker.read_text())
        assert state == {'token': 'fixture', 'ok': True} and state['ok'] is True, (scenario, state)
        assert (directory / 'registered.json').is_file() and (directory / 'metadata.json').is_file(), scenario
        print('Injection completion: ' + scenario + ' rejects provisional success', flush=True)
        continue
    if scenario not in ('timeout-summary-failure', 'timeout-encoding-failure'):
        record = json.loads(summary.read_text())
        assert record['token'] == 'fixture' and record['ok'] is success, (scenario, record)
        assert record['errorCode'] == (0 if success else 74 if scenario == 'failure' else 124), (scenario, record)
        if scenario.startswith(('launch-', 'completion-')):
            assert (directory / 'registered.json').is_file() == (not scenario.endswith('-preparation')), scenario
            assert (directory / 'metadata.json').is_file() == (scenario == 'launch-timely' or scenario.startswith('completion-')), scenario
            if success:
                assert record['images'] == [{'fixtureMetadata': True}], (scenario, record)
            else:
                reason = 'Injected export finalization exceeded its 25-second deadline; retry with --image.' if scenario.startswith('completion-') else 'Application did not complete launch within 30 seconds.'
                assert record['images'] == [] and record['error'] == reason, (scenario, record)
        elif not success:
            assert record['error'] == ('头文件写入失败' if scenario == 'failure' else '注入导出超时'), (scenario, record)
    if scenario == 'timeout-encoding-failure':
        assert not summary.exists(), (scenario, 'published a summary despite both serialization failures')
    if scenario.endswith('-failure'):
        assert not marker.is_file(), (scenario, 'published a completion marker despite output failure')
    else:
        state = json.loads(marker.read_text())
        assert state == {'token': 'fixture', 'ok': success} and state['ok'] is success, (scenario, state)
    print('Injection completion: ' + scenario + ' passed', flush=True)
CHECK_INJECTION_COMPLETION
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -I"$impl/runtime" "$impl/tests/InjectionSchedulerTests.m" "$impl/runtime/HDInjectionScheduler.m" \
  -framework Foundation -o "$work/check-injection-scheduler"
for scenario in application active late extension nested; do
  "$work/check-injection-scheduler" "$scenario"
done
python3 - "$work/check-injection-scheduler" <<'CHECK_INJECTION_DEADLINE'
import subprocess
import sys
for scenario, expected in [('watchdog-stall', 124), ('watchdog-return', 124),
                           ('watchdog-claim-stall', 124), ('watchdog-committed', 0)]:
    result = subprocess.run([sys.argv[1], scenario], timeout=5)
    assert result.returncode == expected, (scenario, result.returncode)
    print('Injection hard deadline: ' + scenario + ' passed', flush=True)
CHECK_INJECTION_DEADLINE
# Compile the exact worker completion readers too. Only the test plans/records
# are synthetic; terminal precedence and detailed failure selection stay real.
python3 - "$impl/cli/main.m" "$work/HDInjectedResults.inc" <<'INJECTED_RESULTS'
from pathlib import Path
import sys
source = Path(sys.argv[1]).read_text()
start = source.index('static NSError *HDInjectedFailureDetails(NSDictionary *job);')
end = source.index('static void HDReportRuntimeWarnings(', start)
Path(sys.argv[2]).write_text(source[start:end])
INJECTED_RESULTS
env -u SDKROOT "$compiler" -isysroot "$sdk" -fobjc-arc -fblocks -Wall -Wextra \
  -Dgeteuid=HDTestGetEUID \
  -I"$impl/tests/host" -I"$impl/cli" -I"$work" "$impl/tests/JSONFileTests.m" "$impl/cli/HDumpFiles.m" \
  -framework Foundation -lz -o "$work/check-json"
"$work/check-json" "$work/json-fixtures"
"$work/check-json" --isolate-output > "$work/runtime-stdout.txt" 2> "$work/runtime-status.txt"
python3 - "$work/runtime-stdout.txt" "$work/runtime-status.txt" <<'CHECK_RUNTIME_OUTPUT'
from pathlib import Path
import sys
assert Path(sys.argv[1]).read_bytes() == b'', 'Runtime library stdout reached the caller'
assert Path(sys.argv[2]).read_text() == 'PROGRESS 1/1 真实状态\nWARN real metadata warning\nOK /fixture\n', 'Runtime logs polluted the dedicated status stream'
print('Runtime output isolation: passed')
CHECK_RUNTIME_OUTPUT
if "$work/check-json" --broken-status > "$work/broken-stdout.txt" 2> "$work/broken-status.txt"; then
  echo 'Runtime status write failure was accepted' >&2; exit 1
else
  result=$?
  [ "$result" -eq 74 ] || { echo "Unexpected runtime status failure code: $result" >&2; exit 1; }
fi
