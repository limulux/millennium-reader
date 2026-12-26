#!/usr/bin/env python3
"""生成 1.0 新增的 6 种书页纸纹贴图（512×512，8bit 灰度 PNG）。

产物（assets/textures/）：
  paper_laid.png       帘纹     —— Paper001 细颗粒 + 程序化抄纸帘线/链线
  paper_cotton.png     棉纸     —— 程序化团絮 + 短绒纤维 + Paper001 细颗粒
  paper_linen.png      亚麻     —— ambientCG Fabric036 真实亚麻织纹（经纬）
  paper_parchment.png  羊皮/旧纸 —— ambientCG Paper006 旧纸 + Leather025 羊皮面
                                   + Leather023 微孔 + 程序化云状老化/狐斑
  paper_smooth.png     道林     —— Paper001 细腻平纹 + 稀疏微小白点
  paper_bamboo.png     竹纸     —— Paper002 真实纸纤维 + 程序化长纤维/帘纹/纸屑

素材来源：ambientCG（https://ambientcg.com），CC0 1.0 公共领域。
  使用其 1K-JPG 包里的 Color / Displacement 灰度图（1024×1024），
  下载缓存在 .tmp/paper_src/ 下（不随工程发布）。

处理方式（与既有 6 种贴图保持同一套约定）：
  * 转灰度（Pillow convert("L")）
  * 缩到 512×512
  * 先在 0..1 上按「均值 + 标准差」归一到目标亮度/对比度（不是简单 min-max 拉伸），
    避免整张纸面偏暗或对比过强抢正文；均值约 0.55–0.60、标准差 0.06–0.20。
  * 输出 8bit 灰度 PNG（mode L）。所有程序化纹理的坐标都是 512 周期的，
    配合 `TileMode.mirror` 平铺无接缝；真实扫描/纤维做了环绕绘制以减少镜像痕迹。

用法：
  python tools/make_paper_textures.py            # 缺素材时自动下载，然后重生成全部 6 张
  python tools/make_paper_textures.py --offline  # 只用 .tmp/paper_src 已有素材（缺了会报错）
  python tools/make_paper_textures.py --only laid,cotton
  python tools/make_paper_textures.py --preview  # 额外输出 .tmp/paper_preview/ 的观感预览

依赖：numpy、Pillow（本机 C:/Users/12828/.dsh/dsh-runtimes/.../python 已带）；
网络：仅首次下载 ambientCG 的 6 个 1K-JPG 包
      （Paper001 / Paper002 / Paper006 / Fabric036 / Leather023 / Leather025，约 55MB）。
"""
from __future__ import annotations

import argparse
import io
import sys
import urllib.request
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parent.parent
ASSETS = ROOT / "assets" / "textures"
CACHE = ROOT / ".tmp" / "paper_src"
N = 512

# 只列出本脚本真正用到的 6 个 ambientCG 素材（CC0 1.0）。
SOURCE_IDS = ("Paper001", "Paper002", "Paper006", "Fabric036", "Leather023", "Leather025")
SOURCE_URL = "https://ambientcg.com/get?file={aid}_1K-JPG.zip"
SOURCE_PAGE = "https://ambientcg.com/view?id={aid}"


# ---------------------------------------------------------------------------
# 素材获取 / 读取
# ---------------------------------------------------------------------------
def ensure_sources(offline: bool = False) -> None:
    for aid in SOURCE_IDS:
        dest = CACHE / aid
        if dest.is_dir() and any(dest.rglob("*_Color.jpg")):
            continue
        if offline:
            raise SystemExit(
                f"缺少 ambientCG 素材 {aid}（{CACHE / aid}）；去掉 --offline 可自动下载。"
            )
        print(f"[fetch] {aid}  {SOURCE_URL.format(aid=aid)}")
        req = urllib.request.Request(
            SOURCE_URL.format(aid=aid),
            headers={"User-Agent": "paper-reader-texture-generator/1.0"},
        )
        data = urllib.request.urlopen(req, timeout=180).read()
        dest.mkdir(parents=True, exist_ok=True)
        with zipfile.ZipFile(io.BytesIO(data)) as zf:
            for name in zf.namelist():
                if name.lower().endswith((".jpg", ".png")):
                    zf.extract(name, dest)
        print(f"        -> {dest}  ({len(data) / 1048576:.1f} MB)")


