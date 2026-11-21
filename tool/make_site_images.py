#!/usr/bin/env python3
"""将模拟器实拍 PNG 截图转换为 GitHub Pages 专用的轻量 WebP。

注意：站点与 Android 桌面图标使用 IconKitchen 导出的成品资源，本脚本不会覆盖图标文件。
"""

from __future__ import annotations

import sys
from pathlib import Path
from PIL import Image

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


def main() -> int:
    root = Path(__file__).resolve().parent.parent
    src_dir = root / "docs" / "screenshots"
    out_dir = root / "docs" / "assets"

    if not src_dir.is_dir():
        print(f"找不到截图目录：{src_dir}", file=sys.stderr)
        return 1

    for src_name, out_name in SHOTS.items():
        src = src_dir / src_name
        if not src.is_file():
            print(f"跳过（不存在）：{src_name}")
            continue
        w, h, size = convert(src, out_dir / out_name, TARGET_WIDTH)
        print(f"{out_name:<26} {w}x{h}  {size / 1024:5.1f} KB")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
