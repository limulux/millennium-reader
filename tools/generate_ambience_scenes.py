#!/usr/bin/env python3
"""生成 1.0 的 4 个内置 5 分钟环境音场景（全部程序化合成，无第三方采样）。

产物（assets/audio/ambience/，单声道 44.1kHz MP3 64kbps CBR，5:00）：
  scene_rain.mp3     雨夜书房：雨势渐强 → 隐约远雷 → 渐弱，屋檐滴水
  scene_hearth.mp3   炉火夜读：炉膛低鸣 + 柴火噼啪（偶发爆响）+ 低风
  scene_morning.mp3  晨光窗边：鸟鸣由远及近再远、微风、远处风铃
  scene_library.mp3  旧图书馆：room tone + 慢钟摆 + 翻纸声 + 远处木响

设计要点
--------
* **无缝循环**：所有噪声层都在频域按 300s 周期生成（FFT 周期噪声），
  慢包络由整数周期的低频噪声构成，事件按环形缓冲区（index mod N）落点；
  最后再显式做 3s 首尾等功率交叉淡化（对周期信号是恒等变换，保证接缝连续）。
* **情节起伏**：雨夜 / 炉火约 1:30 最强、4:15 最弱；晨光鸟鸣 1–3 分钟更近、
  前后更远；旧图书馆靠钟摆 / 翻纸 / 木响推进。另有只出现少数几次的“记忆点”
  事件（远雷 / 大爆响 / 风铃 / 木响）。
* **响度**：整体归一到 -23 LUFS（approx.），真峰值 ≤ -1.5 dBFS，安静不吵；
  在 App 内仍受「环境音音量」滑杆控制（AmbienceMixer 对整段成品使用与自定义音频
  相同的 4× 补偿）。
* **可复现**：每个场景固定随机种子；只依赖 numpy + ffmpeg（libmp3lame）。
  环境里的 ffmpeg 从 PATH 或 FFMPEG 环境变量读取。

用法：
  python tools/generate_ambience_scenes.py            # 生成全部 4 个
  python tools/generate_ambience_scenes.py --only rain
  python tools/generate_ambience_scenes.py --verify   # 只校验现有产物
"""

from __future__ import annotations

import argparse
import json
import math
import os
import re
import shutil
import subprocess
import sys
import tempfile
import time
import wave
from pathlib import Path

import numpy as np

SR = 44100
DURATION = 300.0
N = int(round(SR * DURATION))
XFADE_SECONDS = 3.0
TARGET_LUFS = -23.0
PEAK_CEILING_DB = -1.5
MP3_BITRATE = "64k"

TWO_PI = 2.0 * math.pi
PROJECT_ROOT = Path(__file__).resolve().parent.parent
DEFAULT_OUT_DIR = PROJECT_ROOT / "assets" / "audio" / "ambience"

SCENES = ("rain", "hearth", "morning", "library")
SCENE_TITLES = {
    "rain": "雨夜书房",
    "hearth": "炉火夜读",
    "morning": "晨光窗边",
    "library": "旧图书馆",
}


# --------------------------------------------------------------------------- #
# ffmpeg / ffprobe
# --------------------------------------------------------------------------- #

_KNOWN_FFMPEG = (
    r"C:\Users\12828\AppData\Local\Microsoft\WinGet\Packages"
    r"\Gyan.FFmpeg_Microsoft.Winget.Source_8wekyb3d8bbwe"
    r"\ffmpeg-9.1-full_build\bin\ffmpeg.exe"
)


def _find_ffmpeg() -> str:
    env = os.environ.get("FFMPEG")
    if env and Path(env).exists():
        return env
    found = shutil.which("ffmpeg")
    if found:
        return found
    if Path(_KNOWN_FFMPEG).exists():
        return _KNOWN_FFMPEG
    raise SystemExit("找不到 ffmpeg；请把它放进 PATH 或设置 FFMPEG 环境变量。")


def _ffprobe_for(ffmpeg: str) -> str:
    probe = Path(ffmpeg).with_name("ffprobe.exe" if os.name == "nt" else "ffprobe")
    if probe.exists():
        return str(probe)
    found = shutil.which("ffprobe")
    if found:
        return found
    raise SystemExit("找不到 ffprobe（应和 ffmpeg 在同一目录）。")


FFMPEG = _find_ffmpeg()
FFPROBE = _ffprobe_for(FFMPEG)


# --------------------------------------------------------------------------- #
# 基础 DSP（全部按 300s 周期构造，天然可循环）
# --------------------------------------------------------------------------- #


def _lp(f: np.ndarray, fc: float, order: float = 2.0) -> np.ndarray:
    """低通幅度响应。"""
    return 1.0 / np.sqrt(1.0 + (f / fc) ** (2.0 * order))


def _hp(f: np.ndarray, fc: float, order: float = 2.0) -> np.ndarray:
    """高通幅度响应。"""
    r = (f / fc) ** order
    return r / np.sqrt(1.0 + r * r)


def _band(f: np.ndarray, lo: float, hi: float, order: float = 2.0) -> np.ndarray:
    return _hp(f, lo, order) * _lp(f, hi, order)


def _norm_rms(x: np.ndarray) -> np.ndarray:
    """返回 RMS 归一化为 1 的副本（float32）。"""
    r = float(np.sqrt(np.mean(np.square(x, dtype=np.float64))))
    if not np.isfinite(r) or r < 1e-12:
        return x.astype(np.float32)
    return (x / r).astype(np.float32)


def _rms(x: np.ndarray) -> float:
    return float(np.sqrt(np.mean(np.square(x, dtype=np.float64))))


def _peak(x: np.ndarray) -> float:
    return float(np.max(np.abs(x))) if x.size else 0.0


def _gain_rms(x: np.ndarray, rms: float) -> np.ndarray:
    return _norm_rms(x) * np.float32(rms)


def _gain_peak(x: np.ndarray, peak: float) -> np.ndarray:
    p = _peak(x)
    if p < 1e-12:
        return x.astype(np.float32)
    return (x * (peak / p)).astype(np.float32)


def shaped_noise(rng: np.random.Generator, shape, rms: float = 1.0, n: int = N, sr: int = SR) -> np.ndarray:
    """频域整形高斯噪声；n 默认整段 300s，因频域滤波而严格周期。"""
    white = rng.standard_normal(n).astype(np.float32)
    spec = np.fft.rfft(white)
    f = np.fft.rfftfreq(n, 1.0 / sr)
    spec *= np.asarray(shape(f), dtype=np.float64)
    out = np.fft.irfft(spec, n).astype(np.float32)
    del white, spec
    out -= out.mean()
    return _gain_rms(out, rms)


def slow_mod(
    rng: np.random.Generator,
    fc: float = 0.08,
    depth: float = 0.4,
    floor: float = 0.15,
    n: int = N,
    sr: int = SR,
) -> np.ndarray:
    """周期性的缓慢随机包络（0 以上，均值约 1）。"""
    z = shaped_noise(
        rng,
        lambda f: _lp(f, fc, 2.0) * _hp(f, 0.004, 2.0),
        rms=1.0,
        n=n,
        sr=sr,
    )
    z = np.clip(z, -2.6, 2.6)
    mod = 1.0 + depth * z
    return np.clip(mod, floor, 1.0 + depth * 2.6).astype(np.float32)


def circular_convolve(x: np.ndarray, kernel: np.ndarray) -> np.ndarray:
    """环形卷积（首尾相接），用于脉冲串 × 短核。"""
    n = len(x)
    spec = np.fft.rfft(x)
    kspec = np.fft.rfft(np.asarray(kernel, dtype=np.float32), n)
    out = np.fft.irfft(spec * kspec, n).astype(np.float32)
    return out


