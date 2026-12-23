"""从固定版本的三方源生成内置域名、来源清单和可离线重建的原始快照。"""
import argparse
import hashlib
import ipaddress
import json
from pathlib import Path
import re
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[1]
RESOURCES = ROOT / "Modules/AdFilter/Resources"
SOURCES = [
    ("AdAway", "AdAway/adaway.github.io", "40757f166b5d1534e67400b5b93f5c822ae84319", "hosts.txt", "CC-BY-3.0"),
    ("AdGuard Mobile", "AdguardTeam/AdguardFilters", "df7bbe8cfc39947f3121d5b0b06bb58d3fa73dcf", "MobileFilter/sections/adservers.txt", "GPL-3.0"),
    ("anti-AD", "privacy-protection-tools/anti-AD", "568fffbc73977d66a78767d534364bc83240f569", "anti-ad-domains.txt", "MIT"),
]


def normalized_domain(value):
    """Args: value (str): 纯域名。Returns: str | None: 合法小写域名。"""
    value = value.lower()
    if value.endswith("."):
        value = value[:-1]
    if len(value) > 253 or "." not in value:
        return None
    try:
        ipaddress.ip_address(value)
        return None
    except ValueError:
        pass
    labels = value.split(".")
    if not all(re.fullmatch(r"[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?", label) for label in labels):
        return None
    return value if re.search(r"[a-z]", labels[-1]) else None


def domains_from_text(text):
    """Args: text (str): hosts、纯域名或简单 ABP 规则。Returns: set[str]: 有效封锁域名。"""
    domains = set()
    for raw in text.splitlines():
        line = raw.strip().lstrip("\ufeff")
        if not line or line.startswith(("#", "!", "[", "@@")):
            continue
        comment = line.find("#")
        if comment > 0 and not line[comment - 1].isspace():
            continue
        if line.startswith("||"):
            # 路径、options 和例外无法保持语义，直接跳过。
            if not line.endswith("^"):
                continue
            candidates = [line[2:-1]]
        else:
            words = line.split("#", 1)[0].split()
            if len(words) > 1:
                if words[0] not in ("0.0.0.0", "127.0.0.1", "::", "::1"):
                    continue
                candidates = words[1:]
            else:
                candidates = words
        for candidate in candidates:
            domain = normalized_domain(candidate)
            if domain:
                domains.add(domain)
    return domains


def generate(offline=False):
    """Args: offline (bool): 使用随包原始快照。Returns: None: 写入域名与来源清单。"""
    RESOURCES.mkdir(parents=True, exist_ok=True)
    snapshot_path = RESOURCES / "RuleSources.zip"
    payloads = {}
    if offline:
        with zipfile.ZipFile(snapshot_path) as archive:
            payloads = {name: archive.read(name) for name in archive.namelist()}
    merged, manifest = set(), []
    for index, (name, repository, revision, path, license_id) in enumerate(SOURCES):
        url = f"https://raw.githubusercontent.com/{repository}/{revision}/{path}"
        filename = f"{index}-{path.rsplit('/', 1)[-1]}"
        data = payloads[filename] if offline else urllib.request.urlopen(url, timeout=30).read()
        payloads[filename] = data
        domains = domains_from_text(data.decode("utf-8"))
        if not domains:
            raise ValueError(f"规则源为空：{name}")
        merged.update(domains)
        manifest.append(dict(name=name, url=url, revision=revision, license=license_id,
                             sha256=hashlib.sha256(data).hexdigest(), domainCount=len(domains)))
    output = ("\n".join(sorted(merged)) + "\n").encode("utf-8")
    (RESOURCES / "BuiltinDomains.txt").write_bytes(output)
    (RESOURCES / "Sources.json").write_text(json.dumps(dict(snapshotDate="2026-12-23", sources=manifest,
        domainCount=len(merged), sha256=hashlib.sha256(output).hexdigest()), ensure_ascii=False, indent=2) + "\n")
    if not offline:
        with zipfile.ZipFile(snapshot_path, "w", compression=zipfile.ZIP_DEFLATED) as archive:
            for name, data in payloads.items():
                info = zipfile.ZipInfo(name, date_time=(2026, 12, 23, 0, 0, 0))
                info.compress_type = zipfile.ZIP_DEFLATED
                archive.writestr(info, data)
    print(f"PASS: {len(merged)} unique built-in domains")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--resources", type=Path, default=RESOURCES)
    args = parser.parse_args()
    RESOURCES = args.resources
    generate(args.offline)
