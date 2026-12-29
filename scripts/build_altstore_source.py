#!/usr/bin/env python3
"""从 GitHub Release 生成 AltStore / SideStore / TrollApps 兼容的软件源 JSON。

用法：
  python scripts/build_altstore_source.py            # 生成到仓库根 altstore-source.json
  python scripts/build_altstore_source.py --check    # 只打印，不写文件
  python scripts/build_altstore_source.py --public   # 不用 gh，走匿名 REST（本地无凭证时）

依赖 gh CLI（已登录，或 CI 里带 GH_TOKEN）；--public 模式只依赖网络。

每个 version 都带 buildVersion（= IPA 内 CFBundleVersion）。AltStore / SideStore
按这个字段判断「有没有新版本」，缺失会被当成 0，表现为「永远已是最新」。
buildVersion 从 tag 对应的 JiheDrive/Info.plist 读取；读不到就告警并以退出码 1 结束，
不允许生成缺字段的源。
"""
from __future__ import annotations

import argparse
import json
import plistlib
import re
import subprocess
import sys
import urllib.error
import urllib.request
from pathlib import Path

REPO = "85162262/ZEENO"
BRANCH = "main"
RAW = f"https://raw.githubusercontent.com/{REPO}/{BRANCH}"
OUT = Path(__file__).resolve().parent.parent / "altstore-source.json"

BUNDLE_ID = "local.zynpj.jihe"
TINT = "#0A84FF"

# 2.1.35 / 2.1.36 的 Widget 扩展 Info.plist 缺 CFBundleExecutable 与
# CFBundlePackageType，TrollStore 走 ldid -s 递归签名会在 .appex 上失败（报 175），
# 这两个包不要再出现在源里。2.1.37 起已修好。
MIN_VERSION = (1, 0, 0)

_BUILD_CACHE: dict[str, str] = {}


def gh(*args: str) -> str:
    return subprocess.run(["gh", *args], capture_output=True, text=True, check=True).stdout


def http_get(url: str, timeout: int = 20) -> bytes:
    req = urllib.request.Request(url, headers={"User-Agent": "zynpj-source-builder"})
    token = None
    try:
        token = subprocess.run(["gh", "auth", "token"], capture_output=True, text=True, check=False).stdout.strip()
    except Exception:
        token = None
    if token:
        req.add_header("Authorization", f"Bearer {token}")
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read()


def semver_key(tag: str):
    nums = [int(n) for n in re.findall(r"\d+", tag)[:4]]
    while len(nums) < 4:
        nums.append(0)
    return tuple(nums)


def summarize(body: str, limit: int = 200) -> str:
    """把 Release 正文压成一段适合在源里展示的短文案。"""
    picked = []
    for raw in body.splitlines():
        line = raw.strip()
        if not line or line.startswith(("#", "|", "```", "---", ">", "!")):
            continue
        line = re.sub(r"[*`]", "", line)
        if line:
            picked.append(line)
        if sum(len(x) for x in picked) > limit:
            break
    text = " ".join(picked)
    return text[:limit] + ("…" if len(text) > limit else "")


def build_number(tag: str) -> str | None:
    """读取该 tag 的 JiheDrive/Info.plist 里的 CFBundleVersion。"""
    if tag in _BUILD_CACHE:
        return _BUILD_CACHE[tag]
    url = f"https://raw.githubusercontent.com/{REPO}/{tag}/JiheDrive/Info.plist"
    try:
        text = http_get(url).decode("utf-8", "replace")
    except urllib.error.HTTPError as error:
        print(f"  ! {tag}: 取 Info.plist 失败 HTTP {error.code}", file=sys.stderr)
        return None
    except Exception as error:  # noqa: BLE001
        print(f"  ! {tag}: 取 Info.plist 失败 {error}", file=sys.stderr)
        return None
    match = re.search(r"<key>CFBundleVersion</key>\s*<string>([0-9]+)</string>", text)
    value = match.group(1) if match else None
    if value is None:
        # Xcode 工程可能把 Info.plist 转成二进制 plist，正则读不到时用 plistlib 兜底。
        try:
            raw = plistlib.loads(text.encode("utf-8", "surrogateescape")) if text.startswith("bplist") else None
        except Exception:
            raw = None
        if raw is None:
            try:
                raw = plistlib.loads(http_get(url))
            except Exception:
                raw = None
        if isinstance(raw, dict) and raw.get("CFBundleVersion") is not None:
            value = str(raw.get("CFBundleVersion"))
    if not value:
        print(f"  ! {tag}: Info.plist 里没有 CFBundleVersion", file=sys.stderr)
        return None
    _BUILD_CACHE[tag] = value
    return value


def collect_gh() -> list[dict]:
    releases = json.loads(
        gh("release", "list", "--repo", REPO, "--limit", "60",
           "--json", "tagName,publishedAt,isPrerelease,isDraft")
    )
    out = []
    for rel in releases:
        if rel["isDraft"] or rel["isPrerelease"]:
            continue
        tag = rel["tagName"]
        if not tag.startswith("v"):
            continue
        detail = json.loads(gh("release", "view", tag, "--repo", REPO,
                               "--json", "assets,body,publishedAt"))
        ipa = next((a for a in detail["assets"] if a["name"].endswith(".ipa")), None)
        if not ipa:
            continue
        out.append(_entry(tag, detail.get("publishedAt") or rel["publishedAt"],
                          detail.get("body") or "", ipa["url"], ipa["size"]))
    return out