def load_map(aid: str, kind: str, crop: int | None = None) -> np.ndarray:
    """读取 ambientCG 的 Color / Displacement 灰度图并缩到 512×512。

    crop: 可选——从 1024 原图中心裁出 crop×crop 再缩放（用于放大织纹等细节）。
    """
    files = sorted((CACHE / aid).rglob(f"*_{kind}.jpg"))
    if not files:
        raise FileNotFoundError(f"{aid} {kind} map missing in {CACHE / aid}")
    im = Image.open(files[0]).convert("L")
    if crop is not None:
        w, h = im.size
        left, top = (w - crop) // 2, (h - crop) // 2
        im = im.crop((left, top, left + crop, top + crop))
    im = im.resize((N, N), Image.LANCZOS)
    return np.asarray(im, dtype=np.float32) / 255.0


# ---------------------------------------------------------------------------
# 通用信号工具（全部返回 float32 的 512×512 数组）
# ---------------------------------------------------------------------------
def zscore(a: np.ndarray) -> np.ndarray:
    a = a.astype(np.float64)
    a = a - a.mean()
    return (a / (a.std() + 1e-9)).astype(np.float32)


def fft_noise(seed: int, beta: float, aniso: tuple[float, float] = (1.0, 1.0)) -> np.ndarray:
    """512 周期、可无缝平铺的分形噪声（频域 1/f^beta）。beta 越大越像大团云。"""
    rng = np.random.default_rng(seed)
    white = rng.standard_normal((N, N))
    spec = np.fft.fft2(white)
    fy = np.fft.fftfreq(N)[:, None] * N
    fx = np.fft.fftfreq(N)[None, :] * N
    f = np.sqrt((fx * aniso[0]) ** 2 + (fy * aniso[1]) ** 2)
    f[0, 0] = 1.0
    amp = f ** (-beta)
    amp[0, 0] = 0.0
    out = np.fft.ifft2(spec * amp).real
    return zscore(out)


def finalize(
    x: np.ndarray,
    mean: float,
    std: float,
    clip_sigma: float = 3.0,
) -> np.ndarray:
    """把任意强度信号稳定映射到「均值 + 标准差」的目标统计，再裁到 0..1。"""
    z = zscore(x)
    z = np.clip(z, -clip_sigma, clip_sigma)
    z = zscore(z) * std + mean
    return np.clip(z, 0.0, 1.0).astype(np.float32)


def _wrap_offsets() -> tuple[int, int, int]:
    return (-N, 0, N)


def fiber_layer(
    seed: int,
    count: int,
    length: tuple[float, float],
    width: tuple[float, float],
    light_ratio: float = 0.68,
    horizontal_bias: float = 0.0,
    blur: float = 0.7,
    curvature: float = 0.26,
    segments: int = 6,
) -> np.ndarray:
    """手绘短纤维：512 上 2× 超采样，环绕绘制（可平铺），高斯虚化后缩回 512。"""
    ss = 2
    n = N * ss
    rng = np.random.default_rng(seed)
    light = Image.new("L", (n, n), 0)
    dark = Image.new("L", (n, n), 0)
    dl, dd = ImageDraw.Draw(light), ImageDraw.Draw(dark)
    for _ in range(count):
        x0, y0 = rng.uniform(0, n, 2)
        if horizontal_bias > 0 and rng.random() < horizontal_bias:
            ang = rng.choice([0.0, np.pi]) + rng.normal(0, 0.35)
        else:
            ang = rng.uniform(0, 2 * np.pi)
        total = rng.uniform(*length) * ss
        seg = total / segments
        pts = [(x0, y0)]
        x, y = x0, y0
        for _ in range(segments):
            ang += rng.normal(0, curvature)
            x += np.cos(ang) * seg
            y += np.sin(ang) * seg
            pts.append((x, y))
        target = dl if rng.random() < light_ratio else dd
        alpha = int(255 * rng.uniform(0.16, 0.62))
        w = max(1, int(round(rng.uniform(*width) * ss)))
        for ox in _wrap_offsets():
            for oy in _wrap_offsets():
                if max(p[0] for p in pts) + ox < 0 or min(p[0] for p in pts) + ox > n:
                    continue
                if max(p[1] for p in pts) + oy < 0 or min(p[1] for p in pts) + oy > n:
                    continue
                target.line(
                    [(px + ox, py + oy) for px, py in pts],
                    fill=alpha,
                    width=w,
                    joint="curve",
                )
    radius = blur * ss
    light = light.filter(ImageFilter.GaussianBlur(radius))
    dark = dark.filter(ImageFilter.GaussianBlur(radius))
    l = np.asarray(light.resize((N, N), Image.LANCZOS), dtype=np.float32) / 255.0
    d = np.asarray(dark.resize((N, N), Image.LANCZOS), dtype=np.float32) / 255.0
    return zscore(l - 0.85 * d)


