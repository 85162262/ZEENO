"""把 ZEENO 品牌图（用户提供的 93×53 位图）转成 App 图标与内嵌品牌图。

- 图标：1024×1024、白底黑标、无 alpha（iOS 要求）
- 品牌图：透明底黑标，@1x/@2x/@3x

源图很小，直接放大必糊；这里按整数倍 NEAREST 放大再 LANCZOS 收边，
保留原标识的方块笔画，同时让边缘有一档抗锯齿。
"""
from pathlib import Path

from PIL import Image

SRC = Path(r"C:\Users\Administrator\AppData\Local\Doubao\User Data\ClipboardTemp\0d8b2c32-4399-4a09-b73d-e8301e972935.png")
ROOT = Path(r"C:\Users\Administrator\Doubao\chats\2026-12-05\new-chat-10\ZYNPJ_2.1.1")
ICON = ROOT / "JiheDrive" / "Assets.xcassets" / "AppIcon.appiconset" / "icon-1024.png"
MARK_DIR = ROOT / "JiheDrive" / "Assets.xcassets" / "BrandMark.imageset"


def load_mask() -> Image.Image:
    im = Image.open(SRC).convert("L")
    # 源图黑标白底：阈值化，保留笔画，去掉白底的压缩噪声
    mask = im.point(lambda v: 255 if v < 128 else 0, mode="L")
    bbox = mask.getbbox()
    return mask.crop(bbox)


def upscale(mask: Image.Image, width: int) -> Image.Image:
    factor = max(1, round(width / mask.width))
    big = mask.resize((mask.width * factor, mask.height * factor), Image.NEAREST)
    return big.resize((width, round(mask.height * width / mask.width)), Image.LANCZOS)


def compose_icon(mask: Image.Image) -> None:
    size = 1024
    canvas = Image.new("RGB", (size, size), (255, 255, 255))
    mark = upscale(mask, 792)
    canvas.paste(Image.new("RGB", mark.size, (0, 0, 0)), ((size - mark.width) // 2, (size - mark.height) // 2), mark)
    canvas.save(ICON, "PNG", optimize=True)
    print("icon", ICON, ICON.stat().st_size)


def compose_mark(mask: Image.Image) -> None:
    MARK_DIR.mkdir(parents=True, exist_ok=True)
    for scale, width in (("", 160), ("@2x", 320), ("@3x", 480)):
        mark = upscale(mask, width)
        layer = Image.new("RGBA", mark.size, (0, 0, 0, 0))
        layer.paste(Image.new("RGBA", mark.size, (0, 0, 0, 255)), (0, 0), mark)
        out = MARK_DIR / f"brandmark{scale}.png"
        layer.save(out, "PNG", optimize=True)
        print("mark", out.name, out.stat().st_size)


if __name__ == "__main__":
    m = load_mask()
    print("mask size", m.size)
    compose_icon(m)
    compose_mark(m)