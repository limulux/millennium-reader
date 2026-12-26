#!/usr/bin/env python3
"""纸纹观感预览（不参与构建，仅用于人工 QA）。

直接读 `lib/theme/paper_texture.dart` 的枚举顺序 / label / asset / strengthScale /
tileScale，并按 `lib/render/paper_finish.dart` 的叠加公式在 Python 里复现：

    s = fiberStrength(0.20) * 0.8 * strengthScale
    multiplier = s * (luma / mean) + (1 - s)        # TextureStore.neutralFilter
    page = paper * multiplier                        # BlendMode.multiply

输出到 `.tmp/paper_preview/`：
  textures.png        12 张贴图的原始灰度（缩到 256px，仅看纹理本身）
  applied_warm.png    暖纸 #F4EFE4 + 正文，2× 渲染模拟手机屏幕
  applied_night.png   夜读 #171614 + 正文（检查深色下是否发脏）

用法：python tools/preview_paper_textures.py
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / ".tmp" / "paper_preview"
DART = ROOT / "lib" / "theme" / "paper_texture.dart"
FONT = ROOT / "assets" / "fonts" / "NotoSerifCJKsc-Regular.otf"

FIBER_STRENGTH = 0.20  # BookTheme.fiberStrength 默认值


# ---------------------------------------------------------------------------
# 解析 paper_texture.dart（避免预览与代码里的参数脱节）
# ---------------------------------------------------------------------------
def _switch_arms(src: str, getter_sig: str) -> dict[str, str]:
    i = src.find(getter_sig)
    if i < 0:
        raise ValueError(f"getter not found: {getter_sig}")
    j = src.find("{", i)
    depth = 0
    k = j
    while k < len(src):
        if src[k] == "{":
            depth += 1
        elif src[k] == "}":
            depth -= 1
            if depth == 0:
                break
        k += 1
    block = src[j:k]
    out = {}
    for name in re.findall(r"PaperTexture\.(\w+)\s*=>", block):
        m = re.search(r"PaperTexture\." + name + r"\s*=>\s*([^,\n]+)", block)
        if m:
            out[name] = m.group(1).strip()
    return out


def parse_paper_textures():
    src = DART.read_text(encoding="utf-8")
    m = re.search(r"enum\s+PaperTexture\s*\{([^}]*)\}", src)
    names = [s.strip() for s in m.group(1).split(",") if s.strip()]
    labels = _switch_arms(src, "String get label")
    assets = _switch_arms(src, "String? get asset")
    strengths = _switch_arms(src, "double get strengthScale")
    tiles = _switch_arms(src, "double get tileScale")
    rows = []
    for name in names:
        asset = assets.get(name, "null").strip("'\"")
        rows.append(
            {
                "name": name,
                "label": labels.get(name, name).strip("'\""),
                "asset": None if asset == "null" else asset,
                "strength": float(strengths.get(name, "0")),
                "tile": float(tiles.get(name, "1")),
            }
        )
    return rows


# ---------------------------------------------------------------------------
# 复现 PaperFinish 的叠加
# ---------------------------------------------------------------------------
def mirror_tile(tile: np.ndarray, h: int, w: int) -> np.ndarray:
    """TileMode.mirror 的 numpy 复现。"""
    th, tw = tile.shape
    yi = np.arange(h) % (2 * th)
    yi = np.where(yi >= th, 2 * th - 1 - yi, yi)
    xi = np.arange(w) % (2 * tw)
    xi = np.where(xi >= tw, 2 * tw - 1 - xi, xi)
    return tile[yi][:, xi]


def texture_tile(asset: str, tile_logical: float, scale: int) -> np.ndarray:
    im = Image.open(ROOT / asset).convert("L")
    target = max(1, int(round(512 * tile_logical * scale)))
    im = im.resize((target, target), Image.BILINEAR)
    return np.asarray(im, dtype=np.float32) / 255.0


def apply_finish(paper_rgb: tuple[int, int, int], tex: np.ndarray, strength: float) -> np.ndarray:
    """paper_rgb 0..255, tex 512 灰度 (0..1)；返回 h×w×3 float 0..255。"""
    h, w = tex.shape
    mean = float(tex.mean())
    s = strength
    multiplier = s * (tex / mean) + (1.0 - s)
    page = np.array(paper_rgb, dtype=np.float32)[None, None, :] * multiplier[..., None]
    return np.clip(page, 0, 255)


def _draw_text(img: Image.Image, color: tuple[int, int, int], scale: int) -> None:
    d = ImageDraw.Draw(img)
    font = ImageFont.truetype(str(FONT), size=int(19 * scale))
    text = (
        "纸页的纹理，是光落在纤维上的痕迹。翻开一章旧书，"
        "指腹能摸到帘纹的起伏；棉纸柔软，亚麻有经纬，"
        "羊皮旧纸带着岁月的斑驳。"
    )
    max_w = img.width - int(46 * scale)
    lines, cur = [], ""
    for ch in text:
        if d.textlength(cur + ch, font=font) > max_w:
            lines.append(cur)
            cur = ch
        else:
            cur += ch
    if cur:
        lines.append(cur)
    x = int(23 * scale)
    y = int(30 * scale)
    for line in lines[:7]:
        d.text((x, y), line, font=font, fill=color)
        y += int(33 * scale)


def render_panel(row, paper_rgb, ink_rgb, scale=2, cell_logical=(360, 260)):
    """渲染单张贴图叠加到纸面上的面板（返回 PIL Image，含底部标签）。"""
    cw, ch = cell_logical
    W, H = cw * scale, ch * scale
    if row["asset"] is None:
        bg = Image.new("RGB", (W, H), paper_rgb)
    else:
        tex = texture_tile(row["asset"], row["tile"], scale)
        tiled = mirror_tile(tex, H, W)
        strength = FIBER_STRENGTH * 0.8 * row["strength"]
        arr = apply_finish(paper_rgb, tiled, strength)
        bg = Image.fromarray(np.round(arr).astype(np.uint8), "RGB")
    _draw_text(bg, ink_rgb, scale)
    out = Image.new("RGB", (W, H + int(26 * scale)), (24, 22, 20))
    out.paste(bg, (0, 0))
    d = ImageDraw.Draw(out)
    f = ImageFont.truetype(str(FONT), size=int(15 * scale))
    d.text((int(12 * scale), H + int(4 * scale)),
           f"{row['label']}  {row['name']}   s={row['strength']:.2f}  tile={row['tile']:.2f}",
           font=f, fill=(232, 222, 204))
    return out


def contact_sheet(rows, paper_rgb, ink_rgb, cols: int, out_name: str) -> None:
    scale = 2
    panels = [render_panel(r, paper_rgb, ink_rgb, scale=scale) for r in rows]
    pw, ph = panels[0].size
    rows_n = (len(panels) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * pw, rows_n * ph), (24, 22, 20))
    for i, p in enumerate(panels):
        sheet.paste(p, ((i % cols) * pw, (i // cols) * ph))
    sheet.save(OUT / out_name)
    print(f"[preview] {OUT / out_name}  {sheet.size[0]}x{sheet.size[1]}")


def render_textures_sheet(rows) -> None:
    cell = 256
    cols = 4
    rows_n = (len(rows) + cols - 1) // cols
    sheet = Image.new("RGB", (cols * cell, rows_n * (cell + 24)), (24, 22, 20))
    d = ImageDraw.Draw(sheet)
    f = ImageFont.truetype(str(FONT), size=15)
    for i, r in enumerate(rows):
        if r["asset"] is None:
            im = Image.new("L", (cell, cell), 235)
        else:
            im = Image.open(ROOT / r["asset"]).convert("L").resize((cell, cell), Image.LANCZOS)
        x, y = (i % cols) * cell, (i // cols) * (cell + 24)
        sheet.paste(im.convert("RGB"), (x, y))
        d.text((x + 8, y + cell + 3), f"{r['label']} {r['name']}", font=f, fill=(232, 222, 204))
    sheet.save(OUT / "textures.png")
    print(f"[preview] {OUT / 'textures.png'}  {sheet.size[0]}x{sheet.size[1]}")


def render_previews() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    rows = parse_paper_textures()
    render_textures_sheet(rows)
    contact_sheet(rows, (244, 239, 228), (43, 36, 28), cols=3, out_name="applied_warm.png")
    contact_sheet(rows, (23, 22, 20), (207, 197, 180), cols=3, out_name="applied_night.png")


if __name__ == "__main__":
    try:
        render_previews()
    except Exception as exc:  # noqa: BLE001
        print(f"[preview] failed: {exc}", file=sys.stderr)
        raise
