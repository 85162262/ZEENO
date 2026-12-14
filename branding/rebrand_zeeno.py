"""一次性换牌：ZYNPJ 极核智行 -> ZEENO。

只动「品牌名」与「仓库地址」，不动 bundle id / UserDefaults key / DispatchQueue label，
这些是升级与数据兼容的锚点，改了等于换一个新 App。
"""
from pathlib import Path

ROOT = Path(r"C:\Users\Administrator\Doubao\chats\2026-12-05\new-chat-10\ZYNPJ_2.1.1")

PLAIN = [
    ("85162262/ZYNPJ-Jihe-Zhixing", "85162262/ZEENO"),
    ("ZYNPJ 极核智行", "ZEENO"),
    ("ZYNPJ-Jihe-v2-unsigned", "ZEENO-v2-unsigned"),
    ("ZYNPJ-CarPlay-", "ZEENO-CarPlay-"),
    ("ZYNPJ-Jihe-v", "ZEENO-v"),
    ("[ZYNPJ]", "[ZEENO]"),
    ("ZYNPJ", "ZEENO"),
    ("极核智行", "ZEENO"),
]

TARGETS = [
    "JiheDrive/Info.plist",
    "JiheDriveWidget/Info.plist",
    "JiheDrive/Features/Login/LoginView.swift",
    "JiheDrive/Features/Diagnostics/SystemDiagnosticsView.swift",
    "JiheDrive/Features/Diagnostics/DiagnosticsCore.swift",
    "JiheDrive/Features/Diagnostics/FirmwareLibrary.swift",
    "JiheDrive/Features/Diagnostics/KeyOTAEngine.swift",
    "JiheDrive/ZYNPGMirror/ReceiverViewController.swift",
    "JiheDrive/ZYNPGMirror/Shared/DeveloperSupport.swift",
    "scripts/build_altstore_source.py",
    ".github/workflows/build-zyjpj.yml",
    ".github/workflows/release-zyjpj.yml",
    "README.md",
    "docs/RELEASE_PROCESS.md",
    "branding/README.md",
    "iOS16.7-notes.md",
]

# 历史发布说明只改品牌显示名，保留旧 asset 文件名（它们对应线上真实文件）
HISTORICAL = sorted(p for p in ROOT.glob("RELEASE_NOTES_*.md"))


def rewrite(path: Path, pairs) -> None:
    text = path.read_text(encoding="utf-8")
    new = text
    for old, rep in pairs:
        new = new.replace(old, rep)
    if new != text:
        path.write_text(new, encoding="utf-8")
        print("updated", path.relative_to(ROOT))


if __name__ == "__main__":
    for rel in TARGETS:
        rewrite(ROOT / rel, PLAIN)
    for p in HISTORICAL:
        rewrite(p, [("ZYNPJ 极核智行", "ZEENO")])