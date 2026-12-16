"""Independent ZIP format/CRC checks of production writer fixtures (Mac CI only)."""
import pathlib
import sys
import zipfile

root = pathlib.Path(sys.argv[1])
with zipfile.ZipFile(root / "应用 Export.zip") as archive:
    assert archive.testzip() is None, "ZIP CRC verification failed"
    expected = {
        "应用 Export/Nested/示例.h": "// 中文 header\n@interface Example : NSObject\n@end\n".encode(),
        "应用 Export/Empty.h": b"",
        "应用 Export/Large.h": bytes(index % 251 for index in range(2 * 65536 + 7)),
    }
    assert set(archive.namelist()) == set(expected), archive.namelist()
    for name, content in expected.items():
        assert archive.read(name) == content, name
        assert archive.getinfo(name).flag_bits & 0x800, "UTF-8 filename flag missing"
with zipfile.ZipFile(root / "Empty Directory.zip") as archive:
    assert archive.namelist() == []
    assert archive.testzip() is None
print("ZIP interoperability: passed")