def stamp_specks(
    seed: int,
    count: int,
    sigma: tuple[float, float],
    amp: tuple[float, float],
    light_ratio: float = 0.8,
    cluster: bool = False,
) -> np.ndarray:
    """解析式高斯小点（纸屑 / 白点 / 狐斑），512 周期环绕，避免降采样把点抹平。"""
    rng = np.random.default_rng(seed)
    field = np.zeros((N, N), dtype=np.float64)
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    centers = []
    for _ in range(count):
        if cluster and centers and rng.random() < 0.55:
            cx, cy = centers[int(rng.integers(len(centers)))]
            cx = (cx + rng.normal(0, 9)) % N
            cy = (cy + rng.normal(0, 9)) % N
        else:
            cx, cy = rng.uniform(0, N, 2)
            centers.append((cx, cy))
        s = rng.uniform(*sigma)
        a = rng.uniform(*amp) * (1.0 if rng.random() < light_ratio else -1.0)
        # 环绕：把点画在四个角，保证跨边界连续
        for dx in (0, -N, N):
            for dy in (0, -N, N):
                px, py = cx + dx, cy + dy
                if px < -4 * s or px > N + 4 * s or py < -4 * s or py > N + 4 * s:
                    continue
                g = np.exp(-((xx - px) ** 2 + (yy - py) ** 2) / (2 * s * s))
                field += a * g
    return field.astype(np.float32)


def stamp_stains(seed: int, count: int, radius: tuple[float, float]) -> np.ndarray:
    """不规则的旧纸水渍/狐斑（多椭圆叠出自然边缘，高斯羽化，环绕）。"""
    rng = np.random.default_rng(seed)
    ss = 2
    n = N * ss
    im = Image.new("L", (n, n), 0)
    d = ImageDraw.Draw(im)
    for _ in range(count):
        cx, cy = rng.uniform(0, n, 2)
        r = rng.uniform(*radius) * ss
        for k in range(3):
            ox, oy = rng.normal(0, r * 0.35, 2)
            rx = r * rng.uniform(0.55, 1.0)
            ry = r * rng.uniform(0.55, 1.0)
            a = int(255 * rng.uniform(0.35, 0.9))
            for dx in (-n, 0, n):
                for dy in (-n, 0, n):
                    d.ellipse(
                        [cx + ox + dx - rx, cy + oy + dy - ry, cx + ox + dx + rx, cy + oy + dy + ry],
                        fill=a,
                    )
    im = im.filter(ImageFilter.GaussianBlur(2.4 * ss))
    return zscore(np.asarray(im.resize((N, N), Image.LANCZOS), dtype=np.float32) / 255.0)


def laid_lines(
    seed: int,
    period: float,
    warp: float,
    chain_period: float | None = 64.0,
    chain_strength: float = 0.55,
    chain_warp: float = 1.3,
) -> tuple[np.ndarray, np.ndarray]:
    """抄纸竹帘的帘纹（横向细密来纹）+ 链线（纵向稀疏线）。

    返回 (laid, chain) 两个 zscore 信号；chain 中心取负（略暗）两侧微亮。
    所有频率都整除 512，配 TileMode.mirror 无缝。
    """
    yy, xx = np.mgrid[0:N, 0:N].astype(np.float32)
    w_slow = fft_noise(seed, 2.9)
    w_mid = fft_noise(seed + 1, 2.4)
    # 帘纹：正弦 + 少量二次谐波；缓慢起伏（抄帘不可能是机器直线）
    ph = 2 * np.pi * (yy + warp * w_slow) / period
    laid = np.cos(ph) + 0.22 * np.cos(2 * ph)
    # 每条线/每一段的深浅不同
    am = 0.70 + 0.30 * np.tanh(fft_noise(seed + 2, 2.5) * 0.9)
    laid = zscore(laid * am)
    if chain_period is None or chain_strength <= 0:
        return laid, np.zeros((N, N), dtype=np.float32)
    w_chain = fft_noise(seed + 3, 2.8)
    xp = np.mod(xx + chain_warp * w_chain, chain_period)
    d = xp - chain_period / 2.0
    chain = -np.exp(-(d / 1.15) ** 2) + 0.34 * np.exp(-(d / 2.9) ** 2)
    chain *= 0.72 + 0.28 * np.tanh(fft_noise(seed + 4, 2.6) * 0.9)
    return laid, zscore(chain)


