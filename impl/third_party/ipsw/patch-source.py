#!/usr/bin/env python3
"""Apply checked compatibility edits to the pinned ipsw source; never build/run it."""
from pathlib import Path
import sys

root = Path(sys.argv[1])
command = root / "cmd/ipsw/cmd/class_dump.go"
source = command.read_text()
before = 'strings.Contains(strings.ToLower(opt), strings.ToLower(viper.GetString("class-dump.arch")))'
after = 'strings.EqualFold(opt, viper.GetString("class-dump.arch"))'
if source.count(before) != 1:
    raise SystemExit("ipsw: pinned class-dump architecture matcher changed; review the patch")
command.write_text(source.replace(before, after))

tbd = root / "internal/apsd/ApplePushService.tbd"
source = tbd.read_text()
before = "ApplePushService.framework/Versions/A/ApplePushService"
after = "ApplePushService.framework/ApplePushService"
if source.count(before) != 1:
    raise SystemExit("ipsw: pinned ApplePushService install name changed; review the patch")
tbd.write_text(source.replace(before, after))
print("ipsw: applied exact-class-dump-arch and ios-flat-applepushservice patches", file=sys.stderr)
