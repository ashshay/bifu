#!/usr/bin/env python3
"""将模拟器实拍 PNG 截图转换为 GitHub Pages 专用的轻量 WebP，并生成 Bifu 站点图标。"""

from __future__ import annotations

import sys
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont

SHOTS = {
    "home_feed.png": "shot-feed.webp",
    "home_hidden.png": "shot-hidden.webp",
    "detail.png": "shot-detail.webp",
    "comments.png": "shot-comments.webp",
    "notifications.png": "shot-notifications.webp",
    "history.png": "shot-history.webp",
    "settings_dark.png": "shot-settings-dark.webp",
    "settings_light.png": "shot-settings-light.webp",
}

TARGET_WIDTH = 720
WEBP_QUALITY = 84


def convert(source: Path, target: Path, width: int) -> tuple[int, int, int]:
    with Image.open(source) as img:
        img = img.convert("RGB")
        height = round(img.height * width / img.width)
        resized = img.resize((width, height), Image.LANCZOS)
    target.parent.mkdir(parents=True, exist_ok=True)
    resized.save(target, "WEBP", quality=WEBP_QUALITY, method=6)
    return width, height, target.stat().st_size


BRAND_BLUE = (0, 102, 255, 255)  # #0066FF 纯知乎蓝
WHITE = (255, 255, 255, 255)

FONT_CANDIDATES = [
    r"C:\Windows\Fonts\segoeuib.ttf",
    r"C:\Windows\Fonts\arialbd.ttf",
    r"C:\Windows\Fonts\bahnschrift.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
]

ANDROID_LAUNCHER_SIZES = {
    "mipmap-mdpi": (48, 108),
    "mipmap-hdpi": (72, 162),
    "mipmap-xhdpi": (96, 216),
    "mipmap-xxhdpi": (144, 324),
    "mipmap-xxxhdpi": (192, 432),
}


def _load_bold_font(px: int) -> ImageFont.FreeTypeFont:
    for path in FONT_CANDIDATES:
        if Path(path).is_file():
            return ImageFont.truetype(path, px)
    raise FileNotFoundError("未找到可用的粗体无衬线字体文件")


def _draw_centered_b(canvas: Image.Image, letter_height_ratio: float) -> None:
    """在画布正中绘制纯白色粗体「B」，按真实字形墨迹包围盒光学居中。"""
    s = canvas.size[0]
    target_h = s * letter_height_ratio
    pad_canvas = s * 2

    # 在充足的 2x 画布中测量字形实际高度，避免任何边缘裁切
    probe_px = int(s * 0.8)
    font = _load_bold_font(probe_px)
    probe = Image.new("RGBA", (pad_canvas, pad_canvas), (0, 0, 0, 0))
    ImageDraw.Draw(probe).text((s // 2, s // 2), "B", font=font, fill=WHITE)
    bbox = probe.getbbox()
    assert bbox is not None
    actual_h = bbox[3] - bbox[1]
    exact_px = max(12, round(probe_px * target_h / actual_h))

    font = _load_bold_font(exact_px)
    glyph_layer = Image.new("RGBA", (pad_canvas, pad_canvas), (0, 0, 0, 0))
    ImageDraw.Draw(glyph_layer).text((s // 2, s // 2), "B", font=font, fill=WHITE)
    gb = glyph_layer.getbbox()
    assert gb is not None
    gw = gb[2] - gb[0]
    gh = gb[3] - gb[1]
    glyph = glyph_layer.crop(gb)

    # 字母 B 左侧竖笔较重，向右微调约 1.2% 视觉重心更稳
    dx = round((s - gw) / 2 + s * 0.012)
    dy = round((s - gh) / 2)
    canvas.alpha_composite(glyph, (dx, dy))


def render_flat_icon(size: int, *, rounded: bool, letter_ratio: float) -> Image.Image:
    """纯蓝底 (#0066FF) + 纯白「B」，无渐变、无描边。"""
    scale = 4
    s = size * scale
    if rounded:
        img = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        radius = int(s * 0.22)
        ImageDraw.Draw(img).rounded_rectangle(
            [0, 0, s - 1, s - 1],
            radius=radius,
            fill=BRAND_BLUE,
        )
    else:
        img = Image.new("RGBA", (s, s), (0, 0, 0, 0))

    _draw_centered_b(img, letter_ratio)
    return img.resize((size, size), Image.LANCZOS)


def generate_icon(target: Path, size: int = 192) -> int:
    """生成网站与通用圆角纯蓝底白「B」图标。"""
    out = render_flat_icon(size, rounded=True, letter_ratio=0.58)
    target.parent.mkdir(parents=True, exist_ok=True)
    out.save(target, "PNG", optimize=True)
    return target.stat().st_size


def generate_android_icons(res_dir: Path) -> None:
    """同步生成 Android 各密度桌面图标与自适应前景图（Android 8+ 无白边）。"""
    for folder, (legacy_px, fg_px) in ANDROID_LAUNCHER_SIZES.items():
        d = res_dir / folder
        d.mkdir(parents=True, exist_ok=True)
        render_flat_icon(legacy_px, rounded=True, letter_ratio=0.58).save(
            d / "ic_launcher.png", "PNG", optimize=True
        )
        render_flat_icon(fg_px, rounded=False, letter_ratio=0.40).save(
            d / "ic_launcher_foreground.png", "PNG", optimize=True
        )

    values_dir = res_dir / "values"
    values_dir.mkdir(parents=True, exist_ok=True)
    (values_dir / "ic_launcher_background.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        "<resources>\n"
        '    <color name="ic_launcher_background">#0066FF</color>\n'
        "</resources>\n",
        encoding="utf-8",
    )

    anydpi_dir = res_dir / "mipmap-anydpi-v26"
    anydpi_dir.mkdir(parents=True, exist_ok=True)
    (anydpi_dir / "ic_launcher.xml").write_text(
        '<?xml version="1.0" encoding="utf-8"?>\n'
        '<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">\n'
        '    <background android:drawable="@color/ic_launcher_background"/>\n'
        '    <foreground android:drawable="@mipmap/ic_launcher_foreground"/>\n'
        "</adaptive-icon>\n",
        encoding="utf-8",
    )


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    src_dir = root / "docs" / "screenshots"
    out_dir = root / "docs" / "assets"

    if src_dir.is_dir():
        for src_name, out_name in SHOTS.items():
            src = src_dir / src_name
            if not src.is_file():
                print(f"跳过（不存在）：{src_name}")
                continue
            w, h, size = convert(src, out_dir / out_name, TARGET_WIDTH)
            print(f"{out_name:<26} {w}x{h}  {size / 1024:5.1f} KB")
    else:
        print(f"未找到原始截图目录（跳过 WebP 转换）：{src_dir}")

    icon_size = generate_icon(out_dir / "icon-192.png", 192)
    print(f"{'icon-192.png':<26} 192x192  {icon_size / 1024:5.1f} KB")

    res_dir = root / "android" / "app" / "src" / "main" / "res"
    generate_android_icons(res_dir)
    print("Android mipmap 桌面图标与 adaptive icon 已同步更新。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