def add_at(buf: np.ndarray, start_s: float, samples: np.ndarray, gain: float = 1.0) -> None:
    """把一段事件样本加到环形缓冲区的 start_s 处（越界自动绕回开头）。"""
    if samples.size == 0:
        return
    start = int(round(start_s * SR)) % N
    x = np.asarray(samples, dtype=np.float32) * np.float32(gain)
    m = x.size
    first = min(m, N - start)
    buf[start:start + first] += x[:first]
    if first < m:
        buf[:m - first] += x[first:]


def _env(n: int, attack_s: float, decay_s: float) -> np.ndarray:
    t = np.arange(n, dtype=np.float64) / SR
    env = np.exp(-t / max(decay_s, 1e-4))
    a = max(1, int(attack_s * SR))
    if a > 1:
        a = min(a, n)
        env[:a] *= np.linspace(0.0, 1.0, a, dtype=np.float64) ** 1.5
    return env


def noise_kernel(
    rng: np.random.Generator,
    decay_s: float = 0.01,
    lo: float = 800.0,
    hi: float = 5000.0,
    attack_s: float = 0.001,
    length_s: float | None = None,
) -> np.ndarray:
    """短噪声脉冲（用于雨点 / 柴火爆裂）。"""
    length_s = length_s or max(decay_s * 7.0, 0.012)
    n = int(length_s * SR)
    white = rng.standard_normal(n)
    spec = np.fft.rfft(white)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    spec *= _band(f, lo, hi, 2.0)
    x = np.fft.irfft(spec, n) * _env(n, attack_s, decay_s)
    p = _peak(x)
    return (x / p).astype(np.float32) if p > 0 else x.astype(np.float32)


def ping_kernel(
    rng: np.random.Generator,
    freq: float,
    decay_s: float = 0.08,
    partials=((1.0, 1.0), (2.0, 0.28), (3.01, 0.10)),
    attack_s: float = 0.002,
    length_s: float | None = None,
) -> np.ndarray:
    """阻尼正弦“叮/滴”声。"""
    n = int((length_s or decay_s * 7.0) * SR)
    t = np.arange(n, dtype=np.float64) / SR
    x = np.zeros(n, dtype=np.float64)
    for ratio, amp in partials:
        phase = rng.uniform(0.0, 0.25) * TWO_PI
        x += amp * np.sin(TWO_PI * freq * ratio * t + phase)
    x *= _env(n, attack_s, decay_s)
    p = _peak(x)
    return (x / p).astype(np.float32) if p > 0 else x.astype(np.float32)


def sample_times(
    rng: np.random.Generator,
    count: int,
    env_fn=None,
    duration: float = DURATION,
) -> np.ndarray:
    """按给定（≤1）的概率密度包络抽时间点；env_fn=None 为均匀分布。"""
    if env_fn is None:
        return np.sort(rng.uniform(0.0, duration, count))
    out: list[float] = []
    tries = 0
    while len(out) < count and tries < 60:
        need = count - len(out)
        cand = rng.uniform(0.0, duration, max(need * 3, 64))
        keep = cand[rng.random(cand.size) < env_fn(cand)]
        out.extend(keep.tolist())
        tries += 1
    if len(out) < count:
        out.extend(rng.uniform(0.0, duration, count - len(out)).tolist())
    return np.sort(np.asarray(out[:count])) if out else np.empty(0)


def _smoothstep(x: np.ndarray, center: float, width: float) -> np.ndarray:
    """在 center 附近从 0 升到 1 的 smoothstep，用于声音场景的分段增益。"""
    u = np.clip((x - center) / width, 0.0, 1.0)
    return u * u * (3.0 - 2.0 * u)


# --------------------------------------------------------------------------- #
# 雨夜书房
# --------------------------------------------------------------------------- #


def _thunder_kernel(rng: np.random.Generator, length_s: float = 11.0, attack_s: float = 1.5, decay_s: float = 2.6) -> np.ndarray:
    """远处闷雷：低频隆隆 + 中频滚动，起音慢、尾巴长。"""
    n = int(length_s * SR)
    t = np.arange(n, dtype=np.float64) / SR
    low = shaped_noise(
        rng,
        lambda f: _band(f, 26.0, 120.0, 2.0) / (1.0 + (f / 55.0) ** 2),
        rms=1.0,
        n=n,
    ).astype(np.float64)
    mid = shaped_noise(
        rng,
        lambda f: _band(f, 90.0, 360.0, 2.0),
        rms=1.0,
        n=n,
    ).astype(np.float64)
    env = (1.0 - np.exp(-t / attack_s)) * np.exp(-t / decay_s)
    # 滚动的几层起伏，别像一条匀速噪声
    roll = (
        0.70
        + 0.20 * np.sin(TWO_PI * 0.33 * t + rng.uniform(0, TWO_PI))
        + 0.12 * np.sin(TWO_PI * 0.71 * t + rng.uniform(0, TWO_PI))
    )
    x = (low * 0.92 + mid * 0.26) * env * roll
    tail = int(0.25 * SR)
    x[-tail:] *= np.linspace(1.0, 0.0, tail) ** 2
    return _gain_peak(x, 1.0)


