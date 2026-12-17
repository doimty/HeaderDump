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
\t\treturn fmt.Errorf("failed to write header %s: %v", hdr.FileName, err)
\t}
'''
if source.count(before) != 1:
    raise SystemExit("ipsw: pinned ObjC header write error handling changed; review the patch")
source = source.replace(before, after)

# Shortening only at WriteFile leaves umbrella/local imports pointing at the
# original name, and a shared 50-byte prefix can overwrite a different header.
# Use one deterministic leaf mapping before publishing files or references.
edits = [
    ('\t"cmp"\n', '\t"cmp"\n\t"crypto/sha256"\n', 1),
    ('\t"syscall"\n', '\t"unicode/utf8"\n', 1),
    ('headers = append(headers, filepath.Base(fname))',
     'headers = append(headers, headerFileName(filepath.Base(fname)))', 3),
    ('out += fmt.Sprintf("#include \\"%s\\"\\n", imp)',
     'out += fmt.Sprintf("#include \\"%s\\"\\n", headerFileName(imp))', 1),
    ('out += fmt.Sprintf("#include \\"%s\\"\\n", local)',
     'out += fmt.Sprintf("#include \\"%s\\"\\n", headerFileName(local))', 1),
    ('func writeHeader(hdr *headerInfo) error {\n', '''// headerFileName keeps generated leaf names within APFS's byte limit. All
// callers, including umbrella and local imports, use this same stable mapping.
func headerFileName(name string) string {
\tleaf := filepath.Base(name)
\tif len(leaf) <= 255 {
\t\treturn name
\t}
\tdigest := sha256.Sum256([]byte(leaf))
\tprefix := leaf[:160]
\tfor !utf8.ValidString(prefix) {
\t\tprefix = prefix[:len(prefix)-1]
\t}
\treturn filepath.Join(filepath.Dir(name), fmt.Sprintf("%s-%x.h", prefix, digest))
}

func writeHeader(hdr *headerInfo) error {
\thdr.FileName = headerFileName(hdr.FileName)
''', 1),
]
for before, after, count in edits:
    if source.count(before) != count:
        raise SystemExit("ipsw: pinned ObjC header naming context changed; review the patch: " + before)
    source = source.replace(before, after)
objc.write_text(source)
print("ipsw: applied exact-class-dump-arch, ios-flat-applepushservice, ios-sdk-dyld-split and objc-header-write-errors patches", file=sys.stderr)
