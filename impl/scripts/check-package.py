#!/usr/bin/env python3
"""Inspect a RootHide deb on a Mac without executing packaged iOS binaries."""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys
import tempfile


def run(*arguments: str) -> bytes:
    return subprocess.check_output(arguments)


def require(condition: bool, message: str) -> None:
    if not condition:
        raise SystemExit("package check: " + message)


def ios_version(value: str) -> tuple[int, ...]:
    require(re.fullmatch(r"\d+(?:\.\d+){0,2}", value) is not None, "Invalid deployment version: " + value)
    return tuple((list(map(int, value.split("."))) + [0, 0])[:3])


def signed_entitlements(binary: Path) -> dict:
    data = run("ldid", "-e", str(binary))
    start = data.find(b"<?xml")
    if start < 0:
        start = data.find(b"<plist")
    end = data.find(b"</plist>", start)
    require(start >= 0 and end >= 0, f"No entitlements in {binary.name}")
    return plistlib.loads(data[start : end + len(b"</plist>")])


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("deb", type=Path)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--expected-commit", help="Require this clean HeaderDump source commit (full SHA)")
    args = parser.parse_args()
    deb = args.deb.resolve()
    require(deb.is_file(), f"Missing deb: {deb}")
    metadata = {}
    for field in ("Package", "Name", "Version", "Architecture", "Maintainer", "Author", "Depends"):
        metadata[field] = run("dpkg-deb", "-f", str(deb), field).decode().strip()
    for field, value in {
        "Package": "com.doimty.headerdump", "Name": "HeaderDump", "Version": "0.1.0",
        "Architecture": "iphoneos-arm64e", "Maintainer": "Doimty", "Author": "Doimty",
    }.items():
        require(metadata[field] == value, f"Unexpected {field}: {metadata[field]}")
    require("firmware (>= 15.0)" in metadata["Depends"], "Missing iOS dependency")
    report = {"deb": deb.name, "sha256": hashlib.sha256(deb.read_bytes()).hexdigest(),
              "metadata": metadata, "binaries": {}}
    targets = {
        "cli": ("usr/bin/hdump", {"arm64", "arm64e"}),
        "runtime": ("usr/lib/hdump/libhdumpruntime.dylib", {"arm64", "arm64e"}),
        "app": ("Applications/HeaderDump.app/HeaderDump", {"arm64", "arm64e"}),
        "ipsw": ("usr/libexec/hdump/ipsw", {"arm64"}),
    }
    with tempfile.TemporaryDirectory(prefix="headerdump-check-") as temporary:
        work = Path(temporary)
        root, control = work / "root", work / "control"
        subprocess.run(["dpkg-deb", "-x", str(deb), str(root)], check=True)
        subprocess.run(["dpkg-deb", "-e", str(deb), str(control)], check=True)
        for name, (relative, expected_archs) in targets.items():
            binary = root / relative
            require(binary.is_file() and not binary.is_symlink() and os.access(binary, os.X_OK), f"Missing binary: {relative}")
            architectures = set(run("xcrun", "lipo", "-archs", str(binary)).decode().split())
            require(architectures == expected_archs, f"{relative} architectures: {architectures}")
            slices = {}
            for arch in sorted(architectures):
                thin = work / f"{name}-{arch}"
                if len(architectures) > 1:
                    subprocess.run(["xcrun", "lipo", str(binary), "-thin", arch, "-output", str(thin)], check=True)
                else:
                    thin = binary
                links = run("xcrun", "otool", "-L", str(thin)).decode()
                require(".framework/Versions/" not in links, f"{name}/{arch} links a macOS framework")
                if name != "ipsw":
                    require("@loader_path/.jbroot/usr/lib/libroothide.dylib" in links, f"{name}/{arch} lacks RootHide load command")
                commands = run("xcrun", "otool", "-l", str(thin)).decode()
                # Modern clang emits LC_BUILD_VERSION; Go's external linker may use the older command.
                platform = re.search(r"\bplatform\s+(\S+)", commands)
                if platform:
                    require(platform[1].lower() in {"2", "ios"}, f"{name}/{arch} is not an iOS device binary")
                    minimum = re.search(r"\bminos\s+(\S+)", commands)
                else:
                    require("LC_VERSION_MIN_IPHONEOS" in commands, f"{name}/{arch} lacks an iOS deployment command")
                    minimum = re.search(r"cmd LC_VERSION_MIN_IPHONEOS\s+cmdsize\s+\d+\s+version\s+(\S+)", commands)
                require(minimum is not None and ios_version(minimum[1]) <= (15, 0, 0),
                        f"{name}/{arch} requires an iOS version newer than 15.0")
                require("LC_VERSION_MIN_MACOSX" not in commands, f"{name}/{arch} targets macOS")
                entitlements = signed_entitlements(thin)
                for key in ("platform-application", "com.apple.private.security.no-sandbox",
                            "com.apple.private.security.storage.AppBundles",
                            "com.apple.private.security.storage.AppDataContainers"):
                    require(entitlements.get(key) is True, f"{name}/{arch} missing {key}")
                require(entitlements.get("com.apple.private.security.container-required") is False,
                        f"{name}/{arch} requires an app container")
                if name in {"cli", "runtime"}:
                    for key in ("get-task-allow", "task_for_pid-allow", "run-unsigned-code"):
                        require(entitlements.get(key) is True, f"{name}/{arch} missing {key}")
                if name == "cli":
                    for key in ("com.apple.frontboard.launchapplications", "com.apple.frontboard.debugapplications",
                                "com.apple.springboard.launchapplications", "com.apple.backboardd.launchapplications",
                                "com.apple.runningboard.assertions.frontboard", "com.apple.runningboard.process-state",
                                "com.apple.multitasking.unlimitedassertions", "com.apple.backboard.client"):
                        require(entitlements.get(key) is True, f"{name}/{arch} missing {key}")
                slices[arch] = {"entitlements": entitlements, "minimumIOS": minimum[1],
                                "linkedLibraries": links.splitlines()[1:]}
                print(f"Checked {relative} ({arch})")
            report["binaries"][name] = slices
        app = root / "Applications/HeaderDump.app"
        info = plistlib.loads((app / "Info.plist").read_bytes())
        require(info["CFBundleExecutable"] == "HeaderDump", "Wrong app executable")
        require(info["CFBundleIdentifier"] == metadata["Package"], "Wrong app bundle ID")
        require(info["CFBundleShortVersionString"] == metadata["Version"], "App/package version mismatch")
        require(info["MinimumOSVersion"] == "15.0", "Wrong minimum iOS")
        for locale in ("en", "zh-Hans"):
            strings = app / f"{locale}.lproj/Localizable.strings"
            require(strings.is_file() and strings.stat().st_size > 0, f"Missing {locale} UI")
            subprocess.run(["plutil", "-lint", str(strings)], check=True)
        for icon in ("AppIcon60x60@2x.png", "AppIcon60x60@3x.png", "AppIcon83.5x83.5@2x.png"):
            require((app / icon).read_bytes().startswith(b"\x89PNG\r\n\x1a\n"), f"Missing icon: {icon}")
        docs = root / "usr/share/doc/com.doimty.headerdump"
        requests = root / "usr/lib/hdump/requests"
        require(requests.is_dir() and not requests.is_symlink() and not (requests.stat().st_mode & 0o022),
                "FrontBoard request directory must be installed without group/other write access")
        source = json.loads((docs / "build-info.json").read_text())
        require(source.get("schemaVersion") == 1, "Unsupported build provenance schema")
        require(source.get("repository") == "https://github.com/doimty/HeaderDump", "Wrong source repository")
        require(re.fullmatch(r"[0-9a-f]{40}", source.get("commit", "")) is not None, "Missing source commit")
        require(isinstance(source.get("dirty"), bool), "Missing source workspace status")
        require(source.get("bundledIPSW") is True, "Release package must include ipsw")
        for tool in ("clang", "swift", "go"):
            require(isinstance(source.get("tools", {}).get(tool), str) and bool(source["tools"][tool]),
                    "Missing build tool provenance: " + tool)
        if args.expected_commit:
            require(source["commit"] == args.expected_commit and source["dirty"] is False,
                    "Package does not match the expected clean source commit")
        report["source"] = source
        require("MIT License" in (docs / "LICENSE").read_text(), "Missing HeaderDump license")
        require("非官方声明" in (docs / "README.zh-CN.md").read_text(), "Missing Chinese usage/independent notice")
        require((docs / "ipsw.LICENSE").stat().st_size > 0, "Missing upstream license")
        upstream = (docs / "ipsw.UPSTREAM").read_text()
        require("Tag: v3.1.600\n" in upstream, "Wrong ipsw tag")
        require("Commit: e05f48de3c182ac51c37c738d63c195f949aafaf\n" in upstream, "Wrong ipsw source commit")
        require("Patches: exact-class-dump-arch, ios-flat-applepushservice, ios-sdk-dyld-split, objc-header-write-errors\n" in upstream,
                "Missing ipsw compatibility patch provenance")
        inputs = Path(__file__).resolve().parents[1] / "third_party/ipsw/build-inputs.py"
        expected_inputs = run(sys.executable, str(inputs)).decode().strip()
        recorded_inputs = [line for line in upstream.splitlines() if line.startswith("Inputs-SHA256:")]
        require(recorded_inputs == [expected_inputs], "ipsw was built with different helper build inputs")
        report["ipswUpstream"] = upstream
        postinst = control / "postinst"
        require(bool(postinst.stat().st_mode & stat.S_IXUSR), "postinst is not executable")
        script = postinst.read_text()
        chown = script.find('chown root:wheel "$tool"')
        chmod = script.find('chmod 4755 "$tool"')
        require(0 <= chown < chmod, "postinst must chown before setting 4755")
        require('uicache -p "$app"' in script, "postinst does not register the app")
        subprocess.run(["/bin/sh", "-n", str(postinst)], check=True)
    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        args.report.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n")
    print(f"Package verified without device execution: {deb.name}\nSHA256 {report['sha256']}")


if __name__ == "__main__":
    main()