def synth_rain(seed: int = 1101) -> dict[str, np.ndarray]:
    rng = np.random.default_rng(seed)
    t = np.arange(N, dtype=np.float32) / SR
    phase = TWO_PI * t / DURATION

    # 雨势：约 1:30 最密，约 4:15 最疏；首尾强度一致（周期弧线）。
    # 对比度给足一点（约 4 倍强弱 = 6dB+），不然 5 分钟里只剩一点点起伏。
    swell = 0.5 + 0.5 * np.sin(phase - 0.35)
    intensity = np.clip(
        0.40 + 0.58 * swell + 0.06 * np.sin(2.0 * phase + 0.9), 0.28, 1.05
    ).astype(np.float32)

    stems: dict[str, np.ndarray] = {}

    # 1) 雨幕嘶声：软一些的高频“沙沙”，不是刺耳的电视雪花。
    hiss = shaped_noise(
        rng,
        lambda f: _shape_hiss(f),
        rms=1.0,
    )
    hiss *= intensity * slow_mod(rng, fc=0.35, depth=0.07)
    stems["rain_hiss"] = _gain_rms(hiss, 0.44)

    # 2) 雨体：落在瓦片/窗棂上的中低频。
    body = shaped_noise(
        rng,
        lambda f: _band(f, 85.0, 650.0, 1.6) / np.sqrt(np.maximum(f, 70.0)),
        rms=1.0,
    )
    body *= intensity * slow_mod(rng, fc=0.22, depth=0.10)
    stems["rain_body"] = _gain_rms(body, 0.29)

    # 3) 远一点的雨雾 / 屋檐共鸣，垫住低频。
    roof = shaped_noise(
        rng,
        lambda f: _band(f, 42.0, 210.0, 1.7) / np.sqrt(np.maximum(f, 45.0)),
        rms=1.0,
    )
    roof *= slow_mod(rng, fc=0.08, depth=0.16)
    stems["rain_roof"] = _gain_rms(roof, 0.15)

    # 4) 细密雨点：稀疏脉冲 × 短噪声核，给出颗粒感。
    patter = np.zeros(N, dtype=np.float32)
    for lo, hi, decay, count, weight in (
        (1500.0, 5200.0, 0.0040, 2600, 0.60),
        (2400.0, 8200.0, 0.0025, 3200, 0.36),
        (900.0, 3200.0, 0.0070, 1500, 0.46),
    ):
        idx = rng.integers(0, N, count)
        # 限幅的近似对数正态：保留雨点的层次，又不让极少数离群脉冲把峰值顶爆
        # （峰值若远高于整体 RMS，母带时会被迫软削波，听感反而变硬）。
        amps = np.clip(
            rng.lognormal(mean=-0.3, sigma=0.34, size=count), 0.12, 2.2
        ).astype(np.float32)
        train = np.zeros(N, dtype=np.float32)
        np.add.at(train, idx, amps)
        kernel = noise_kernel(rng, decay_s=decay, lo=lo, hi=hi, attack_s=0.0008)
        layer = circular_convolve(train, kernel)
        patter += _gain_peak(layer, 1.0) * np.float32(weight)
        del train, layer
    # 脉冲层的绝对电平直接由单次点击的 gain 决定（核已峰值归一），
    # 不再按全段分位数/RMS 自动定标——稀疏事件用分位数会被大片静音带偏。
    patter *= 3.0 * intensity
    stems["rain_patter"] = patter

    # 5) 屋檐滴水：稀疏的“嗒”声，低音量点缀。
    drips = np.zeros(N, dtype=np.float32)
    drip_times = np.sort(rng.uniform(0.0, DURATION, 42))
    for ti in drip_times:
        if rng.random() < 0.62:
            freq = rng.uniform(430.0, 760.0)
            decay = rng.uniform(0.055, 0.11)
            partials = ((1.0, 1.0), (2.0, 0.30), (3.02, 0.10))
        else:
            freq = rng.uniform(1050.0, 1650.0)
            decay = rng.uniform(0.030, 0.065)
            partials = ((1.0, 1.0), (1.48, 0.28), (2.37, 0.10))
        k = ping_kernel(rng, freq, decay_s=decay, partials=partials, attack_s=0.0025)
        add_at(drips, float(ti), k, gain=float(rng.uniform(0.22, 0.46)))
    stems["rain_drips"] = drips

    # 6) 隐约远雷：1:44 一次稍近，3:56 一次更远；位置避开首尾接缝。
    thunder = np.zeros(N, dtype=np.float32)
    add_at(thunder, 103.5, _thunder_kernel(rng, length_s=11.5, attack_s=1.7, decay_s=2.7), 2.2)
    add_at(thunder, 236.0, _thunder_kernel(rng, length_s=10.0, attack_s=1.3, decay_s=2.2), 1.1)
    stems["rain_thunder"] = _gain_peak(thunder, 2.2)

    return stems


def _shape_hiss(f: np.ndarray) -> np.ndarray:
    """雨幕频谱：低频滚降、4–5k 略柔，2k 附近有一点厚度。"""
    base = _hp(f, 600.0, 1.35) * _lp(f, 5200.0, 1.45)
    mid = 0.32 * np.exp(-0.5 * ((np.log(np.maximum(f, 1.0)) - np.log(2100.0)) / 0.55) ** 2)
    return base + mid


# --------------------------------------------------------------------------- #
# 炉火夜读
# --------------------------------------------------------------------------- #


def synth_hearth(seed: int = 2202) -> dict[str, np.ndarray]:
    rng = np.random.default_rng(seed)
    t = np.arange(N, dtype=np.float32) / SR
    phase = TWO_PI * t / DURATION

    # 柴火活跃度：约 1:40 最旺、4:10 最弱。
    activity_np = np.clip(
        0.55 + 0.34 * np.sin(phase - 0.55) + 0.14 * np.sin(3.0 * phase + 0.4),
        0.10,
        1.05,
    ).astype(np.float32)

    def activity(times: np.ndarray) -> np.ndarray:
        p = TWO_PI * np.asarray(times, dtype=np.float64) / DURATION
        return np.clip(0.55 + 0.34 * np.sin(p - 0.55) + 0.14 * np.sin(3.0 * p + 0.4), 0.10, 1.05) / 1.04

    stems: dict[str, np.ndarray] = {}

    # 1) 炉膛低鸣：“火呼吸”，低频为主，带一点 2–3Hz 的跳动。
    roar = shaped_noise(
        rng,
        lambda f: _band(f, 32.0, 250.0, 1.5) / np.sqrt(np.maximum(f, 40.0)),
        rms=1.0,
    )
    roar *= slow_mod(rng, fc=1.7, depth=0.20) * slow_mod(rng, fc=0.11, depth=0.20)
    stems["fire_roar"] = _gain_rms(roar, 0.34)

    # 2) 火焰中频：比低鸣轻得多，沙沙的。
    flame = shaped_noise(rng, lambda f: _band(f, 180.0, 900.0, 1.4), rms=1.0)
    flame *= slow_mod(rng, fc=3.2, depth=0.32) * slow_mod(rng, fc=0.2, depth=0.14)
    stems["fire_flame"] = _gain_rms(flame, 0.14)

    # 3) 贴着窗缝的低风：慢起慢落，不盖过火声。
    wind = shaped_noise(
        rng,
        lambda f: _band(f, 65.0, 330.0, 1.5) / np.sqrt(np.maximum(f, 60.0)),
        rms=1.0,
    )
    wind *= slow_mod(rng, fc=0.11, depth=0.62, floor=0.08) * slow_mod(rng, fc=0.42, depth=0.14)
    stems["hearth_wind"] = _gain_rms(wind, 0.21)

    # 4) 细碎噼啪：密度随活跃度起伏；每种核频率/衰减不同。
    fine = np.zeros(N, dtype=np.float32)
    kernels_fine = [
        noise_kernel(rng, decay_s=0.0018, lo=1800.0, hi=6500.0, attack_s=0.0004, length_s=0.014),
        noise_kernel(rng, decay_s=0.0030, lo=1100.0, hi=4800.0, attack_s=0.0005, length_s=0.022),
        noise_kernel(rng, decay_s=0.0045, lo=700.0, hi=3200.0, attack_s=0.0006, length_s=0.032),
        noise_kernel(rng, decay_s=0.0024, lo=2500.0, hi=7500.0, attack_s=0.0004, length_s=0.018),
    ]
    times = sample_times(rng, 1500, env_fn=activity)
    for ti in times:
        k = kernels_fine[int(rng.integers(0, len(kernels_fine)))]
        g = float(rng.lognormal(mean=-0.35, sigma=0.42))
        add_at(fine, float(ti), k, gain=g * 0.30)
    # 细碎噼啪的峰值直接来自每次点击的 gain（核峰值 = 1）；统一乘一个
    # 保守的系数，让中位点击约 0.4、偶尔的脆响约 1.5（炉膛底噪 RMS≈0.43）。
    stems["fire_crackle_fine"] = fine * np.float32(1.8)

    # 5) 小爆响：约 90 声，略厚的“啪”。
    pops = np.zeros(N, dtype=np.float32)
    for ti in sample_times(rng, 90, env_fn=activity):
        decay = rng.uniform(0.010, 0.032)
        lo = rng.uniform(420.0, 900.0)
        hi = rng.uniform(2400.0, 4800.0)
        k = noise_kernel(rng, decay_s=decay, lo=lo, hi=hi, attack_s=0.0008)
        # 加一点体腔共鸣
        body_len = k.size
        tb = np.arange(body_len, dtype=np.float64) / SR
        body = np.sin(TWO_PI * rng.uniform(180.0, 420.0) * tb) * np.exp(-tb / (decay * 1.8))
        k = k + 0.35 * body * (np.max(np.abs(k)) / max(1e-9, np.max(np.abs(body))))
        add_at(pops, float(ti), k, gain=float(rng.uniform(0.22, 0.62)) * float(activity(np.array([ti]))[0]) + 0.12)
    stems["fire_crackle_pops"] = pops

    # 6) 偶发大爆响 + 柴块塌落。
    snaps = np.zeros(N, dtype=np.float32)
    for at, gain in ((47.0, 0.72), (103.0, 0.95), (118.0, 0.80), (161.0, 1.0), (234.0, 0.78), (281.0, 0.85)):
        # 清脆的裂口
        click = noise_kernel(rng, decay_s=0.004, lo=1200.0, hi=6500.0, attack_s=0.0004, length_s=0.03)
        # 木头的闷响
        n2 = int(0.16 * SR)
        t2 = np.arange(n2, dtype=np.float64) / SR
        thud = np.sin(TWO_PI * rng.uniform(90.0, 170.0) * t2) * np.exp(-t2 / 0.035)
        thud += 0.4 * np.sin(TWO_PI * rng.uniform(230.0, 380.0) * t2) * np.exp(-t2 / 0.022)
        pop = noise_kernel(rng, decay_s=0.022, lo=500.0, hi=3600.0, attack_s=0.0008, length_s=0.11)
        buf = np.zeros(int(0.18 * SR), dtype=np.float32)
        add_into = lambda dst, src, off, g: dst.__setitem__(
            slice(off, off + src.size), dst[off:off + src.size] + src[: dst.size - off] * g
        )
        add_into(buf, click, 0, 0.55)
        add_into(buf, pop, 0, 0.95)
        add_into(buf, thud.astype(np.float32), int(0.002 * SR), 0.75)
        buf = _gain_peak(buf, 1.0)
        add_at(snaps, at, buf, gain=gain)
    stems["fire_snaps"] = snaps * np.float32(1.15)

    # 7) 柴块落下的低沉“咚”（两次），不尖。
    logs = np.zeros(N, dtype=np.float32)
    for at, gain in ((86.0, 0.65), (206.0, 0.55)):
        n2 = int(0.7 * SR)
        t2 = np.arange(n2, dtype=np.float64) / SR
        f0 = rng.uniform(52.0, 68.0)
        k = (
            np.sin(TWO_PI * f0 * t2) * np.exp(-t2 / 0.11)
            + 0.4 * np.sin(TWO_PI * f0 * 2.1 * t2) * np.exp(-t2 / 0.07)
        )
        k *= _env(n2, 0.004, 0.2)
        k += 0.25 * shaped_noise(
            rng, lambda f: _band(f, 90.0, 500.0, 1.5), rms=1.0, n=n2
        ) * np.exp(-t2 / 0.05)
        add_at(logs, at, _gain_peak(k, 1.0), gain=gain)
    stems["fire_logs"] = logs * np.float32(1.1)

    return stems


