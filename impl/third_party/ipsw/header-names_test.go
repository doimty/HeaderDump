package macho

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf8"
)

func TestHeaderFileNames(t *testing.T) {
	short := []string{"Example.h", strings.Repeat("A", 253) + ".h", "中文-Protocol.h"}
	for _, name := range short {
		if got := headerFileName(name); got != name {
			t.Fatalf("changed an already valid leaf: %q -> %q", name, got)
		}
	}
	long := []string{
		strings.Repeat("A", 254) + ".h",
		strings.Repeat("A", 270) + "First.h",
		strings.Repeat("A", 270) + "Second.h",
		strings.Repeat("汉", 90) + ".h",
		"H" + strings.Repeat("😀", 70) + "-Protocol.h",
	}
	seen := make(map[string]bool)
	for _, name := range long {
		got := headerFileName(name)
		if len(got) > 255 || !utf8.ValidString(got) || !strings.HasSuffix(got, ".h") {
			t.Fatalf("invalid shortened leaf: %q", got)
		}
		if seen[got] {
			t.Fatalf("different original names share a generated file: %q", got)
		}
		seen[got] = true
		if headerFileName(got) != got {
			t.Fatalf("repeated mapping changes an already shortened name: %q", got)
		}
		path := filepath.Join("Output With Spaces", "Image.h", name)
		if full := headerFileName(path); filepath.Dir(full) != filepath.Dir(path) || filepath.Base(full) != got {
			t.Fatalf("file and reference mapping disagree: %q / %q", full, got)
		}
	}
}

func TestWriteHeaderKeepsLongReferences(t *testing.T) {
	root := t.TempDir()
	// The old 50-byte retry overwrote this valid file as well as merging the
	// two long class names. Read real files after invoking the patched writer.
	short := strings.Repeat("A", 50) + ".h"
	if err := os.WriteFile(filepath.Join(root, short), []byte("existing header\n"), 0644); err != nil {
		t.Fatal(err)
	}
	names := []string{
		strings.Repeat("A", 270) + "First.h",
		strings.Repeat("A", 270) + "Second.h",
		strings.Repeat("汉", 90) + "-Protocol.h",
	}
	files := make(map[string]bool)
	for index, name := range names {
		hdr := &headerInfo{FileName: filepath.Join(root, name), Name: "Fixture", Object: "// original " + name}
		if err := writeHeader(hdr); err != nil {
			t.Fatal(err)
		}
		if files[hdr.FileName] {
			t.Fatalf("header %d replaced a previous file: %s", index, hdr.FileName)
		}
		files[hdr.FileName] = true
		data, err := os.ReadFile(hdr.FileName)
		if err != nil || !strings.Contains(string(data), "// original "+name) {
			t.Fatalf("missing original header content: %s (%v)", hdr.FileName, err)
		}
	}
	data, err := os.ReadFile(filepath.Join(root, short))
	if err != nil || string(data) != "existing header\n" {
		t.Fatalf("long-name handling overwrote an existing short header: %v", err)
	}
	consumer := &headerInfo{
		FileName: filepath.Join(root, "Consumer.h"), Name: "Consumer",
		Imports: Imports{Imports: names[:1], Locals: names[1:]},
	}
	if err := writeHeader(consumer); err != nil {
		t.Fatal(err)
	}
	data, err = os.ReadFile(consumer.FileName)
	if err != nil {
		t.Fatal(err)
	}
	references := make(map[string]bool)
	for _, line := range strings.Split(string(data), "\n") {
		if !strings.HasPrefix(line, "#include \"") {
			continue
		}
		name := strings.TrimSuffix(strings.TrimPrefix(line, "#include \""), "\"")
		path := filepath.Join(root, name)
		if !files[path] {
			t.Fatalf("local/import reference does not identify a written header: %q", name)
		}
		if _, err := os.Stat(path); err != nil {
			t.Fatal(err)
		}
		references[path] = true
	}
	if len(references) != len(files) {
		t.Fatalf("lost header references: %d / %d", len(references), len(files))
	}
}

func TestWriteHeaderReportsFailure(t *testing.T) {
	path := filepath.Join(t.TempDir(), "Blocked.h")
	if err := os.Mkdir(path, 0755); err != nil {
		t.Fatal(err)
	}
	if err := writeHeader(&headerInfo{FileName: path, Name: "Blocked"}); err == nil || !strings.Contains(err.Error(), path) {
		t.Fatalf("header write failure lost its path or was accepted: %v", err)
	}
}
