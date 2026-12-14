#!/usr/bin/env python3
"""2.1.57 IPA 校验：AE5 出包 8 条硬门禁（原生 SquashFS inode 扫描 + minilzo）+ 2.1.54 选择器/功能回归。"""
import hashlib
import plistlib
import re
import sys
import zipfile
from pathlib import Path

ipa = Path(sys.argv[1] if len(sys.argv) > 1 else "ZYNPJ-Jihe-v2.1.57-unsigned.ipa")
if not ipa.exists():
    print(f"找不到 {ipa}")
    sys.exit(1)

raw = ipa.read_bytes()
rows = []


def check(name, ok, detail=""):
    rows.append((name, "PASS" if ok else "FAIL", detail))


check("IPA 存在", True, f"{ipa.name} {len(raw):,} B")
check("SHA-256", True, hashlib.sha256(raw).hexdigest())
check("MD5", True, hashlib.md5(raw).hexdigest())

with zipfile.ZipFile(ipa) as zf:
    names = zf.namelist()
    check("解包清单条目数 ≥ 30", len(names) >= 30, f"{len(names)} 条")
    info_name = next(n for n in names if n.endswith(".app/Info.plist"))
    info = plistlib.loads(zf.read(info_name))
    ver, build = info.get("CFBundleShortVersionString"), str(info.get("CFBundleVersion"))
    check("版本号 = 2.1.57", ver == "2.1.57", str(ver))
    check("Build = 65", build == "65", build)

    # TrollStore 的 ldid -s 会逐个读嵌套 bundle，缺键就是 175
    nested, bad, softlinks = 0, [], 0
    widget_info = None
    for name in names:
        if not name.endswith("/Info.plist"):
            continue
        bundle = name.split("/")[-2]
        if not (bundle.endswith(".appex") or bundle.endswith(".framework")):
            continue
        nested += 1
        data = plistlib.loads(zf.read(name))
        if bundle == "JiheDriveWidget.appex":
            widget_info = data
        missing = [k for k in ("CFBundleExecutable", "CFBundlePackageType") if not data.get(k)]
        if bundle.endswith(".appex") and not data.get("CFBundleIdentifier"):
            missing.append("CFBundleIdentifier")
        if missing:
            bad.append(f"{bundle} 缺 {missing}")
        else:
            rows.append((f"  {bundle}", "PASS",
                         f"exe={data['CFBundleExecutable']} pkg={data['CFBundlePackageType']} "
                         f"ver={data.get('CFBundleShortVersionString')} ({data.get('CFBundleVersion')})"))
    for zi in zf.infolist():
        if (zi.external_attr >> 16) & 0o170000 == 0o120000:
            softlinks += 1
    check("嵌套 bundle 数 ≥ 1", nested >= 1, str(nested))
    check("嵌套 bundle plist 完整", not bad, "; ".join(bad))
    check("软链接数 = 0", softlinks == 0, str(softlinks))
    check("Widget 版本 = 2.1.57", (widget_info or {}).get("CFBundleShortVersionString") == "2.1.57",
          str((widget_info or {}).get("CFBundleShortVersionString")))
    check("Widget Build = 65", str((widget_info or {}).get("CFBundleVersion")) == "65",
          str((widget_info or {}).get("CFBundleVersion")))

    bin_name = next(n for n in names if re.fullmatch(r"Payload/[^/]+\.app/JiheDrive", n))
    binary = zf.read(bin_name)

    for token in ("KeyOTAEngine", "OTAWire", "KeyOTAPushView", "SystemDiagnosticsView",
                  "FirmwareAnalyzer", "DiagnosticsLog", "MiniZip", "FirmwareLibrary",
                  "MirrorDebugHub", "FirmwareHTTPServer", "BackupProbeEngine",
                  "FirmwareBackupProbeView", "MirrorChannelDebugView", "P2PFirmwareView",
                  "OBDDongleGlyph", "VehicleDataSourceSheet", "VehicleDataView",
                  "FirmwareFolderAccess", "FirmwareFolderPicker", "FolderFirmwareListSheet",
                  "ingestAsync"):
        check(f"符号 {token}", token.encode() in binary)

    # 2.1.57 新增：8 条规则模型 / 原生 LZO / inode 扫描
    for token in ("AE5FirmwareCompliance", "FirmwareComplianceResult", "FirmwareRuleCheck",
                  "ae5_lzo1x_decompress", "AE5Lzo", "minilzo"):
        check(f"2.1.57 符号 {token}", token.encode() in binary)
    check("2.1.57 大端读取符号 u32be", b"u32be" in binary)

    # 长字符串才会以连续 UTF-8 存进 __TEXT；短字符串会被 Swift small-string 内联
    for token in ("AE5 出包标准", "镜像表 19 条", "分区块 MD5", "门禁拦截",
                  "AE5 标准校验中，暂不允许启动文件服务器。",
                  "AE5 出包标准未通过，已禁止对车机提供升级包。"):
        check(f"文案/常量 {token}", token.encode() in binary)

    for token in (b"10086", b"GEMINI", b"GEMINI_PACK"):
        check(f"常量 {token.decode(errors='replace')}", token in binary)

    doc = info.get("CFBundleDocumentTypes") or []
    types, exts = [], []
    for item in doc:
        types.extend(item.get("LSItemContentTypes") or [])
        exts.extend(item.get("CFBundleTypeExtensions") or [])
    check("文档类型 public.item", "public.item" in types, ",".join(types))
    check("文档类型 public.content", "public.content" in types, ",".join(types))
    check("文档类型 public.data", "public.data" in types, ",".join(types))
    check("文档类型 macbinary", "com.apple.macbinary-archive" in types, ",".join(types))
    check("文档类型 zip", "public.zip-archive" in types, ",".join(types))
    check("扩展名 bin", "bin" in exts, ",".join(exts))
    check("扩展名 BIN", "BIN" in exts, ",".join(exts))
    check("文件共享 UIFileSharingEnabled", info.get("UIFileSharingEnabled") is True)
    check("原地打开 LSSupportsOpeningDocumentsInPlace", info.get("LSSupportsOpeningDocumentsInPlace") is True)
    check("本地网络用途说明", bool(info.get("NSLocalNetworkUsageDescription")))

    # 2.1.52 四项高级工具 + 车辆数据三 tab 回归
    for token in ("mmi_upgrade_files.txt", "Firmware Package", "openFTPResult",
                  "蓝牙", "发现服务", "校验数据", "设备响应较慢，正在继续等待",
                  "取消连接", "日志", "数据源", "正在建立只读通道",
                  "未发现无线 shell；现有 App 协议不能读取 Raw NAND/UBI，暂不可直接备份。",
                  "发现 Telnet 入口，但仍需有效账号及 root 权限后才能读取 NAND。",
                  "发现无线 ADB，但仍需验证授权与 root 权限后才能读取 NAND。",
                  "文件服务器已启动", "手动 P2C", "mirrorControl",
                  "BIN 灰选时：按文件夹导入", "这个文件夹里没有 BIN / ZIP / IMG 固件包",
                  "正在导入并写入本机固件库"):
        check(f"文案/常量 {token}", token.encode() in binary)

    check("选择器 asCopy 选择器", b"initForOpeningContentTypes:asCopy:" in binary)
    check("无旧版本串 2.1.55", b"2.1.55" not in binary)
    check("无旧版本串 2.1.54", b"2.1.54" not in binary)
    check("无旧版本串 2.1.53", b"2.1.53" not in binary)

    exe_mode = (zf.getinfo(bin_name).external_attr >> 16) & 0o777
    check("主二进制权限 0755", exe_mode & 0o111 == 0o111, oct(exe_mode))