# --------------------------------------------------------------------------- #
# 晨光窗边
# --------------------------------------------------------------------------- #


def _chirp_note(
    rng: np.random.Generator,
    f0: float,
    f1: float,
    duration_s: float,
    vibrato_hz: float = 0.0,
    vibrato_depth: float = 0.0,
    harmonic: float = 0.18,
    shape: str = "arc",
) -> np.ndarray:
    n = max(8, int(duration_s * SR))
    t = np.arange(n, dtype=np.float64) / SR
    u = t / duration_s
    if shape == "rise":
        f = f0 * (f1 / f0) ** (u ** 0.8)
    else:
        f = f0 * (f1 / f0) ** u
    if vibrato_depth > 0:
        f = f * (1.0 + vibrato_depth * np.sin(TWO_PI * vibrato_hz * t))
    phase = TWO_PI * np.cumsum(f) / SR
    x = np.sin(phase) + harmonic * np.sin(2.0 * phase + 0.35) + 0.4 * harmonic * np.sin(3.0 * phase + 0.7)
    env = np.sin(np.pi * np.clip(u, 0.0, 1.0)) ** 1.35
    return (x * env).astype(np.float32)


def _bird_phrase(rng: np.random.Generator, kind: str) -> np.ndarray:
    """合成一小句鸟鸣（单声道，峰值约 1）。"""
    pieces: list[tuple[float, np.ndarray]] = []
    cursor = 0.0
    if kind == "tweet":
        n_notes = int(rng.integers(2, 5))
        base = float(rng.uniform(2500.0, 3500.0))
        for i in range(n_notes):
            dur = float(rng.uniform(0.065, 0.13))
            f0 = base * float(rng.uniform(0.9, 1.12))
            f1 = f0 * (float(rng.uniform(1.12, 1.42)) if i % 2 == 0 else float(rng.uniform(0.74, 0.92)))
            note = _chirp_note(rng, f0, f1, dur, harmonic=0.16, shape="rise")
            pieces.append((cursor, note * np.float32(rng.uniform(0.75, 1.0))))
            cursor += dur + float(rng.uniform(0.035, 0.11))
    elif kind == "warble":
        n_notes = int(rng.integers(4, 9))
        base = float(rng.uniform(3100.0, 4100.0))
        for i in range(n_notes):
            dur = float(rng.uniform(0.04, 0.08))
            f0 = base * float(rng.uniform(0.88, 1.12))
            f1 = base * float(rng.uniform(0.85, 1.12))
            note = _chirp_note(
                rng,
                f0,
                f1,
                dur,
                vibrato_hz=float(rng.uniform(19.0, 34.0)),
                vibrato_depth=0.035,
                harmonic=0.12,
            )
            pieces.append((cursor, note * np.float32(rng.uniform(0.6, 0.95))))
            cursor += dur + float(rng.uniform(0.028, 0.07))
    elif kind == "trill":
        dur = float(rng.uniform(0.32, 0.62))
        base = float(rng.uniform(3500.0, 4500.0))
        n_notes = int(dur / 0.042)
        for i in range(n_notes):
            d = 0.036
            f0 = base * float(rng.uniform(0.92, 1.08))
            f1 = f0 * float(rng.uniform(0.94, 1.06))
            note = _chirp_note(rng, f0, f1, d, vibrato_hz=44.0, vibrato_depth=0.02, harmonic=0.1)
            pieces.append((i * 0.043, note * np.float32(0.55 + 0.3 * math.sin(math.pi * i / max(1, n_notes - 1)))))
        cursor = n_notes * 0.043
    elif kind == "peep":
        for i in range(int(rng.integers(1, 3))):
            dur = float(rng.uniform(0.075, 0.15))
            f0 = float(rng.uniform(4200.0, 5500.0))
            f1 = f0 * float(rng.uniform(0.9, 1.08))
            note = _chirp_note(rng, f0, f1, dur, harmonic=0.2)
            pieces.append((cursor, note * np.float32(0.8)))
            cursor += dur + float(rng.uniform(0.07, 0.16))
    else:  # soft two-note "coo"
        for i, f in enumerate((float(rng.uniform(620, 720)), float(rng.uniform(560, 650)))):
            dur = float(rng.uniform(0.18, 0.28))
            note = _chirp_note(rng, f, f * 0.94, dur, vibrato_hz=7.0, vibrato_depth=0.012, harmonic=0.28)
            pieces.append((0.3 * i, note * np.float32(0.7)))
        cursor = 0.7

    total = int((cursor + 0.06) * SR)
    buf = np.zeros(max(total, 1), dtype=np.float32)
    for offset, note in pieces:
        start = int(offset * SR)
        end = min(start + note.size, buf.size)
        buf[start:end] += note[: end - start]
    return _gain_peak(buf, 1.0)


