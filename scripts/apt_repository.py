"""从已发布的 GitHub tag 资产生成 rootless / roothide 平面 APT 源。"""
import argparse
import bz2
from dataclasses import dataclass
from datetime import datetime, timezone
from email.utils import format_datetime
from functools import cmp_to_key
import gzip
import hashlib
import html
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
from urllib.parse import urlsplit

ROOT = Path(__file__).resolve().parents[1]
ARCHITECTURES = {"rootless": "iphoneos-arm64", "roothide": "iphoneos-arm64e"}
PACKAGE_ID = "com.gainey.fuckios"


def version_from_tag(tag):
    """Args: tag (str): Git 标签。Returns: str: 唯一且合法的 Debian 包版本。"""
    if not tag or "\n" in tag or "\r" in tag:
        raise ValueError("tag 不能为空或包含换行")
    candidate = tag[1:] if re.match(r"v[0-9]", tag) else tag
    candidate = re.sub(r"^(\d+\.\d+\.\d+)-(alpha|beta|rc|pre|dev)", r"\1~\2", candidate)
    if len(candidate) <= 150 and re.fullmatch(r"[0-9][A-Za-z0-9.+:~\-]*", candidate):
        result = subprocess.run(["dpkg", "--validate-version", candidate], capture_output=True)
        if result.returncode == 0:
            return candidate
    # 任意 tag 仍可发布；固定长度哈希避免字符替换碰撞和超长文件名。
    return "0~tag." + hashlib.sha256(tag.encode("utf-8")).hexdigest()


def parse_control(text):
    """Args: text (str): dpkg-deb 控制字段。Returns: dict[str, str]: 保留多行说明的元数据。"""
    fields, current = {}, None
    for line in text.splitlines():
        if line.startswith((" ", "\t")) and current:
            fields[current] += "\n" + line
            continue
        if not line:
            continue
        key, separator, value = line.partition(":")
        if not separator or not re.fullmatch(r"[A-Za-z0-9-]+", key) or key in fields:
            raise ValueError("无效或重复的 deb 控制字段")
        current = key
        fields[key] = value.strip()
    for key in ("Package", "Version", "Architecture", "Description"):
        if not fields.get(key):
            raise ValueError(f"deb 缺少 {key}")
    return fields


@dataclass(frozen=True)
class Package:
    """携带完整包元数据与原 tag；不修改已经构建和签名的 deb。"""
    path: Path
    control: dict
    tag: str

    @property
    def scheme(self):
        """Returns: str: 根据实际 Architecture 选择源目录。"""
        return next(name for name, arch in ARCHITECTURES.items() if arch == self.control["Architecture"])


def read_package(path, tag):
    """Args: path (Path): deb 文件；tag (str): 发布标签。Returns: Package: 经校验的完整插件包。"""
    control = parse_control(subprocess.check_output(["dpkg-deb", "-f", str(path)], text=True))
    if control["Package"] != PACKAGE_ID or control["Architecture"] not in ARCHITECTURES.values():
        raise ValueError(f"不支持的包或架构：{path.name}")
    if control["Version"] != version_from_tag(tag):
        raise ValueError(f"{tag} 与 deb 版本不一致：{control['Version']}")
    contents = subprocess.check_output(["dpkg-deb", "-c", str(path)], text=True)
    if "FuckiOSPrefs.bundle/FuckiOSPrefs" not in contents or not re.search(r"DynamicLibraries/FuckiOS\w+\.dylib", contents):
        raise ValueError(f"拒绝空骨架包：{path.name}")
    return Package(path, control, tag)


def download_releases(repository, directory):
    """Args: repository (str): GitHub 仓库；directory (Path): 临时下载目录。Returns: list[Package]: 所有已发布 tag 的完整包。"""
    pages = json.loads(subprocess.check_output(["gh", "api", "--paginate", "--slurp",
        f"repos/{repository}/releases?per_page=100"], text=True))
    packages = []
    for release in (release for page in pages for release in page):
        if release.get("draft"):
            continue
        tag = release["tag_name"]
        selected = {}
        for asset in release.get("assets", []):
            name = asset["name"]
            match = re.fullmatch(r"com\.gainey\.fuckios_[A-Za-z0-9.+:~\-]+_(iphoneos-arm64e?)\.deb", name)
            if match:
                if match[1] in selected:
                    raise ValueError(f"{tag} 同架构存在多个完整包")
                selected[match[1]] = asset
        # tag 的 Release 必须完整包含两套环境；下载失败不部署，线上旧源不受影响。
        if set(selected) != set(ARCHITECTURES.values()):
            raise ValueError(f"{tag} 缺少 rootless 或 roothide 完整 deb")
        destination = directory / str(release["id"])
        destination.mkdir()
        for architecture, asset in selected.items():
            subprocess.run(["gh", "release", "download", "--repo", repository, "--pattern", asset["name"],
                "--dir", str(destination), "--", tag], check=True)
            path = destination / asset["name"]
            if path.stat().st_size != asset["size"]:
                raise ValueError(f"资产长度不符：{asset['name']}")
            digest = asset.get("digest")
            if digest and digest.startswith("sha256:") and hashlib.sha256(path.read_bytes()).hexdigest() != digest[7:]:
                raise ValueError(f"资产校验和不符：{asset['name']}")
            package = read_package(path, tag)
            if package.control["Architecture"] != architecture:
                raise ValueError(f"资产名与实际架构不符：{asset['name']}")
            packages.append(package)
    return packages