# ---------------------------------------------------------------------------
# 六种新纸纹
# ---------------------------------------------------------------------------
def make_laid() -> np.ndarray:
    """帘纹：白/米色抄纸帘纹纸。细密横帘线 + 稀疏竖链线 + 细腻纸面颗粒。

    结构全部程序化（周期 4px 帘纹 / 64px 链线），细颗粒来自 ambientCG Paper001
    的 Displacement（真实纸面微起伏），因此近看是纸，不是规律条纹。
    """
    grain = zscore(load_map("Paper001", "Displacement"))
    cloud = fft_noise(101, 2.5)
    laid, chain = laid_lines(201, period=4.0, warp=1.05, chain_period=64.0,
                             chain_strength=0.55, chain_warp=1.25)
    # 轻微叠加一点真实纸面的云状厚薄（抄纸时浆料分布不匀）
    x = 1.00 * laid + 0.52 * chain + 0.42 * grain + 0.30 * cloud
    return finalize(x, mean=0.565, std=0.160, clip_sigma=2.9)


def make_cotton() -> np.ndarray:
    """棉纸：柔和大团絮 + 短绒纤维，低对比、软、无方向性。

    团絮 = fft 分形云；短绒 = 手绘弯曲纤维（浅色为主、少量深色）；
    Paper001 细颗粒只占很小权重，避免变成「粗纸」。
    """
    cloud_big = fft_noise(301, 2.9)
    cloud_mid = fft_noise(302, 2.0)
    floc = np.tanh(cloud_mid * 1.25)  # 团絮感：稍微压平大团，形成絮状块
    fibers = fiber_layer(303, count=210, length=(12, 44), width=(0.8, 1.8),
                         light_ratio=0.66, horizontal_bias=0.0, blur=1.35,
                         curvature=0.15, segments=10)
    grain = zscore(load_map("Paper001", "Displacement"))
    x = 0.72 * cloud_big + 0.50 * floc + 0.44 * fibers + 0.26 * grain
    return finalize(x, mean=0.600, std=0.132, clip_sigma=2.9)


def make_linen() -> np.ndarray:
    """亚麻：ambientCG Fabric036 真实亚麻平纹（经纬交织 + 纱线粗细不匀）。

    取 1K 的 Displacement（经纬立体感最强）为主，Color 的织纹/褶皱为辅；
    中心裁 768→512，让经纬在页面上约 2.5~3 个逻辑像素一根、能看出织法，
    再叠一点纸纤维细颗粒与缓慢厚薄，避免完全是块布。
    """
    weave = zscore(load_map("Fabric036", "Displacement", crop=768))
    tone = zscore(load_map("Fabric036", "Color", crop=768))
    grain = zscore(load_map("Paper001", "Displacement"))
    cloud = fft_noise(401, 2.7)
    x = 0.82 * weave + 0.42 * tone + 0.20 * grain + 0.22 * cloud
    return finalize(x, mean=0.560, std=0.178, clip_sigma=2.8)


def make_parchment() -> np.ndarray:
    """羊皮/旧纸：云状老化 + 皮面微孔 + 水渍/狐斑，颜色仍交给主题。

    底子：Paper006 的旧纸（真实纸面厚薄/纤维），叠 Leather025 的细腻羊皮面；
    宏观斑驳：fft 云为主（大团云 + 中频云 + 干缩起皱的柔和波痕）；
    微孔：Leather023 Displacement（很轻，只做「皮纸」的近看毛孔）；
    再加 8 处极淡的云状水渍 + 40 多个细小狐斑，让「旧」是自然长出来的，
    而不是贴在纸上的一块块深色污渍。
    """
    paper = zscore(load_map("Paper006", "Color"))
    vellum = zscore(load_map("Leather025", "Color"))
    pores = zscore(load_map("Leather023", "Displacement"))
    cloud = fft_noise(501, 3.1)
    cloud_mid = fft_noise(502, 2.25)
    wrinkle = zscore(-np.abs(fft_noise(505, 2.3)))
    stains = stamp_stains(503, count=8, radius=(9, 24))
    foxing = stamp_specks(504, count=42, sigma=(0.4, 1.2), amp=(0.9, 2.2),
                          light_ratio=0.18, cluster=False)
    x = (
        0.52 * paper
        + 0.30 * vellum
        + 0.78 * cloud
        + 0.32 * cloud_mid
        + 0.12 * pores
        + 0.20 * wrinkle
        - 0.18 * stains
        - 0.22 * foxing
    )
    return finalize(x, mean=0.552, std=0.184, clip_sigma=3.0)