def _lowpass_small(x: np.ndarray, fc: float) -> np.ndarray:
    n = len(x)
    spec = np.fft.rfft(x.astype(np.float64))
    f = np.fft.rfftfreq(n, 1.0 / SR)
    spec *= _lp(f, fc, 1.6)
    return np.fft.irfft(spec, n).astype(np.float32)


def _chime_kernel(rng: np.random.Generator, base: float, decay_s: float = 2.1, length_s: float = 5.0) -> np.ndarray:
    """远处风铃：非谐泛音 + 轻微拍频，长衰减。"""
    n = int(length_s * SR)
    t = np.arange(n, dtype=np.float64) / SR
    x = np.zeros(n, dtype=np.float64)
    ratios = (1.0, 1.52, 2.03, 2.71, 3.42)
    amps = (1.0, 0.52, 0.32, 0.18, 0.10)
    decays = (decay_s, decay_s * 0.72, decay_s * 0.52, decay_s * 0.38, decay_s * 0.28)
    for ratio, amp, d in zip(ratios, amps, decays):
        f = base * ratio * (1.0 + rng.uniform(-0.004, 0.004))
        beat = f * (1.0 + rng.uniform(0.0008, 0.0022))
        x += amp * (
            np.sin(TWO_PI * f * t + rng.uniform(0, TWO_PI))
            + 0.35 * np.sin(TWO_PI * beat * t + rng.uniform(0, TWO_PI))
        ) * np.exp(-t / d)
    x *= _env(n, 0.004, decay_s * 2.4)
    tail = int(0.4 * SR)
    x[-tail:] *= np.linspace(1.0, 0.0, tail) ** 2
    return _gain_peak(x, 1.0)


def _reverb_ir(rng: np.random.Generator, decay_s: float = 1.0, length_s: float = 2.2, lo: float = 250.0, hi: float = 3800.0) -> np.ndarray:
    n = int(length_s * SR)
    t = np.arange(n, dtype=np.float64) / SR
    x = shaped_noise(rng, lambda f: _band(f, lo, hi, 1.5), rms=1.0, n=n).astype(np.float64)
    x *= np.exp(-t / decay_s) * (1.0 - np.exp(-t / 0.015))
    tail = int(0.15 * SR)
    x[-tail:] *= np.linspace(1.0, 0.0, tail) ** 2
    x = x / math.sqrt(float(np.sum(x * x)))  # 能量归一
    return x.astype(np.float32)


def synth_morning(seed: int = 3303) -> dict[str, np.ndarray]:
    rng = np.random.default_rng(seed)
    stems: dict[str, np.ndarray] = {}

    # 1) 晨风：比雨夜更轻、更亮一点。
    air = shaped_noise(
        rng,
        lambda f: _band(f, 190.0, 1500.0, 1.3) / np.sqrt(np.maximum(f, 110.0)),
        rms=1.0,
    )
    air *= slow_mod(rng, fc=0.09, depth=0.52, floor=0.12) * slow_mod(rng, fc=0.5, depth=0.10)
    stems["morning_air"] = _gain_rms(air, 0.26)

    # 2) 叶梢的细碎风声：很轻，带出“窗外”的空气感。
    leaves = shaped_noise(rng, lambda f: _band(f, 1800.0, 6200.0, 1.4), rms=1.0)
    leaves *= slow_mod(rng, fc=0.12, depth=0.58, floor=0.08)
    stems["morning_leaves"] = _gain_rms(leaves, 0.055)

    # 3) 室内很轻的暖底噪（贴着窗边听，不是站在旷野里）。
    room = shaped_noise(
        rng,
        lambda f: _band(f, 34.0, 190.0, 1.5) / np.sqrt(np.maximum(f, 40.0)),
        rms=1.0,
    )
    room *= slow_mod(rng, fc=0.07, depth=0.16)
    stems["morning_room"] = _gain_rms(room, 0.115)

    # 4) 鸟鸣：0–1 分钟远处零星 → 1–3 分钟近些、密些 → 3–5 分钟又退远。
    dry_birds = np.zeros(N, dtype=np.float32)
    kinds = ("tweet", "tweet", "warble", "warble", "trill", "peep", "coo")
    schedule: list[tuple[float, bool, float]] = []
    for ti in sorted(rng.uniform(6.0, 58.0, 5)):
        schedule.append((float(ti), False, float(rng.uniform(0.55, 0.80))))
    for ti in sorted(rng.uniform(62.0, 186.0, 17)):
        near = bool(rng.random() < 0.58)
        schedule.append((float(ti), near, float(rng.uniform(0.85, 1.15)) if near else float(rng.uniform(0.6, 0.85))))
    for ti in sorted(rng.uniform(195.0, 286.0, 9)):
        near = bool(rng.random() < 0.22)
        schedule.append((float(ti), near, float(rng.uniform(0.75, 1.0)) if near else float(rng.uniform(0.45, 0.7))))
    for at, near, strength in schedule:
        kind = kinds[int(rng.integers(0, len(kinds)))]
        phrase = _bird_phrase(rng, kind)
        if not near:
            phrase = _lowpass_small(phrase, float(rng.uniform(2800.0, 4200.0)))
            phrase = _gain_peak(phrase, 1.0)
        add_at(dry_birds, at, phrase, gain=strength)
    stems["morning_birds"] = _gain_peak(dry_birds, 0.70)

    # 给鸟鸣一个很浅的院子回声，远近更有层次。
    ir = _reverb_ir(rng, decay_s=0.9, length_s=2.0, lo=350.0, hi=3600.0)
    wet = circular_convolve(dry_birds, ir)
    wet = _gain_rms(wet, _rms(dry_birds) * 0.30)
    stems["morning_birds_verb"] = _gain_peak(wet, 0.22)

    # 5) 远处风铃：约 0:38 一声很轻的、2:23 和 4:11 各一小串。
    chimes = np.zeros(N, dtype=np.float32)
    add_at(chimes, 37.5, _chime_kernel(rng, 392.0, decay_s=2.4, length_s=5.0), 0.34)
    add_at(chimes, 143.2, _chime_kernel(rng, 1174.7, decay_s=1.8, length_s=4.4), 0.55)
    add_at(chimes, 145.7, _chime_kernel(rng, 1568.0, decay_s=1.5, length_s=3.8), 0.38)
    add_at(chimes, 251.3, _chime_kernel(rng, 1046.5, decay_s=2.0, length_s=4.6), 0.48)
    add_at(chimes, 253.4, _chime_kernel(rng, 1318.5, decay_s=1.6, length_s=4.0), 0.32)
    stems["morning_chimes"] = _gain_peak(chimes, 0.42)

    return stems


# --------------------------------------------------------------------------- #
# 旧图书馆
# --------------------------------------------------------------------------- #