def compare_packages(first, second):
    """Args: first/second (Package): 待排序包。Returns: int: 按 Debian 版本降序排序。"""
    a, b = first.control["Version"], second.control["Version"]
    if a == b:
        return 0
    return -1 if subprocess.run(["dpkg", "--compare-versions", a, "gt", b]).returncode == 0 else 1


def write_repository(packages, output, base_url, now=None):
    """Args: packages (list[Package]): 已验证包；output (Path): 新输出目录；base_url (str): Pages URL；now (datetime): 测试时间。Returns: dict: 发布清单。"""
    url = urlsplit(base_url)
    if url.scheme != "https" or not url.netloc or url.query or url.fragment:
        raise ValueError("源地址必须是无查询参数的 HTTPS URL")
    if output.exists() and any(output.iterdir()):
        raise ValueError("输出目录必须为空，避免混入旧索引")
    grouped = {scheme: [] for scheme in ARCHITECTURES}
    seen = {}
    for package in packages:
        key = tuple(package.control[name] for name in ("Package", "Version", "Architecture"))
        digest = hashlib.sha256(package.path.read_bytes()).hexdigest()
        if key in seen:
            if seen[key] != digest:
                raise ValueError(f"相同包版本包含不同内容：{key}")
            continue
        seen[key] = digest
        grouped[package.scheme].append((package, digest))
    output.mkdir(parents=True, exist_ok=True)
    (output / ".nojekyll").touch()
    manifest = {"url": base_url.rstrip("/") + "/", "tags": sorted({p.tag for p in packages}), "schemes": {}}
    now = now or datetime.now(timezone.utc)
    for scheme, arch in ARCHITECTURES.items():
        directory = output / scheme
        (directory / "pool").mkdir(parents=True)
        entries, versions = [], []
        for package, digest in sorted(grouped[scheme], key=cmp_to_key(lambda a, b: compare_packages(a[0], b[0]))):
            data = package.path.read_bytes()
            filename = f"pool/{digest}.deb"
            shutil.copyfile(package.path, directory / filename)
            fields = {key: value for key, value in package.control.items() if key not in ("Filename", "Size", "MD5sum", "SHA256", "SHA512")}
            fields.update(Filename=filename, Size=str(len(data)), MD5sum=hashlib.md5(data).hexdigest(),
                          SHA256=digest, SHA512=hashlib.sha512(data).hexdigest())
            entries.append("\n".join(f"{key}: {value}" for key, value in fields.items()) + "\n\n")
            versions.append(package.control["Version"])
        index = "".join(entries).encode("utf-8")
        (directory / "Packages").write_bytes(index)
        (directory / "Packages.gz").write_bytes(gzip.compress(index, mtime=0))
        (directory / "Packages.bz2").write_bytes(bz2.compress(index))
        lines = ["Origin: FuckiOS", f"Label: FuckiOS {scheme}", "Suite: stable", f"Codename: fuckios-{scheme}",
            "Version: 1", f"Architectures: {arch}", "Components: main", "Description: FuckiOS jailbreak tweaks",
            "Date: " + format_datetime(now, usegmt=True), "Acquire-By-Hash: no"]
        for field, algorithm in (("MD5Sum", hashlib.md5), ("SHA256", hashlib.sha256), ("SHA512", hashlib.sha512)):
            lines.append(field + ":")
            for name in ("Packages", "Packages.gz", "Packages.bz2"):
                data = (directory / name).read_bytes()
                lines.append(f" {algorithm(data).hexdigest()} {len(data)} {name}")
        (directory / "Release").write_text("\n".join(lines) + "\n")
        manifest["schemes"][scheme] = {"architecture": arch, "versions": versions, "packageCount": len(versions)}
    page = (ROOT / "Repo/index.html").read_text()
    for scheme in ARCHITECTURES:
        source = base_url.rstrip("/") + f"/{scheme}/"
        page = page.replace("{{" + scheme.upper() + "_URL}}", html.escape(source, quote=True))
    (output / "index.html").write_text(page)
    (output / "repository.json").write_text(json.dumps(manifest, ensure_ascii=False, indent=2) + "\n")
    return manifest


def main():
    """Returns: None: 按子命令生成 tag 版本或发布源。"""
    parser = argparse.ArgumentParser(description=__doc__)
    subcommands = parser.add_subparsers(dest="command", required=True)
    version = subcommands.add_parser("version")
    version.add_argument("--tag", required=True)
    build = subcommands.add_parser("build")
    build.add_argument("--repository", required=True)
    build.add_argument("--base-url", required=True)
    build.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    if args.command == "version":
        print(version_from_tag(args.tag))
        return
    with tempfile.TemporaryDirectory(prefix="fuckios-release-assets-") as temporary:
        packages = download_releases(args.repository, Path(temporary))
        manifest = write_repository(packages, args.output, args.base_url)
    print(json.dumps(manifest, ensure_ascii=False))


if __name__ == "__main__":
    main()
