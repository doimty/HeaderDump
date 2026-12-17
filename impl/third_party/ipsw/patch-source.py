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

split = root / "pkg/dyld/split.go"
source = split.read_text()
before = "#cgo CFLAGS: -I/Applications/Xcode.app/Contents/Developer/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk/usr/include\n"
if source.count(before) != 1:
    raise SystemExit("ipsw: pinned dyld macOS SDK include changed; review the patch")
split.write_text(source.replace(before, ""))

# Upstream silently returns nil for ordinary os.WriteFile failures. A partial
# output tree can then look successful to the caller despite missing headers.
objc = root / "internal/commands/macho/objc.go"
source = objc.read_text()
before = '''\tif err := os.WriteFile(hdr.FileName, []byte(out), 0644); err != nil {
\t\tif pe, ok := err.(*os.PathError); ok {
\t\t\tif pe.Err == syscall.ENAMETOOLONG {
\t\t\t\tbase := filepath.Base(strings.TrimSuffix(hdr.FileName, filepath.Ext(hdr.FileName)))
\t\t\t\thdr.FileName = filepath.Join(filepath.Dir(hdr.FileName), base[:50]+".h")
\t\t\t\tlog.Warnf("Filename too long; truncating to '%s'", hdr.FileName)
\t\t\t\tif err := os.WriteFile(hdr.FileName, []byte(out), 0644); err != nil {
\t\t\t\t\treturn fmt.Errorf("failed to write header %s: %v", hdr.FileName, err)
\t\t\t\t}
\t\t\t}
\t\t}
\t}
'''
after = '''\tif err := os.WriteFile(hdr.FileName, []byte(out), 0644); err != nil {
\t\tif pe, ok := err.(*os.PathError); ok && pe.Err == syscall.ENAMETOOLONG {
\t\t\tbase := filepath.Base(strings.TrimSuffix(hdr.FileName, filepath.Ext(hdr.FileName)))
\t\t\tif len(base) <= 50 {
\t\t\t\treturn fmt.Errorf("failed to write header %s: %v", hdr.FileName, err)
\t\t\t}
\t\t\thdr.FileName = filepath.Join(filepath.Dir(hdr.FileName), base[:50]+".h")
\t\t\tlog.Warnf("Filename too long; truncating to '%s'", hdr.FileName)
\t\t\tif err := os.WriteFile(hdr.FileName, []byte(out), 0644); err != nil {
\t\t\t\treturn fmt.Errorf("failed to write header %s: %v", hdr.FileName, err)
\t\t\t}
\t\t} else {
\t\t\treturn fmt.Errorf("failed to write header %s: %v", hdr.FileName, err)
\t\t}
\t}
'''
if source.count(before) != 1:
    raise SystemExit("ipsw: pinned ObjC header write error handling changed; review the patch")
objc.write_text(source.replace(before, after))
print("ipsw: applied exact-class-dump-arch, ios-flat-applepushservice, ios-sdk-dyld-split and objc-header-write-errors patches", file=sys.stderr)
