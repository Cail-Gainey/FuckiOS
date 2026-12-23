"""检查源码结构和打包配置，不依赖本机 Theos。"""
from pathlib import Path
import plistlib
import subprocess

root = Path(__file__).resolve().parents[1]
for path in root.glob("Modules/**/*.plist"):
    subprocess.run(["plutil", "-lint", str(path)], check=True)
for path in root.glob("Prefs/**/*.plist"):
    subprocess.run(["plutil", "-lint", str(path)], check=True)
subprocess.run(["sh", "-n", str(root / "layout/DEBIAN/postinst")], check=True)
subprocess.run(["bash", "-n", str(root / "Tests/run.sh")], check=True)
subprocess.run(["bash", "-n", str(root / "Modules/AppJump/Tests/run.sh")], check=True)
subprocess.run(["bash", "-n", str(root / "Modules/NotiFilter/Tests/run.sh")], check=True)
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
print("PASS: plist, shell syntax, isolated configuration and dependency direction")
