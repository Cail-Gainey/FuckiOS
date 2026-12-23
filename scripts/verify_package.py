"""校验 CI 产物的路径、注入范围、架构、签名与唯一设置入口。"""
import argparse
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import tempfile

parser = argparse.ArgumentParser()
parser.add_argument("scheme", choices=["rootless", "roothide"])
parser.add_argument("--empty", action="store_true")
parser.add_argument("--modules", nargs="*", choices=["Clipboard", "AppJump", "NotiFilter", "AdFilter", "Dynamic"], default=["Clipboard", "AppJump", "NotiFilter", "AdFilter", "Dynamic"])
args = parser.parse_args()
modules = [] if args.empty else args.modules
expected_arch = "iphoneos-arm64" if args.scheme == "rootless" else "iphoneos-arm64e"
packages = list(Path("packages").glob(f"*_{expected_arch}.deb"))
assert len(packages) == 1, f"Expected exactly one {expected_arch} package: {packages}"
deb = packages[0]
assert subprocess.check_output(["dpkg-deb", "-f", str(deb), "Architecture"], text=True).strip() == expected_arch
if os.environ.get("PACKAGE_VERSION"):
    assert subprocess.check_output(["dpkg-deb", "-f", str(deb), "Version"], text=True).strip() == os.environ["PACKAGE_VERSION"], "Tag and package version differ"
with tempfile.TemporaryDirectory(prefix="fuckios-package-") as temporary:
    extracted = Path(temporary)
    subprocess.run(["dpkg-deb", "-x", str(deb), temporary], check=True)
    subprocess.run(["dpkg-deb", "--control", str(deb), str(extracted / "DEBIAN")], check=True)
    postinst = extracted / "DEBIAN/postinst"
    assert postinst.stat().st_mode & 0o111, "Post-install script is not executable"
    assert postinst.read_bytes() == (Path(__file__).resolve().parents[1] / "layout/DEBIAN/postinst").read_bytes(), "Package contains an outdated post-install script"
    base = extracted / "var/jb" if args.scheme == "rootless" else extracted
    assert not (base / "var/jb").exists(), "Duplicated or invalid jailbreak prefix"
    library = base / "Library"
    bundles = list(library.glob("PreferenceBundles/*.bundle"))
    assert [p.name for p in bundles] == ["FuckiOSPrefs.bundle"]
    entries = list(library.glob("PreferenceLoader/Preferences/*.plist"))
    assert [p.name for p in entries] == ["FuckiOSPrefs.plist"]
    binaries = [bundles[0] / "FuckiOSPrefs"]
    tweaks = list(library.glob("MobileSubstrate/DynamicLibraries/*.dylib"))
    module_binaries = {"Clipboard": ["FuckiOSClipboardDaemon.dylib", "FuckiOSClipboardUI.dylib"],
                       "AppJump": ["FuckiOSAppJump.dylib"], "NotiFilter": ["FuckiOSNotiFilter.dylib"], "AdFilter": ["FuckiOSAdFilter.dylib"], "Dynamic": ["FuckiOSDynamic.dylib"]}
    expected = {name for module in modules for name in module_binaries[module]}
    assert {p.name for p in tweaks} == expected, f"Unexpected tweaks: {[p.name for p in tweaks]}"
    for binary in tweaks:
        filtering = plistlib.loads(binary.with_suffix(".plist").read_bytes())["Filter"]
        if "Daemon" in binary.name:
            assert filtering == {"Executables": ["pasted"]}
            linkage = subprocess.check_output(["otool", "-L", str(binary)], text=True)
            assert "UIKit.framework" not in linkage
        elif "AdFilter" in binary.name:
            assert filtering == {"Bundles": ["com.apple.UIKit"]}
        else:
            assert filtering == {"Bundles": ["com.apple.springboard"]}
    resources = library / "Application Support/FuckiOS/AdFilter"
    if "AdFilter" in modules:
        source_root = Path(__file__).resolve().parents[1] / "Modules/AdFilter/Resources"
        for original in source_root.rglob("*"):
            if original.is_file():
                assert (resources / original.relative_to(source_root)).read_bytes() == original.read_bytes(), f"Incorrect AdFilter resource: {original.name}"
        assert (resources / "update_adfilter_rules.py").is_file(), "Missing rule source rebuild script"
    else:
        assert not resources.exists(), "Excluded AdFilter leaves resources behind"
    binaries += tweaks
    for binary in binaries:
        raw = binary.read_bytes()
        magic, count = struct.unpack_from(">II", raw)
        assert magic == 0xCAFEBABE and count == 2, f"Expected universal arm64/arm64e: {binary}"
        subtypes = set()
        for index in range(count):
            cpu, subtype, offset, size, alignment = struct.unpack_from(">IIIII", raw, 8 + index * 20)
            assert cpu == 0x0100000C
            subtypes.add(subtype)
        assert subtypes == {0, 0x80000002}, f"Unexpected ABI: {subtypes}"
        subprocess.run(["codesign", "--verify", "--strict", "--verbose=2", str(binary)], check=True)
        metadata = subprocess.run(["codesign", "-d", "--verbose=4", str(binary)], capture_output=True, text=True, check=True).stderr
        assert "Signature=adhoc" in metadata and "sha256" in metadata
print(f"PASS: {args.scheme} {'empty' if args.empty else 'full'} package")