def _paper_rustle(rng: np.random.Generator, duration_s: float = 0.62) -> np.ndarray:
    """一页纸被翻起的软响：两段气声 + 纸页抖动 + 几粒脆响。"""
    n = int(duration_s * SR)
    t = np.arange(n, dtype=np.float64) / SR
    white = rng.standard_normal(n)
    spec = np.fft.rfft(white)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    spec *= _band(f, 900.0, 5200.0, 1.4) * (0.7 + 0.3 * _lp(f, 2500.0, 1.0))
    air = np.fft.irfft(spec, n)
    u = t / duration_s
    bump1 = np.exp(-0.5 * ((u - 0.26) / 0.14) ** 2)
    bump2 = 0.72 * np.exp(-0.5 * ((u - 0.63) / 0.17) ** 2)
    env = (bump1 + bump2) * (0.62 + 0.38 * np.sin(TWO_PI * rng.uniform(17.0, 31.0) * t + rng.uniform(0, TWO_PI)) ** 2)
    x = air * env
    # 几粒纸纤维的脆响
    grains = np.zeros(n, dtype=np.float64)
    for _ in range(int(rng.integers(4, 9))):
        at = int(rng.uniform(0.06, 0.8) * n)
        g = noise_kernel(rng, decay_s=rng.uniform(0.002, 0.006), lo=1800.0, hi=7000.0, attack_s=0.0005, length_s=0.03).astype(np.float64)
        end = min(n, at + g.size)
        grains[at:end] += g[: end - at] * rng.uniform(0.15, 0.45)
    x = x / max(1e-9, _peak(x)) + grains
    x *= _env(n, 0.02, duration_s * 0.44)
    return _gain_peak(x, 1.0)


def _creak_kernel(rng: np.random.Generator, duration_s: float = 1.0) -> np.ndarray:
    """远处木地板/门轴的吱呀：低频滑音 + 粘滞脉冲。"""
    n = int(duration_s * SR)
    t = np.arange(n, dtype=np.float64) / SR
    u = t / duration_s
    f0 = rng.uniform(120.0, 185.0)
    f1 = f0 * rng.uniform(0.68, 0.9)
    f = f0 + (f1 - f0) * (u ** 1.3)
    ph = TWO_PI * np.cumsum(f) / SR
    tone = np.sin(ph) + 0.32 * np.sin(2.0 * ph + 0.4) + 0.14 * np.sin(3.01 * ph + 1.1)
    stick = 0.5 + 0.5 * np.sin(TWO_PI * rng.uniform(5.0, 11.0) * t + rng.uniform(0, TWO_PI)) ** 3
    noise = shaped_noise(rng, lambda ff: _band(ff, 140.0, 750.0, 1.6), rms=1.0, n=n).astype(np.float64)
    env = np.sin(np.pi * u) ** 1.6
    x = (0.8 * tone * stick + 0.32 * noise) * env
    return _gain_peak(x, 1.0)


def _wood_knock(rng: np.random.Generator) -> np.ndarray:
    """远处合上厚书 / 木头的闷响。"""
    n = int(0.55 * SR)
    t = np.arange(n, dtype=np.float64) / SR
    f0 = rng.uniform(72.0, 110.0)
    x = np.sin(TWO_PI * f0 * t) * np.exp(-t / 0.07)
    x += 0.42 * np.sin(TWO_PI * f0 * 1.9 * t + 0.3) * np.exp(-t / 0.045)
    x += 0.2 * np.sin(TWO_PI * f0 * 3.1 * t + 1.0) * np.exp(-t / 0.03)
    x *= _env(n, 0.004, 0.12)
    noise = shaped_noise(rng, lambda f: _band(f, 120.0, 900.0, 1.5), rms=1.0, n=n).astype(np.float64)
    x += 0.3 * noise * np.exp(-t / 0.03)
    tail = int(0.1 * SR)
    x[-tail:] *= np.linspace(1.0, 0.0, tail)
    return _gain_peak(x, 1.0)


def _clock_tick(rng: np.random.Generator, base: float, decay: float, low: bool = False) -> np.ndarray:
    """老座钟的嘀/嗒：一点金属泛音 + 短促机械噪声。"""
    n = int(0.12 * SR)
    t = np.arange(n, dtype=np.float64) / SR
    x = np.zeros(n, dtype=np.float64)
    x += 1.0 * np.sin(TWO_PI * base * t + rng.uniform(0, 0.4)) * np.exp(-t / decay)
    x += 0.45 * np.sin(TWO_PI * base * 2.37 * t + 0.5) * np.exp(-t / (decay * 0.55))
    x += 0.22 * np.sin(TWO_PI * base * 3.9 * t + 0.2) * np.exp(-t / (decay * 0.32))
    if low:
        x += 0.7 * np.sin(TWO_PI * base * 0.5 * t) * np.exp(-t / (decay * 1.3))
    click = noise_kernel(rng, decay_s=0.0028, lo=1600.0, hi=7000.0, attack_s=0.0003, length_s=0.018).astype(np.float64)
    x[: click.size] += 0.55 * click
    x *= _env(n, 0.0008, decay * 2.2)
    return _gain_peak(x, 1.0)


def synth_library(seed: int = 4404) -> dict[str, np.ndarray]:
    rng = np.random.default_rng(seed)
    stems: dict[str, np.ndarray] = {}

    # 1) 老屋 room tone：很低的木构/空腔共鸣。
    low = shaped_noise(
        rng,
        lambda f: _band(f, 28.0, 140.0, 1.6) / np.sqrt(np.maximum(f, 35.0)),
        rms=1.0,
    )
    low *= slow_mod(rng, fc=0.06, depth=0.22)
    stems["library_low"] = _gain_rms(low, 0.29)

    # 2) 大房间的空气声。
    air = shaped_noise(
        rng,
        lambda f: _band(f, 140.0, 850.0, 1.7) / np.sqrt(np.maximum(f, 110.0)),
        rms=1.0,
    )
    air *= slow_mod(rng, fc=0.09, depth=0.28)
    stems["library_air"] = _gain_rms(air, 0.17)

    # 3) 很轻的高频空气（不至于像死寂的录音棚）。
    hiss = shaped_noise(rng, lambda f: _band(f, 1300.0, 5800.0, 1.6), rms=1.0)
    stems["library_hiss"] = _gain_rms(hiss, 0.030)

    # 4) 慢钟摆：1.2s 一个嘀/嗒，250 下正好 300s，首尾仍是 tick→tock 交替。
    clock = np.zeros(N, dtype=np.float32)
    tick = _clock_tick(rng, 2350.0, 0.020)
    tock = _clock_tick(rng, 1560.0, 0.028, low=True)
    n_ticks = 250
    step = DURATION / n_ticks  # 1.2s
    for i in range(n_ticks):
        at = i * step + rng.uniform(-0.0025, 0.0025)
        add_at(clock, at, tick if i % 2 == 0 else tock, gain=(0.80 if i % 2 == 0 else 0.64) * rng.uniform(0.92, 1.0))
    stems["library_clock"] = _gain_peak(clock, 0.31)

    # 5) 翻纸声：每隔 40–55s 一页，安静地翻。
    paper = np.zeros(N, dtype=np.float32)
    for at, gain in ((31.0, 0.88), (73.0, 1.0), (119.0, 0.82), (170.0, 0.95), (214.0, 0.78), (263.0, 0.9)):
        add_at(paper, at, _paper_rustle(rng, duration_s=float(rng.uniform(0.5, 0.72))), gain=gain)
    stems["library_pages"] = _gain_peak(paper, 0.38)

    # 6) 远处木响：地板吱呀。
    creaks = np.zeros(N, dtype=np.float32)
    for at, gain in ((47.0, 0.62), (96.0, 0.85), (154.0, 0.68), (222.0, 0.8), (284.0, 0.58)):
        add_at(creaks, at, _creak_kernel(rng, duration_s=float(rng.uniform(0.7, 1.25))), gain=gain)
    stems["library_creaks"] = _gain_peak(creaks, 0.38)

    # 7) 合上厚书似的闷响（很轻，两下）。
    knocks = np.zeros(N, dtype=np.float32)
    add_at(knocks, 137.0, _wood_knock(rng), 0.85)
    add_at(knocks, 252.0, _wood_knock(rng), 0.62)
    stems["library_knocks"] = _gain_peak(knocks, 0.34)

    # 整组给一层很浅的大厅回响，让钟摆 / 翻纸 / 木响在同一个空间里。
    dry_names = ["library_pages", "library_creaks", "library_knocks", "library_clock"]
    dry = np.zeros(N, dtype=np.float32)
    for name in dry_names:
        dry += stems[name]
    ir = _reverb_ir(rng, decay_s=1.15, length_s=2.6, lo=220.0, hi=3200.0)
    wet = circular_convolve(dry, ir)
    stems["library_verb"] = _gain_rms(wet, 0.026)

    return stems


