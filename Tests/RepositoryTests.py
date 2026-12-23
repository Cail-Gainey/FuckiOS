"""验证真实 Debian 版本排序、APT 索引完整性和 GitHub Release 资产选择。"""
import bz2
from datetime import datetime, timezone
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[1]
SPEC = importlib.util.spec_from_file_location("apt_repository", ROOT / "scripts/apt_repository.py")
repo = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = repo
SPEC.loader.exec_module(repo)


class RepositoryTests(unittest.TestCase):
    """以临时文件验证分发元数据，不构建或安装插件 deb。"""
    def setUp(self):
        """Returns: None: 创建各用例独立目录。"""
        self.temporary = tempfile.TemporaryDirectory(prefix="fuckios-repository-tests-")
        self.directory = Path(self.temporary.name)
        self.addCleanup(self.temporary.cleanup)

    def package(self, version="1.0.0", architecture="iphoneos-arm64e", content=b"test-deb"):
        """Args: version/architecture/content: 测试包元数据与字节。Returns: Package: 已验证层的夹具。"""
        path = self.directory / (hashlib.sha256(content).hexdigest() + ".deb")
        path.write_bytes(content)
        return repo.Package(path, {"Package": repo.PACKAGE_ID, "Name": "FuckiOS", "Version": version,
            "Architecture": architecture, "Description": "First line\n Second line", "Depends": "preferenceloader"}, "v" + version)

    def test_tag_versions_and_upgrade_order(self):
        """Returns: None: 验证规范版本、预发布升级和任意 tag 的无碰撞编码。"""
        self.assertEqual(repo.version_from_tag("v1.2.3"), "1.2.3")
        self.assertEqual(repo.version_from_tag("v1.2.3-rc.1"), "1.2.3~rc.1")
        self.assertEqual(repo.version_from_tag("2026.12.23"), "2026.12.23")
        self.assertNotEqual(repo.version_from_tag("release/foo"), repo.version_from_tag("release.foo"))
        for tag in ("next", "测试版本", "release/next"):
            self.assertEqual(subprocess.run(["dpkg", "--validate-version", repo.version_from_tag(tag)]).returncode, 0)
        self.assertEqual(subprocess.run(["dpkg", "--compare-versions", "1.2.3~rc.1", "lt", "1.2.3"]).returncode, 0)
        with self.assertRaises(ValueError):
            repo.version_from_tag("bad\ntag")

    def test_control_fields_and_continuations(self):
        """Returns: None: 验证真实 dpkg 控制字段格式及重复字段拒绝。"""
        text = "Package: com.gainey.fuckios\nVersion: 1.0.0\nArchitecture: iphoneos-arm64e\nDescription: first\n second\n"
        self.assertEqual(repo.parse_control(text)["Description"], "first\n second")
        with self.assertRaises(ValueError):
            repo.parse_control(text + "Version: 2.0.0\n")
        with self.assertRaises(ValueError):
            repo.parse_control("Package: missing.fields\n")

    def test_indices_architecture_versions_and_hashes(self):
        """Returns: None: 每个索引文件可解压、每个包可定位、Release 校验和准确。"""
        output = self.directory / "site"
        packages = [self.package("1.0.0", content=b"old"), self.package("1.1.0", content=b"new"),
                    self.package("1.1.0", "iphoneos-arm64", b"rootless")]
        manifest = repo.write_repository(packages, output, "https://example.test/FuckiOS", datetime(2026, 12, 23, tzinfo=timezone.utc))
        self.assertEqual(manifest["packageCount"], 3)
        self.assertEqual(manifest["architectures"], list(repo.ARCHITECTURES.values()))
        self.assertEqual([entry["version"] for entry in manifest["packages"]], ["1.1.0", "1.1.0", "1.0.0"])
        self.assertTrue((output / ".nojekyll").exists())
        page = (output / "index.html").read_text()
        self.assertIn("https://example.test/FuckiOS/", page)
        self.assertNotIn("/roothide/", page)
        self.assertNotIn("/rootless/", page)
        self.assertFalse((output / "roothide").exists())
        self.assertFalse((output / "rootless").exists())
        index = (output / "Packages").read_bytes()
        self.assertEqual(gzip.decompress((output / "Packages.gz").read_bytes()), index)
        self.assertEqual(bz2.decompress((output / "Packages.bz2").read_bytes()), index)
        names = set()
        for stanza in index.decode().strip().split("\n\n"):
            fields = repo.parse_control(stanza)
            scheme = next(key for key, arch in repo.ARCHITECTURES.items() if arch == fields["Architecture"])
            self.assertEqual(fields["Name"], "FuckiOS-" + {"rootless": "Rootless", "roothide": "RootHide"}[scheme])
            self.assertTrue(fields["Filename"].endswith("-" + scheme + ".deb"))
            names.add(fields["Name"])
            data = (output / fields["Filename"]).read_bytes()
            self.assertEqual(int(fields["Size"]), len(data))
            self.assertEqual(fields["SHA256"], hashlib.sha256(data).hexdigest())
            self.assertEqual(fields["MD5sum"], hashlib.md5(data).hexdigest())
            self.assertEqual(fields["Description"], "First line\n Second line")
            self.assertEqual(fields["Package"], repo.PACKAGE_ID)
        self.assertEqual(names, {"FuckiOS-Rootless", "FuckiOS-RootHide"})
        release = (output / "Release").read_text()
        self.assertIn("Architectures: " + " ".join(repo.ARCHITECTURES.values()), release)
        for filename in ("Packages", "Packages.gz", "Packages.bz2"):
            data = (output / filename).read_bytes()
            self.assertIn(f" {hashlib.sha256(data).hexdigest()} {len(data)} {filename}\n", release)

    def test_empty_source_and_duplicate_integrity(self):
        """Returns: None: 无 tag 仍生成有效源，相同版本不同内容不能部署。"""
        output = self.directory / "empty"
        manifest = repo.write_repository([], output, "https://example.test/repo/")
        self.assertEqual(manifest["tags"], [])
        self.assertEqual((output / "Packages").read_bytes(), b"")
        self.assertEqual(gzip.decompress((output / "Packages.gz").read_bytes()), b"")
        first = self.package(content=b"same")
        result = repo.write_repository([first, first], self.directory / "deduplicated", "https://example.test/repo")
        self.assertEqual(result["packageCount"], 1)
        with self.assertRaises(ValueError):
            repo.write_repository([first, self.package(content=b"different")], self.directory / "invalid", "https://example.test/repo")
        self.assertFalse((self.directory / "invalid").exists())
        with self.assertRaises(ValueError):
            repo.write_repository([], output, "https://example.test/repo")

    def test_package_identity_version_and_full_bundle(self):
        """Returns: None: 拒绝版本错配、错误架构和空骨架包。"""
        package = self.package()
        control = "\n".join(f"{key}: {value}" for key, value in package.control.items())
        contents = "Library/PreferenceBundles/FuckiOSPrefs.bundle/FuckiOSPrefs\nLibrary/MobileSubstrate/DynamicLibraries/FuckiOSAdFilter.dylib\n"
        with patch.object(repo.subprocess, "check_output", side_effect=[control, contents]):
            self.assertEqual(repo.read_package(package.path, "v1.0.0").scheme, "roothide")
        with patch.object(repo.subprocess, "check_output", return_value=control):
            with self.assertRaises(ValueError):
                repo.read_package(package.path, "v2.0.0")
        with patch.object(repo.subprocess, "check_output", side_effect=[control, "only preference bundle"]):
            with self.assertRaises(ValueError):
                repo.read_package(package.path, "v1.0.0")

    def test_release_downloads_both_architectures_and_checks_digests(self):
        """Returns: None: 分页发布列表只接收完整架构对，校验失败时停止生成。"""
        assets = [{"name": f"com.gainey.fuckios_1.0.0_{architecture}.deb", "size": 3,
                   "digest": "sha256:" + hashlib.sha256(b"deb").hexdigest()} for architecture in repo.ARCHITECTURES.values()]
        release = {"id": 12, "tag_name": "v1.0.0", "draft": False, "assets": assets}
        original_run = subprocess.run
        def run(command, **kwargs):
            """Args: command (list): CLI 参数。Returns: CompletedProcess: 写入隔离下载内容。"""
            if command[0] != "gh":
                return original_run(command, **kwargs)
            destination = Path(command[command.index("--dir") + 1])
            name = command[command.index("--pattern") + 1]
            (destination / name).write_bytes(b"deb")
            return subprocess.CompletedProcess(command, 0)
        with patch.object(repo.subprocess, "check_output", return_value=json.dumps([[release]])), \
             patch.object(repo.subprocess, "run", side_effect=run), \
             patch.object(repo, "read_package", side_effect=lambda path, tag: repo.Package(path,
                 {"Architecture": "iphoneos-arm64e" if path.name.endswith("arm64e.deb") else "iphoneos-arm64"}, tag)):
            downloaded = repo.download_releases("owner/repo", self.directory)
        self.assertEqual(len(downloaded), 2)
        release["assets"] = assets[:1]
        with patch.object(repo.subprocess, "check_output", return_value=json.dumps([[release]])):
            with self.assertRaises(ValueError):
                repo.download_releases("owner/repo", self.directory)
        release["assets"] = assets
        assets[0]["digest"] = "sha256:" + "0" * 64
        with tempfile.TemporaryDirectory() as directory, \
             patch.object(repo.subprocess, "check_output", return_value=json.dumps([[release]])), \
             patch.object(repo.subprocess, "run", side_effect=run):
            with self.assertRaises(ValueError):
                repo.download_releases("owner/repo", Path(directory))


if __name__ == "__main__":
    unittest.main(verbosity=2)
