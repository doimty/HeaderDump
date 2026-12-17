"""Independent ZIP format/CRC checks of production writer fixtures (Mac CI only)."""
import pathlib
import hashlib
import stat
import sys
import tempfile
import zipfile

root = pathlib.Path(sys.argv[1])
with zipfile.ZipFile(root / "应用 Export.zip") as archive:
    assert archive.testzip() is None, "ZIP CRC verification failed"
    expected = {
        "应用 Export/": b"",
        "应用 Export/Nested/": b"",
        "应用 Export/空目录/": b"",
        "应用 Export/空目录/内层/": b"",
        "应用 Export/Nested/示例.h": "// 中文 header\n@interface Example : NSObject\n@end\n".encode(),
        "应用 Export/Empty.h": b"",
        "应用 Export/Large.h": bytes(index % 251 for index in range(2 * 65536 + 7)),
    }
    assert len(archive.namelist()) == len(expected) and set(archive.namelist()) == set(expected), archive.namelist()
    for name, content in expected.items():
        assert archive.read(name) == content, name
        info = archive.getinfo(name)
        assert info.flag_bits & 0x800, "UTF-8 filename flag missing"
        assert info.is_dir() == name.endswith("/"), name
        if info.is_dir():
            assert stat.S_ISDIR(info.external_attr >> 16) and info.external_attr & 0x10, name
            assert info.file_size == 0 and info.CRC == 0, name
    with tempfile.TemporaryDirectory(prefix="headerdump-unzip-") as temporary:
        archive.extractall(temporary)
        extracted = pathlib.Path(temporary)
        assert (extracted / "应用 Export/空目录/内层").is_dir(), "Empty nested directory disappeared"
        assert (extracted / "应用 Export/Nested/示例.h").read_bytes() == expected["应用 Export/Nested/示例.h"]
with zipfile.ZipFile(root / "Empty Directory.zip") as archive:
    assert archive.namelist() == ["Empty Directory/"]
    assert archive.testzip() is None
    assert archive.getinfo("Empty Directory/").is_dir()
    with tempfile.TemporaryDirectory(prefix="headerdump-empty-unzip-") as temporary:
        archive.extractall(temporary)
        assert (pathlib.Path(temporary) / "Empty Directory").is_dir(), "Empty export root disappeared"

# Compute the expected destinations independently from production Objective-C.
# Archive entries and extracted folders must retain the complete original name.
long_names = ["a" * 210, "a" * 211, "b" * 251, "c" * 252, "d" * 255,
              "中" * 85, "😀" * 63, "a" * 254 + "x", "a" * 254 + "y"]
destinations = set()
for name in long_names:
    raw = name.encode()
    leaf = name if len(raw) <= 210 else raw[:140].decode("utf-8", errors="ignore") + "-" + hashlib.sha256(raw).hexdigest()
    destination = leaf + ".zip"
    assert len(destination.encode()) + len(".00000000-0000-0000-0000-000000000000.tmp") <= 255
    assert destination not in destinations
    destinations.add(destination)
    with zipfile.ZipFile(root / destination) as archive:
        assert archive.namelist() == [name + "/", name + "/Example.h"], name
        assert archive.testzip() is None, name
        assert archive.read(name + "/Example.h") == "// 长目录头文件\n".encode(), name
        with tempfile.TemporaryDirectory(prefix="headerdump-long-unzip-") as temporary:
            archive.extractall(temporary)
            assert (pathlib.Path(temporary) / name / "Example.h").read_text() == "// 长目录头文件\n", name
assert not list(root.glob("*.tmp")), "ZIP temporary file survived long-name cases"
print("ZIP interoperability: passed")