# --------------------------------------------------------------------------- #
# 混音 / 母带 / 校验
# --------------------------------------------------------------------------- #


def mix_stems(stems: dict[str, np.ndarray]) -> np.ndarray:
    total = np.zeros(N, dtype=np.float32)
    for name, x in stems.items():
        assert x.size == N, f"stem {name} 长度 {x.size} != {N}"
        total += x
    return total


def seam_power_crossfade(x: np.ndarray, seconds: float = XFADE_SECONDS) -> np.ndarray:
    """显式首尾交叉淡化（把“结尾之后的延续”叠回开头）。

    这里有一点容易写反：循环接缝处要接上的不是“最后 m 个样本”，而是接在结尾
    后面的那一小段延续。整段按 300s 周期合成时，这段延续就是 ``x[:m]``，
    因此等增益交叉淡化后 ``out[:m] == x[:m]``（恒等）。之所以仍然保留这个
    函数，是把它当作循环约定的显式落点：以后若某层改成非周期素材，
    只要把 ``continuation`` 换成长度足够的真实延续，同一公式即可真正消除接缝。

    注意不能用等功率权重再除以 sqrt(w²+(1-w)²)：那会把“同一段信号与自己
    交叉”的中间部分抬亮 +3dB。
    """
    n = x.size
    m = min(int(seconds * SR), n // 2)
    w = 0.5 - 0.5 * np.cos(np.linspace(0.0, math.pi, m, dtype=np.float64))
    head = x[:m].astype(np.float64)
    continuation = x[:m].astype(np.float64)  # 周期延拓：x[n + t] == x[t]
    out = x.copy()
    out[:m] = (head * w + continuation * (1.0 - w)).astype(np.float32)
    return out


def _write_wav(path: Path, x: np.ndarray, sr: int = SR) -> None:
    pcm = np.clip(np.round(x.astype(np.float64) * 32767.0), -32768.0, 32767.0).astype("<i2")
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes(pcm.tobytes())


def _read_wav_mono(path: Path) -> np.ndarray:
    with wave.open(str(path), "rb") as w:
        assert w.getnchannels() == 1
        assert w.getsampwidth() == 2
        sr = w.getframerate()
        data = np.frombuffer(w.readframes(w.getnframes()), dtype="<i2").astype(np.float32)
    return data / 32768.0


def _integrated_lufs(path: Path) -> tuple[float, float]:
    """返回 (integrated LUFS, true peak dBFS)。"""
    proc = subprocess.run(
        [FFMPEG, "-hide_banner", "-nostats", "-i", str(path), "-filter_complex", "ebur128=peak=true", "-f", "null", "-"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
    )
    text = proc.stderr
    loud = re.findall(r"I:\s+(-?[\d.]+)\s+LUFS", text)
    peaks = re.findall(r"Peak:\s+(-?[\d.]+)\s+dBFS", text)
    if not loud:
        raise RuntimeError(f"ebur128 读取失败：{text[-800:]}")
    return float(loud[-1]), float(peaks[-1]) if peaks else float("nan")


def master(x: np.ndarray, target_lufs: float, peak_ceiling_db: float, workdir: Path, name: str) -> tuple[np.ndarray, float, float]:
    """线性增益到目标 LUFS；只有极少数峰值用 tanh 软限幅压到 ceiling 以下。"""
    ceiling = 10.0 ** (peak_ceiling_db / 20.0)
    y = x.astype(np.float64)
    y -= y.mean()
    p = float(np.max(np.abs(y)))
    if p < 1e-9:
        raise RuntimeError("静音混音")
    y *= 0.8 / p
    probe = workdir / f"{name}_probe.wav"
    _write_wav(probe, y)
    l0, _ = _integrated_lufs(probe)
    y *= 10.0 ** ((target_lufs - l0) / 20.0)
    l, tp = l0, -999.0
    for _ in range(6):
        peak = float(np.max(np.abs(y)))
        if peak > ceiling:
            y = np.tanh(y / ceiling) * ceiling
        _write_wav(probe, y)
        l, tp = _integrated_lufs(probe)
        diff = target_lufs - l
        if abs(diff) <= 0.05:
            break
        y *= 10.0 ** (diff / 20.0)
    _write_wav(probe, y)
    l, tp = _integrated_lufs(probe)
    return y.astype(np.float32), l, tp


def seam_report(x: np.ndarray) -> dict[str, float]:
    # 用 0.5s 窗看首尾能量：0.05s 对稀疏雨点/柴火太短，会被一两粒事件带偏。
    window = int(0.5 * SR)
    head = x[:window]
    tail = x[-window:]
    jump = abs(float(x[0]) - float(x[-1]))
    diffs = np.abs(np.diff(x[: int(0.5 * SR)]))
    p999 = float(np.percentile(diffs, 99.9))
    rms_h = _rms(head)
    rms_t = _rms(tail)
    return {
        "seam_jump": jump,
        "interior_p999_diff": p999,
        "head_rms_db": 20.0 * math.log10(max(rms_h, 1e-9)),
        "tail_rms_db": 20.0 * math.log10(max(rms_t, 1e-9)),
        "head_tail_rms_delta_db": 20.0 * math.log10(max(rms_h, 1e-9) / max(rms_t, 1e-9)),
        "window_seconds": 0.5,
    }


def encode_mp3(wav: Path, out: Path, title: str) -> None:
    out.parent.mkdir(parents=True, exist_ok=True)
    cmd = [
        FFMPEG, "-y", "-hide_banner", "-loglevel", "error",
        "-i", str(wav),
        "-ac", "1", "-ar", str(SR),
        "-codec:a", "libmp3lame", "-b:a", MP3_BITRATE,
        "-compression_level", "2",
        "-id3v2_version", "3",
        "-metadata", f"title={title}",
        "-metadata", "artist=纸间藏书",
        "-metadata", "album=内置环境音场景",
        str(out),
    ]
    subprocess.run(cmd, check=True)


def probe_media(path: Path) -> dict:
    out = subprocess.check_output(
        [
            FFPROBE, "-v", "error",
            "-show_entries", "format=duration,bit_rate,size:stream=codec_name,sample_rate,channels,bit_rate",
            "-of", "json", str(path),
        ],
        text=True,
        encoding="utf-8",
    )
    return json.loads(out)


def verify_output(out: Path, workdir: Path) -> dict:
    """校验 MP3：时长 / 码率 / 声道 / 体积 / 解码后的循环接缝。"""
    info = probe_media(out)
    fmt = info.get("format", {})
    stream = (info.get("streams") or [{}])[0]
    duration = float(fmt.get("duration", 0.0))
    decoded_wav = workdir / f"decoded_{out.stem}.wav"
    subprocess.run(
        [FFMPEG, "-y", "-hide_banner", "-loglevel", "error", "-i", str(out), "-ac", "1", "-ar", str(SR), str(decoded_wav)],
        check=True,
    )
    decoded = _read_wav_mono(decoded_wav)
    seam = seam_report(decoded)
    # 与解码后的整体峰值/响度一起判断接缝有没有“啪”一下。
    peak = float(np.max(np.abs(decoded)))
    return {
        "file": out.name,
        "duration_s": round(duration, 3),
        "codec": stream.get("codec_name"),
        "sample_rate": int(stream.get("sample_rate", 0)),
        "channels": int(stream.get("channels", 0)),
        "bit_rate_kbps": round(float(stream.get("bit_rate", 0.0)) / 1000.0, 1),
        "size_bytes": out.stat().st_size,
        "decoded_seconds": round(decoded.size / SR, 3),
        "decoded_peak_dbfs": round(20.0 * math.log10(max(peak, 1e-9)), 2),
        "seam_jump": round(seam["seam_jump"], 6),
        "interior_p999_diff": round(seam["interior_p999_diff"], 6),
        "head_tail_rms_delta_db": round(seam["head_tail_rms_delta_db"], 2),
    }


def _stem_table(stems: dict[str, np.ndarray]) -> str:
    rows = []
    for name, x in stems.items():
        p999 = float(np.percentile(np.abs(x), 99.9))
        rows.append(
            f"    {name:22s} rms={_rms(x):.4f}  peak={_peak(x):.4f}  p99.9={p999:.4f}"
        )
    return "\n".join(rows)


def build_scene(name: str, out_dir: Path, workdir: Path, keep_wav: bool = False) -> dict:
    t0 = time.time()
    builders = {
        "rain": synth_rain,
        "hearth": synth_hearth,
        "morning": synth_morning,
        "library": synth_library,
    }
    stems = builders[name]()
    print(f"\n[{name}] 分层（未母带，相对电平）:\n{_stem_table(stems)}", flush=True)
    mix = mix_stems(stems)
    mix = seam_power_crossfade(mix)
    mastered, lufs, tp = master(mix, TARGET_LUFS, PEAK_CEILING_DB, workdir, name)
    seam = seam_report(mastered)
    wav = workdir / f"scene_{name}_master.wav"
    _write_wav(wav, mastered)
    out = out_dir / f"scene_{name}.mp3"
    encode_mp3(wav, out, f"{SCENE_TITLES[name]} · 内置环境音")
    report = verify_output(out, workdir)
    report.update(
        {
            "title": SCENE_TITLES[name],
            "target_lufs": TARGET_LUFS,
            "mastered_lufs": round(lufs, 2),
            "mastered_true_peak_dbfs": round(tp, 2),
            "pre_encode_seam_jump": round(seam["seam_jump"], 6),
            "pre_encode_interior_p999": round(seam["interior_p999_diff"], 6),
            "pre_encode_head_tail_db": round(seam["head_tail_rms_delta_db"], 2),
            "size_mb": round(out.stat().st_size / (1024 * 1024), 2),
            "elapsed_s": round(time.time() - t0, 1),
        }
    )
    if not keep_wav:
        for f in (wav, workdir / f"{name}_probe.wav", workdir / f"decoded_scene_{name}.wav"):
            try:
                f.unlink()
            except OSError:
                pass
    return report


def print_report(reports: list[dict]) -> None:
    print("\n=== 环境音场景生成报告 ===")
    print(f"{'file':20s} {'title':8s} {'dur(s)':>8s} {'kbps':>6s} {'MB':>6s} {'LUFS':>7s} {'TP':>7s} {'seam':>9s} {'p99.9':>9s} {'h/t dB':>8s}")
    for r in reports:
        # --verify 只读文件头 / 解码接缝，不重新做响度分析；此时用 "--" 占位。
        lufs = f"{r['mastered_lufs']:7.2f}" if "mastered_lufs" in r else f"{'--':>7s}"
        tp = (
            f"{r['mastered_true_peak_dbfs']:7.2f}"
            if "mastered_true_peak_dbfs" in r
            else f"{'--':>7s}"
        )
        print(
            f"{r['file']:20s} {r.get('title',''):8s} {r['duration_s']:8.2f} {r['bit_rate_kbps']:6.1f} "
            f"{r['size_bytes']/1048576:6.2f} {lufs} {tp} "
            f"{r['seam_jump']:9.5f} {r['interior_p999_diff']:9.5f} {r['head_tail_rms_delta_db']:8.2f}"
        )
    total = sum(r["size_bytes"] for r in reports)
    print(f"合计 {len(reports)} 个场景 {total} 字节 = {total/1048576:.2f} MB；目标 ≤ 14MB。")
    ok = True
    for r in reports:
        problems = []
        if not (294.0 <= r["duration_s"] <= 306.0):
            problems.append(f"时长 {r['duration_s']}s 不在 5:00±6s")
        if r["channels"] != 1:
            problems.append("不是单声道")
        if not (64.0 <= r["bit_rate_kbps"] <= 96.0):
            problems.append(f"码率 {r['bit_rate_kbps']}kbps 不在 64–96")
        if r["seam_jump"] > max(r["interior_p999_diff"] * 2.5, 0.01):
            problems.append(f"解码后接缝跳变 {r['seam_jump']:.5f} 偏大")
        if abs(r["head_tail_rms_delta_db"]) > 1.5:
            problems.append(f"首尾 0.5s 能量差 {r['head_tail_rms_delta_db']:.2f}dB 偏大")
        if problems:
            ok = False
            print(f"  [FAIL] {r['file']}: " + "; ".join(problems))
    print("校验：" + ("全部通过 [OK]" if ok else "存在问题 [FAIL]"))
    if not ok:
        raise SystemExit(1)


def main() -> None:
    # Windows 控制台默认 GBK：强制 UTF-8，避免中文/校验符号直接抛 UnicodeEncodeError。
    for stream in (sys.stdout, sys.stderr):
        try:
            stream.reconfigure(encoding="utf-8", errors="replace")
        except Exception:
            pass
    parser = argparse.ArgumentParser(description="生成 4 个内置 5 分钟环境音场景")
    parser.add_argument("--only", default="", help="只生成指定场景，逗号分隔：rain,hearth,morning,library")
    parser.add_argument("--out-dir", default=str(DEFAULT_OUT_DIR))
    parser.add_argument("--verify", action="store_true", help="只校验现有产物（不解码/合成）")
    parser.add_argument("--keep-wav", action="store_true", help="保留中间母带 WAV")
    parser.add_argument("--report", default="", help="可选：把报告写成 JSON 文件")
    args = parser.parse_args()

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    names = [n.strip().lower() for n in args.only.split(",") if n.strip()] or list(SCENES)
    for n in names:
        if n not in SCENES:
            raise SystemExit(f"未知场景：{n}（可选 {', '.join(SCENES)}）")

    workdir = Path(tempfile.mkdtemp(prefix="ambience_scenes_"))
    reports: list[dict] = []
    try:
        for n in names:
            out = out_dir / f"scene_{n}.mp3"
            if args.verify:
                if not out.exists():
                    raise SystemExit(f"缺少产物：{out}")
                r = verify_output(out, workdir)
                r.update({"title": SCENE_TITLES[n], "size_mb": round(out.stat().st_size / 1048576, 2)})
                reports.append(r)
            else:
                reports.append(build_scene(n, out_dir, workdir, keep_wav=args.keep_wav))
        print_report(reports)
        if args.report:
            Path(args.report).write_text(json.dumps(reports, ensure_ascii=False, indent=2), encoding="utf-8")
    finally:
        if not args.keep_wav:
            shutil.rmtree(workdir, ignore_errors=True)


if __name__ == "__main__":
    main()