def make_smooth() -> np.ndarray:
    """道林/胶版纸：极细几乎平，只有 Paper001 的细腻颗粒 + 稀疏小亮点。

    标准差刻意只有 0.066（旧贴图约 0.2），所以即使点开它也不会抢正文；
    约 150 个 0.6~1.3px 的微小白点 + 少量极淡云状厚薄，像胶版纸的纸屑反光。
    """
    grain = zscore(load_map("Paper001", "Displacement"))
    tone = zscore(load_map("Paper001", "Color"))
    cloud = fft_noise(601, 3.0)
    specks = stamp_specks(602, count=230, sigma=(0.50, 1.00), amp=(2.2, 5.4),
                          light_ratio=0.90)
    x = 0.72 * grain + 0.24 * tone + 0.30 * cloud + 0.70 * specks
    return finalize(x, mean=0.575, std=0.066, clip_sigma=3.8)


def make_bamboo() -> np.ndarray:
    """竹纸：真实纸纤维（Paper002）+ 长纤维 + 细雨帘纹 + 纸屑杂点。

    Paper002 的 Color 自带手工纸的细纤维和杂点；再手绘 240 根偏横向的长纤维，
    叠一层很淡的帘纹（竹帘抄纸的来纹）与深色纸屑，读出「粗中有细」的竹纸。
    """
    paper = zscore(load_map("Paper002", "Color"))
    grain = zscore(load_map("Paper001", "Displacement"))
    cloud = fft_noise(701, 2.7)
    fibers = fiber_layer(702, count=210, length=(18, 76), width=(0.8, 1.6),
                         light_ratio=0.52, horizontal_bias=0.62, blur=0.85,
                         curvature=0.12, segments=10)
    laid, _ = laid_lines(703, period=4.0, warp=1.7, chain_period=None)
    flecks = stamp_specks(704, count=120, sigma=(0.55, 1.6), amp=(0.8, 2.4),
                          light_ratio=0.32, cluster=True)
    x = (
        0.78 * paper
        + 0.40 * fibers
        + 0.58 * cloud
        + 0.24 * grain
        + 0.24 * laid
        + 0.42 * flecks
    )
    return finalize(x, mean=0.575, std=0.168, clip_sigma=3.0)


GENERATORS = {
    "laid": make_laid,
    "cotton": make_cotton,
    "linen": make_linen,
    "parchment": make_parchment,
    "smooth": make_smooth,
    "bamboo": make_bamboo,
}


# ---------------------------------------------------------------------------
# 输出 + 简单数据校验
# ---------------------------------------------------------------------------
def save_texture(name: str, arr: np.ndarray) -> Path:
    path = ASSETS / f"paper_{name}.png"
    img = Image.fromarray(np.round(arr * 255).astype(np.uint8), mode="L")
    img.save(path, optimize=True)
    a = np.asarray(Image.open(path), dtype=np.float32) / 255.0
    print(
        f"[write] {path.name:20s} {img.size[0]}x{img.size[1]} {img.mode} "
        f"mean={a.mean():.4f} std={a.std():.4f} "
        f"min={a.min():.0f} max={a.max():.0f} {path.stat().st_size / 1024:.0f}KB"
    )
    return path


def main(argv: list[str] | None = None) -> int:
    p = argparse.ArgumentParser(description="Generate 1.0 paper textures (512 grayscale PNG).")
    p.add_argument("--offline", action="store_true", help="不下载，只用 .tmp/paper_src 缓存")
    p.add_argument("--only", default="", help="逗号分隔：laid,cotton,linen,parchment,smooth,bamboo")
    p.add_argument("--preview", action="store_true", help="额外生成 .tmp/paper_preview/ 观感预览")
    args = p.parse_args(argv)

    ensure_sources(offline=args.offline)
    ASSETS.mkdir(parents=True, exist_ok=True)
    want = [s.strip() for s in args.only.split(",") if s.strip()] or list(GENERATORS)
    for name in want:
        if name not in GENERATORS:
            raise SystemExit(f"unknown texture '{name}' (choose from {', '.join(GENERATORS)})")
        save_texture(name, GENERATORS[name]())

    if args.preview:
        try:
            from preview_paper_textures import render_previews
        except ImportError:
            sys.path.insert(0, str(ROOT / "tools"))
            from preview_paper_textures import render_previews
        render_previews()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
