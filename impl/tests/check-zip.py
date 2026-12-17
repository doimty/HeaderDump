"""Independent ZIP format/CRC checks of production writer fixtures (Mac CI only)."""
import pathlib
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
print("ZIP interoperability: passed")