def collect_public() -> list[dict]:
    payload = json.loads(http_get(f"https://api.github.com/repos/{REPO}/releases?per_page=60").decode("utf-8"))
    out = []
    for rel in payload:
        if rel.get("draft") or rel.get("prerelease"):
            continue
        tag = rel.get("tag_name") or ""
        if not tag.startswith("v"):
            continue
        ipa = next((a for a in rel.get("assets", []) if a["name"].endswith(".ipa")), None)
        if not ipa:
            continue
        out.append(_entry(tag, rel.get("published_at") or "", rel.get("body") or "",
                          ipa["browser_download_url"], ipa["size"]))
    return out


def _entry(tag: str, date: str, body: str, url: str, size: int) -> dict:
    version = tag.lstrip("v")
    build = build_number(tag)
    if build is None:
        raise SystemExit(f"{tag} 缺少 buildVersion（Info.plist 读不到 CFBundleVersion），拒绝生成源")
    return {
        "version": version,
        "buildVersion": build,
        "date": date,
        "localizedDescription": summarize(body) or f"ZEENO {version}",
        "downloadURL": url,
        "size": size,
        "minOSVersion": "16.0",
    }


def collect(public: bool) -> list[dict]:
    out = collect_public() if public else collect_gh()
    out.sort(key=lambda v: semver_key(v["version"]), reverse=True)
    out = [v for v in out if semver_key(v["version"]) >= MIN_VERSION]
    return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--check", action="store_true")
    ap.add_argument("--public", action="store_true", help="用匿名 REST 代替 gh CLI")
    args = ap.parse_args()

    versions = collect(args.public)
    if not versions:
        print("没有找到带 .ipa 的 Release")
        return 1

    missing = [v["version"] for v in versions if not v.get("buildVersion")]
    if missing:
        print(f"以下版本缺 buildVersion：{missing}")
        return 1

    source = {
        "name": "ZEENO",
        "subtitle": "极核 AE5i Pro · CarPlay 投屏与仪表推流",
        "description": (
            "ZEENO是给极核 AE5i Pro 做的 CarPlay 接收端与仪表推流工具：\n\n"
            "· 手机当 CarPlay 车机，画面经 Wi-Fi 推到极核仪表（1024×600）\n"
            "· 手机端实时预览车机画面，点按画面等于触摸车机\n"
            "· 应用市场：红果短剧 / 抖音（手机搜索并投屏） / 小游戏 / 天气 / WorkBuddy\n"
            "· 把件（旋钮）映射、车况与 BMS 数据、融合仪表副屏\n"
            "· 我的：OTA升级（10086）/ 固件下载（AE5i V299）/ 系统诊断\n\n"
            "未签名 IPA，需 TrollStore、AltStore Classic 或 SideStore 安装。"
        ),
        "iconURL": f"{RAW}/source/icon.png",
        "headerURL": f"{RAW}/source/header.png",
        "website": f"https://github.com/{REPO}",
        "tintColor": TINT,
        "featuredApps": [BUNDLE_ID],
        "apps": [
            {
                "name": "ZEENO",
                "bundleIdentifier": BUNDLE_ID,
                "developerName": "ZEENO",
                "subtitle": "CarPlay 投屏 · 仪表推流",
                "localizedDescription": (
                    "把 iPhone 变成极核 AE5i Pro 的 CarPlay 车机：MFi 认证、CarPlay 会话、"
                    "H.264 推流到仪表 1024×600 屏，手机端自带预览与触控回传。\n\n"
                    "另有应用市场（红果短剧 / 抖音搜索投屏 / 小游戏 / 天气 / WorkBuddy 网页）、"
                    "把件按键映射、极核车况与 BMS 电池数据、融合仪表副屏、OTA升级、固件下载与系统诊断。"
                ),
                "iconURL": f"{RAW}/source/icon.png",
                "tintColor": TINT,
                "category": "utilities",
                "screenshots": [],
                "versions": versions,
                "appPermissions": {
                    "entitlements": [],
                    "privacy": {
                        "NSCameraUsageDescription": "扫描 Wi-Fi 二维码、红果登录二维码",
                        "NSLocationWhenInUseUsageDescription": "显示位置与天气",
                        "NSBluetoothAlwaysUsageDescription": "连接 OBD / BMS 蓝牙模块",
                        "NSLocalNetworkUsageDescription": "连接极核仪表与局域网设备",
                    },
                },
            }
        ],
        "news": [],
    }

    text = json.dumps(source, ensure_ascii=False, indent=2)
    if args.check:
        print(text)
        return 0
    OUT.write_text(text + "\n", encoding="utf-8")
    print(f"已写入 {OUT}（{len(versions)} 个版本，最新 {versions[0]['version']} build {versions[0]['buildVersion']}）")
    print(f"源地址: {RAW}/altstore-source.json")
    return 0


if __name__ == "__main__":
    sys.exit(main())
