"""检查源码结构和打包配置，不依赖本机 Theos。"""
from pathlib import Path
import hashlib
import json
import plistlib
import subprocess
import tempfile
import zipfile

root = Path(__file__).resolve().parents[1]
for path in root.glob("Modules/**/*.plist"):
    subprocess.run(["plutil", "-lint", str(path)], check=True)
for path in root.glob("Prefs/**/*.plist"):
    subprocess.run(["plutil", "-lint", str(path)], check=True)
subprocess.run(["sh", "-n", str(root / "layout/DEBIAN/postinst")], check=True)
subprocess.run(["bash", "-n", str(root / "Tests/run.sh")], check=True)
subprocess.run(["bash", "-n", str(root / "Modules/AppJump/Tests/run.sh")], check=True)
subprocess.run(["bash", "-n", str(root / "Modules/NotiFilter/Tests/run.sh")], check=True)
subprocess.run(["bash", "-n", str(root / "Modules/AdFilter/Tests/run.sh")], check=True)
subprocess.run(["bash", "-n", str(root / "Modules/Dynamic/Tests/run.sh")], check=True)
for directory in (root / "Common", root / "Prefs", root / "Modules"):
    for path in directory.rglob("*"):
        if path.suffix in {".h", ".m", ".xm"}:
            text = path.read_text()
            assert "com.gainey.fuckclip" not in text, f"旧插件通知残留：{path}"
            assert "FuckClip.Config" not in text, f"旧插件配置残留：{path}"
for path in (root / "Common").glob("*.h"):
    assert "Modules/" not in path.read_text(), f"公共层反向引用：{path}"
modules = [path for path in (root / "Modules").iterdir() if path.is_dir()]
for module in modules:
    for path in module.rglob("*"):
        if path.suffix in {".h", ".m", ".xm"}:
            for other in modules:
                if other != module:
                    assert f"{other.name}/" not in path.read_text(), f"模块间禁止互相依赖：{path}"
assert "UIKit" not in (root / "Modules/Clipboard/Daemon/Makefile").read_text().split("_FRAMEWORKS =", 1)[1]
resources = root / "Modules/AdFilter/Resources"
manifest = json.loads((resources / "Sources.json").read_text())
builtin = (resources / "BuiltinDomains.txt").read_bytes()
domains = builtin.decode().splitlines()
assert domains == sorted(set(domains)) and len(domains) == manifest["domainCount"]
assert hashlib.sha256(builtin).hexdigest() == manifest["sha256"]
with zipfile.ZipFile(resources / "RuleSources.zip") as archive:
    for source in manifest["sources"]:
        assert any(hashlib.sha256(archive.read(name)).hexdigest() == source["sha256"] for name in archive.namelist())
with tempfile.TemporaryDirectory(prefix="fuckios-rules-check-") as temporary:
    import shutil
    shutil.copyfile(resources / "RuleSources.zip", Path(temporary) / "RuleSources.zip")
    subprocess.run(["python3", str(root / "scripts/update_adfilter_rules.py"), "--offline", "--resources", temporary], check=True)
    for name in ("BuiltinDomains.txt", "Sources.json"):
        assert (Path(temporary) / name).read_bytes() == (resources / name).read_bytes(), f"规则离线重建不同：{name}"
assert len((resources / "Licenses/CC-BY-3.0.txt").read_bytes()) > 1000
print("PASS: plist, shell syntax, module isolation, dependency direction and reproducible rule sources/licenses")