# 2.1.55 的教训：IPA 静态符号全过，但真实固件解析全错。
# 源码在仓库内时，直接断言修正后的字节口径，避免再次“只验包结构不验算法”。
src_path = Path("JiheDrive/Features/Diagnostics/FirmwareCompliance.swift")
if src_path.exists():
    src = src_path.read_text(encoding="utf-8")
    for label, token in (
        ("文件总长常量 128_094_208", "expectedFileSize = 128_094_208"),
        ("0x0D8 字段常量 0x07A28C00", "expectedTotalField = 0x07A28C00"),
        ("uImage size 大端", "u32be(data, scriptOffset + 12)"),
        ("uImage dcrc 大端", "u32be(data, scriptOffset + 24)"),
        ("uImage hcrc 大端", "u32be(header, 4)"),
        ("镜像表长度 +72", "record + 72"),
        ("镜像表允许 length=0", "start <= data.count"),
    ):
        check(f"源码口径 {label}", token in src)
    check("源码无 +76 长度误读", "record + 76" not in src)
    check("源码无 length>0 误拒空分区", "length > 0" not in src)
else:
    rows.append(("源码口径检查", "SKIP", "当前目录无 FirmwareCompliance.swift"))

print(f"{'检查项':<60}{'结果':<8}详情")
for name, status, detail in rows:
    print(f"{name:<60}{status:<8}{detail}")
fails = [r for r in rows if r[1] == "FAIL"]
print()
print("全部通过" if not fails else f"{len(fails)} 项失败")
sys.exit(1 if fails else 0)
