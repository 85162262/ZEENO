"""从新的 ZEENO 标识图生成 App 图标与内嵌品牌图。

- 图标：1024×1024、白底黑标、无 alpha
- 品牌图：透明底黑标，@1x/@2x/@3x
- 软件源图：source/icon.png(512)、source/header.png(1536×512)

源图是 1024 的黑白标识，先按灰度算 alpha（黑=不透明），裁到墨迹外框，
再按目标宽度等比缩放。缩放用 LANCZOS，边缘自带一档抗锯齿。
"""
from pathlib import Path

from PIL import Image

SRC = Path(r"C:\Users\Administrator\Doubao\chats\2026-12-05\new-chat-10\ZYNPJ_2.1.1\branding\zeeno-mark.png")
ROOT = Path(r"C:\Users\Administrator\Doubao\chats\2026-12-05\new-chat-10\ZYNPJ_2.1.1")
ICON = ROOT / "JiheDrive" / "Assets.xcassets" / "AppIcon.appiconset" / "icon-1024.png"
MARK_DIR = ROOT / "JiheDrive" / "Assets.xcassets" / "BrandMark.imageset"
SOURCE_DIR = ROOT / "source"


def load_alpha() -> Image.Image:
    g = Image.open(SRC).convert("L")
    # 黑墨变不透明，白底变透明；中间灰度保留一档过渡，消掉 JPEG 毛边
    a = g.point(lambda v: 255 if v < 40 else (0 if v > 215 else int((215 - v) * 255 / 175)))
    bbox = a.getbbox()
    return a.crop(bbox)


def scaled(alpha: Image.Image, width: int) -> Image.Image:
    return alpha.resize((width, round(alpha.height * width / alpha.width)), Image.LANCZOS)


def compose(alpha: Image.Image, canvas: tuple, width: int, bg=(255, 255, 255)) -> Image.Image:
    im = Image.new("RGB", canvas, bg)
    m = scaled(alpha, width)
    im.paste(Image.new("RGB", m.size, (0, 0, 0)), ((canvas[0] - m.width) // 2, (canvas[1] - m.height) // 2), m)
    return im


def transparent(alpha: Image.Image, width: int) -> Image.Image:
    m = scaled(alpha, width)
    layer = Image.new("RGBA", m.size, (0, 0, 0, 0))
    layer.paste(Image.new("RGBA", m.size, (0, 0, 0, 255)), (0, 0), m)
    return layer


if __name__ == "__main__":
    a = load_alpha()
    print("ink box", a.size)

    compose(a, (1024, 1024), 760).save(ICON, "PNG", optimize=True)
    print("icon", ICON.stat().st_size, Image.open(ICON).size)

    MARK_DIR.mkdir(parents=True, exist_ok=True)
    for suffix, width in (("", 160), ("@2x", 320), ("@3x", 480)):
        out = MARK_DIR / f"brandmark{suffix}.png"
        transparent(a, width).save(out, "PNG", optimize=True)
        print("mark", out.name, out.stat().st_size)

    SOURCE_DIR.mkdir(parents=True, exist_ok=True)
    compose(a, (512, 512), 380).save(SOURCE_DIR / "icon.png", "PNG", optimize=True)
    compose(a, (1536, 512), 300).save(SOURCE_DIR / "header.png", "PNG", optimize=True)
    print("source", (SOURCE_DIR / "icon.png").stat().st_size, (SOURCE_DIR / "header.png").stat().st_size)