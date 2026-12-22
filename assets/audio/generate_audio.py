#!/usr/bin/env python3
"""曹县校园探索 v0.1.2 音效程序化合成（许可自有，无第三方采样）。

全部声音由本脚本用 numpy 合成：噪声滤波 / 正弦与谐波 / FM 扫频 / 人声感音节脉冲。
格式：22050 Hz、单声道、16-bit WAV（短音效与循环用 WAV，移动端解码 CPU 低；
循环文件内嵌 smpl chunk 循环点，Godot 导入默认 Detect from WAV 即可识别，
AudioManager 运行时也会再显式设置 loop_mode 双保险）。
重新生成：python3 generate_audio.py（确定性种子，输出覆盖同目录 *.wav）
"""
import struct
from pathlib import Path

import numpy as np

SR = 22050
OUT = Path(__file__).resolve().parent
rng = np.random.default_rng(20261222)


def t_axis(dur: float) -> np.ndarray:
    return np.arange(int(round(dur * SR))) / SR


def noise(dur: float) -> np.ndarray:
    return rng.standard_normal(int(round(dur * SR)))


def fft_filter(x: np.ndarray, kind: str, fc: float, order: float = 2.0,
               fc2: float = 0.0) -> np.ndarray:
    """FFT 域滤波（对循环信号天然周期；一次性信号调用方自行 padding 裁剪）。"""
    n = len(x)
    f = np.fft.rfftfreq(n, 1.0 / SR)
    f[0] = 1e-6
    if kind == "low":
        h = 1.0 / np.sqrt(1.0 + (f / fc) ** (2 * order))
    elif kind == "high":
        h = 1.0 / np.sqrt(1.0 + (fc / f) ** (2 * order))
    elif kind == "band":
        h = (1.0 / np.sqrt(1.0 + (fc / f) ** (2 * order))) * \
            (1.0 / np.sqrt(1.0 + (f / fc2) ** (2 * order)))
    else:
        raise ValueError(kind)
    return np.fft.irfft(np.fft.rfft(x) * h, n)


def filt_pad(x: np.ndarray, kind: str, fc: float, order: float = 2.0,
             fc2: float = 0.0) -> np.ndarray:
    """一次性信号滤波：两端 padding 后裁剪，避免 FFT 循环卷积的预回声。"""
    pad = SR // 2
    xp = np.concatenate([np.zeros(pad), x, np.zeros(pad)])
    return fft_filter(xp, kind, fc, order, fc2)[pad:pad + len(x)]


def env_decay(n: int, attack: float, tau: float) -> np.ndarray:
    t = np.arange(n) / SR
    return np.minimum(1.0, t / max(attack, 1e-4)) * np.exp(-t / tau)


def fade_edges(x: np.ndarray, fade: float = 0.005) -> np.ndarray:
    n = int(fade * SR)
    if n > 0 and len(x) > 2 * n:
        w = np.linspace(0.0, 1.0, n)
        x[:n] *= w
        x[-n:] *= w[::-1]
    return x


def normalize(x: np.ndarray, peak: float = 0.85) -> np.ndarray:
    m = np.max(np.abs(x)) or 1.0
    return x / m * peak


def rms_normalize(x: np.ndarray, target_rms: float, peak_cap: float = 0.85) -> np.ndarray:
    r = np.sqrt(np.mean(x ** 2)) or 1.0
    y = x / r * target_rms
    m = np.max(np.abs(y))
    if m > peak_cap:  # 软限幅保 RMS，防削波
        y = np.tanh(y / peak_cap) * peak_cap
    return y


def make_loop(x_long: np.ndarray, dur: float, xf: float = 0.4) -> np.ndarray:
    """把 dur+xf 长的信号做成 dur 无缝循环：尾部等功率交叉淡入头部。
    out[0] 接续 x[N-1] 的原始后继样本，循环点无跳变。"""
    n = int(round(dur * SR))
    k = int(round(xf * SR))
    out = x_long[:n].copy()
    w = np.linspace(0.0, 1.0, k)
    out[:k] = x_long[:k] * np.sqrt(w) + x_long[n:n + k] * np.sqrt(1.0 - w)
    return out


def chirp(dur: float, f0: float, f1: float, harmonics: tuple = (1.0,)) -> np.ndarray:
    t = t_axis(dur)
    phase = 2 * np.pi * (f0 * t + 0.5 * (f1 - f0) / dur * t ** 2)
    y = np.zeros_like(t)
    for i, a in enumerate(harmonics):
        y += a * np.sin(phase * (i + 1))
    return y


def tone(dur: float, freq: float, harmonics: tuple = (1.0,)) -> np.ndarray:
    t = t_axis(dur)
    y = np.zeros_like(t)
    for i, a in enumerate(harmonics):
        y += a * np.sin(2 * np.pi * freq * (i + 1) * t)
    return y


def place(buf: np.ndarray, sig: np.ndarray, at: float, gain: float = 1.0) -> None:
    i = int(at * SR)
    j = min(len(buf), i + len(sig))
    if i < len(buf) and j > i:
        buf[i:j] += sig[:j - i] * gain


def murmur(dur: float, voices: int, lo: float, hi: float,
           syllable_hz: float = 4.0) -> np.ndarray:
    """人群嗡嗡声：多路带通噪声，各自被随机音节包络调制（walla 感）。"""
    n = int(round(dur * SR))
    out = np.zeros(n)
    for _ in range(voices):
        center = rng.uniform(lo, hi)
        v = fft_filter(noise(dur), "band", center * 0.55, 1.5, center * 1.9)
        steps = max(2, int(dur * syllable_hz))
        env = np.repeat(rng.uniform(0.15, 1.0, steps + 2), n // steps + 1)[:n]
        env = fft_filter(env - env.mean(), "low", syllable_hz * 1.6, 2.0) + env.mean()
        out += v * np.clip(env, 0.0, None)
    return out


def bird_chirps(buf: np.ndarray, count: int, gain: float, t_min: float = 0.5) -> None:
    dur = len(buf) / SR
    for _ in range(count):
        at = rng.uniform(t_min, max(t_min + 0.1, dur - 0.7))
        base = rng.uniform(2600, 3600)
        for k in range(rng.integers(2, 5)):
            d = rng.uniform(0.07, 0.14)
            f0 = base * rng.uniform(0.9, 1.15)
            sig = chirp(d, f0, f0 * rng.uniform(1.15, 1.45), (1.0, 0.25))
            sig *= np.sin(np.pi * np.arange(len(sig)) / len(sig)) ** 1.5
            place(buf, sig, at + k * rng.uniform(0.13, 0.2), gain * rng.uniform(0.6, 1.0))


def drips(buf: np.ndarray, count: int, gain: float, period: float = 0.0) -> None:
    dur = len(buf) / SR
    for i in range(count):
        at = (0.4 + i * period + rng.uniform(-0.08, 0.08)) if period else \
            rng.uniform(0.4, dur - 0.3)
        d = 0.09
        sig = chirp(d, rng.uniform(1200, 1600), rng.uniform(550, 750), (1.0, 0.3))
        sig *= env_decay(len(sig), 0.003, 0.025)
        place(buf, sig, at, gain)


def echo(x: np.ndarray, taps: tuple) -> np.ndarray:
    y = x.copy()
    for delay, g in taps:
        k = int(delay * SR)
        y[k:] += x[:-k] * g
    return y


# ---------------------------------------------------------------- 一次性音效
def sfx_footstep_outdoor() -> np.ndarray:
    dur = 0.18
    x = filt_pad(noise(dur), "low", 850, 2.0)
    t = t_axis(dur)
    crunch = 1.0 + 0.7 * np.sin(2 * np.pi * 55 * t) * np.exp(-t / 0.05)
    x = x * env_decay(len(x), 0.004, 0.045) * crunch
    x += tone(dur, 82, (1.0,)) * env_decay(len(x), 0.004, 0.05) * 0.5
    return normalize(fade_edges(x), 0.62)


def sfx_footstep_indoor() -> np.ndarray:
    dur = 0.24
    tap = filt_pad(noise(dur), "band", 700, 1.5, 3200)
    tap *= env_decay(len(tap), 0.002, 0.03)
    knock = tone(dur, 210, (1.0, 0.5, 0.2)) * env_decay(len(tap), 0.002, 0.045)
    x = tap * 0.8 + knock * 0.7
    x = echo(x, ((0.07, 0.22), (0.14, 0.1)))  # 走廊/教室地面反射
    return normalize(fade_edges(x), 0.6)


def sfx_ui_click() -> np.ndarray:
    dur = 0.08
    x = tone(dur, 1750, (1.0, 0.35)) * env_decay(int(round(dur * SR)), 0.001, 0.016)
    x += filt_pad(noise(dur), "high", 3000, 1.5) * env_decay(len(x), 0.001, 0.006) * 0.4
    return normalize(fade_edges(x), 0.5)


def sfx_jump() -> np.ndarray:
    dur = 0.26
    t = t_axis(dur)
    whoosh = filt_pad(noise(dur), "band", 500, 1.5, 2400)
    whoosh *= np.sin(np.pi * t / dur) ** 2
    glide = chirp(dur, 280, 540, (1.0, 0.3)) * np.sin(np.pi * t / dur) ** 1.5 * 0.35
    return fade_edges(normalize(whoosh * 0.8 + glide, 0.55), 0.01)


def sfx_land() -> np.ndarray:
    dur = 0.26
    x = tone(dur, 68, (1.0, 0.45)) * env_decay(int(round(dur * SR)), 0.003, 0.07)
    x += filt_pad(noise(dur), "low", 600, 2.0) * env_decay(len(x), 0.002, 0.035) * 0.9
    return fade_edges(normalize(x, 0.8))


def sfx_horn() -> np.ndarray:
    dur = 0.75
    t = t_axis(dur)
    # 汽车双音喇叭 F#4+A#4，锯齿感谐波 + 低通
    x = tone(dur, 370, (1.0, 0.55, 0.32, 0.18, 0.1)) + \
        tone(dur, 466, (1.0, 0.55, 0.32, 0.18, 0.1))
    x = filt_pad(x, "low", 2600, 2.0)
    env = np.minimum(1.0, t / 0.02) * np.minimum(1.0, np.maximum(0.0, (dur - t) / 0.16))
    return fade_edges(normalize(x * env, 0.82), 0.01)


def sfx_thunder() -> np.ndarray:
    dur = 3.2
    t = t_axis(dur)
    brown = np.cumsum(noise(dur))
    brown = filt_pad(brown, "low", 320, 2.0)
    rumble = brown * (np.exp(-t / 1.15) * np.minimum(1.0, t / 0.06)
                      + 0.55 * np.exp(-np.maximum(0.0, t - 0.55) / 0.9)
                      * (t > 0.55))
    crack = filt_pad(noise(dur), "band", 900, 1.5, 5200) \
        * env_decay(len(t), 0.002, 0.09) * 0.55
    x = filt_pad(rumble + crack, "high", 28, 2.0)  # 去棕噪声直流漂移
    return normalize(fade_edges(x, 0.02), 0.9)


def sfx_bird() -> np.ndarray:
    dur = 1.2
    buf = np.zeros(int(round(dur * SR)))
    bird_chirps(buf, 2, 0.8, t_min=0.05)
    return fade_edges(normalize(buf, 0.6), 0.01)


def sfx_bell() -> np.ndarray:
    # 上下课电子铃：四音钟琴式旋律两遍（第二遍渐弱）
    notes = [659.25, 783.99, 880.0, 783.99]
    dur = 3.0
    buf = np.zeros(int(round(dur * SR)))
    for rep, g in ((0, 1.0), (1, 0.72)):
        for i, f in enumerate(notes):
            sig = tone(0.85, f, (1.0, 0.42, 0.16, 0.06))
            sig *= env_decay(len(sig), 0.004, 0.34)
            place(buf, sig, rep * 1.45 + i * 0.36, g)
    return fade_edges(normalize(buf, 0.8), 0.01)


def sfx_dialog() -> np.ndarray:
    dur = 0.36
    buf = np.zeros(int(round(dur * SR)))
    for at, f in ((0.0, 659.25), (0.13, 880.0)):
        sig = tone(0.2, f, (1.0, 0.3)) * env_decay(int(round(0.2 * SR)), 0.004, 0.07)
        place(buf, sig, at, 0.9)
    return fade_edges(normalize(buf, 0.55), 0.01)


def sfx_checkin() -> np.ndarray:
    dur = 1.0
    buf = np.zeros(int(round(dur * SR)))
    for i, f in enumerate([523.25, 659.25, 783.99, 1046.5]):
        sig = tone(0.6, f, (1.0, 0.38, 0.14)) * env_decay(int(round(0.6 * SR)), 0.004, 0.24)
        place(buf, sig, i * 0.11, 0.85)
    sparkle = tone(0.4, 2093, (1.0,)) * env_decay(int(round(0.4 * SR)), 0.004, 0.14)
    place(buf, sparkle, 0.36, 0.22)
    return fade_edges(normalize(buf, 0.75), 0.01)


# ---------------------------------------------------------------- 载具/天气循环
def loop_ebike() -> np.ndarray:
    dur = 1.2  # 基频 320Hz×1.2=384 整周期，天然无缝
    t = t_axis(dur)
    motor = tone(dur, 320, (1.0, 0.45, 0.22, 0.1)) * (0.88 + 0.12 * np.sin(2 * np.pi * 10 * t))
    whine = tone(dur, 2400, (1.0,)) * 0.05
    tire = fft_filter(noise(dur), "band", 500, 1.5, 2200) * 0.16
    return rms_normalize(motor * 0.55 + whine + tire, 0.2)


def loop_car() -> np.ndarray:
    dur = 1.6  # 点火脉冲 25Hz×1.6=40 整周期
    t = t_axis(dur)
    pulse = tone(dur, 25, tuple(1.0 / (i + 1) for i in range(14)))
    pulse = fft_filter(pulse, "low", 520, 2.0)
    exhaust = fft_filter(noise(dur), "low", 420, 2.0) \
        * (0.55 + 0.45 * np.sign(np.sin(2 * np.pi * 25 * t)))
    rumble = tone(dur, 50, (1.0, 0.5)) * 0.5
    return rms_normalize(pulse * 0.8 + exhaust * 0.35 + rumble, 0.22)


def loop_helicopter() -> np.ndarray:
    dur = 1.2  # 桨叶拍打 20Hz×1.2=24 整周期
    t = t_axis(dur)
    chop = 0.35 + 0.65 * (0.5 + 0.5 * np.sin(2 * np.pi * 20 * t)) ** 2
    rotor = fft_filter(noise(dur), "low", 750, 2.0) * chop
    turbine = tone(dur, 900, (1.0, 0.4)) * 0.07 + tone(dur, 1800, (1.0,)) * 0.03
    tail = fft_filter(noise(dur), "band", 900, 1.5, 3200) \
        * (0.5 + 0.5 * np.sin(2 * np.pi * 80 * t)) * 0.12
    return rms_normalize(rotor + turbine + tail, 0.24)


def loop_rain() -> np.ndarray:
    dur, xf = 2.6, 0.5
    x = fft_filter(noise(dur + xf), "band", 380, 1.2, 6800)
    patter = fft_filter(noise(dur + xf), "high", 3200, 1.5) * 0.35
    return rms_normalize(make_loop(x + patter, dur, xf), 0.17)


def loop_snow_wind() -> np.ndarray:
    dur, xf = 3.2, 0.8
    t = t_axis(dur + xf)
    gust = 0.62 + 0.24 * np.sin(2 * np.pi * t / 3.2) \
        + 0.14 * np.sin(2 * np.pi * 2 * t / 3.2 + 1.3)
    body = fft_filter(noise(dur + xf), "low", 520, 2.0) * gust
    whistle = fft_filter(noise(dur + xf), "band", 750, 2.5, 1350) \
        * np.clip(gust - 0.55, 0.0, None) * 0.7
    return rms_normalize(make_loop(body + whistle, dur, xf), 0.15)


# ---------------------------------------------------------------- 环境氛围循环
def amb_plaza() -> np.ndarray:
    dur, xf = 5.0, 0.6
    t = t_axis(dur + xf)
    wind = fft_filter(noise(dur + xf), "low", 420, 2.0) \
        * (0.7 + 0.3 * np.sin(2 * np.pi * t / 5.0)) * 0.55
    buf = wind + murmur(dur + xf, 5, 260, 700) * 0.1
    bird_chirps(buf, 6, 0.34)
    return rms_normalize(make_loop(buf, dur, xf), 0.13)


def amb_playground() -> np.ndarray:
    dur, xf = 5.0, 0.6
    buf = murmur(dur + xf, 9, 320, 950, syllable_hz=5.0) * 0.3
    buf = fft_filter(buf, "low", 2400, 1.5)
    for at in (1.1, 3.4):  # 体育哨
        d = 0.42
        tt = t_axis(d)
        sig = np.sin(2 * np.pi * 2350 * tt + 2.2 * np.sin(2 * np.pi * 38 * tt))
        sig *= np.minimum(1.0, tt / 0.02) * np.minimum(1.0, (d - tt) / 0.06)
        place(buf, sig, at, 0.32)
    for _ in range(5):  # 篮球/足球弹跳
        sig = tone(0.16, rng.uniform(78, 96), (1.0, 0.4)) \
            * env_decay(int(round(0.16 * SR)), 0.003, 0.05)
        place(buf, sig, rng.uniform(0.7, dur - 0.3), 0.5)
    for _ in range(4):  # 远处呼喊感：上扬共振峰滑音，低通拉远
        d = rng.uniform(0.35, 0.6)
        f0 = rng.uniform(320, 460)
        sig = chirp(d, f0, f0 * 1.5, (1.0, 0.6, 0.3))
        sig = filt_pad(sig, "band", 500, 1.5, 1600)
        sig *= np.sin(np.pi * np.arange(len(sig)) / len(sig)) ** 1.5
        place(buf, sig, rng.uniform(0.7, dur - 0.8), 0.34)
    return rms_normalize(make_loop(buf, dur, xf), 0.15)


def amb_teaching() -> np.ndarray:
    dur, xf = 5.0, 0.6
    total = dur + xf
    # 全班朗读感：节奏化音节基频序列，多路微错位/变调叠加成合唱
    base = np.zeros(int(round(total * SR)))
    at, scale = 0.55, [196.0, 220.0, 246.9, 220.0, 261.6, 246.9, 220.0, 196.0]
    i = 0
    while at < total - 0.3:
        d = 0.17
        f = scale[i % len(scale)] * rng.uniform(0.97, 1.03)
        sig = tone(d, f, (1.0, 0.62, 0.34, 0.16))
        sig *= np.sin(np.pi * np.arange(len(sig)) / len(sig)) ** 1.2
        place(base, sig, at, 0.5)
        at += 0.21 if (i % 8 != 7) else 0.42  # 句读停顿
        i += 1
    buf = base.copy()
    for shift_ms, ratio, g in ((28, 1.06, 0.55), (-34, 0.94, 0.55),
                               (57, 1.12, 0.4), (-63, 0.89, 0.4), (95, 1.0, 0.32)):
        idx = np.arange(len(base)) * ratio + shift_ms * SR / 1000.0
        buf += np.interp(idx, np.arange(len(base)), base, left=0, right=0) * g
    buf = fft_filter(buf, "band", 240, 1.2, 2100)
    buf = echo(buf, ((0.09, 0.3), (0.19, 0.16), (0.31, 0.08)))  # 教室回声
    buf += murmur(total, 4, 280, 720) * 0.07
    return rms_normalize(make_loop(buf, dur, xf), 0.14)


def amb_canteen() -> np.ndarray:
    dur, xf = 5.0, 0.6
    total = dur + xf
    buf = murmur(total, 14, 340, 1100, syllable_hz=5.5) * 0.42
    for _ in range(16):  # 碗盘餐具碰撞
        f = rng.uniform(2600, 5400)
        sig = tone(0.12, f, (1.0, 0.45, 0.18)) * env_decay(int(round(0.12 * SR)), 0.001, 0.032)
        place(buf, sig, rng.uniform(0.6, total - 0.2), rng.uniform(0.1, 0.3))
    for _ in range(4):  # 托盘/椅子刮擦
        d = rng.uniform(0.14, 0.3)
        sig = filt_pad(noise(d), "band", 1400, 1.5, 4200)
        sig *= np.sin(np.pi * np.arange(len(sig)) / len(sig))
        place(buf, sig, rng.uniform(0.6, total - 0.4), 0.2)
    buf = echo(buf, ((0.06, 0.18), (0.13, 0.09)))
    return rms_normalize(make_loop(buf, dur, xf), 0.17)


def amb_dorm() -> np.ndarray:
    dur, xf = 5.0, 0.6
    total = dur + xf
    t = t_axis(total)
    room = fft_filter(noise(total), "low", 300, 2.0) * 0.16
    trickle = fft_filter(noise(total), "band", 1100, 1.5, 3400) \
        * (0.35 + 0.3 * np.sin(2 * np.pi * 0.4 * t)) * 0.22  # 洗漱间水声
    buf = room + trickle + murmur(total, 3, 240, 560) * 0.045  # 隔墙人声
    drips(buf, 6, 0.3)
    return rms_normalize(make_loop(buf, dur, xf), 0.09)


def amb_rain_eaves() -> np.ndarray:
    dur, xf = 3.6, 0.6
    total = dur + xf
    muffled = fft_filter(noise(total), "band", 300, 1.2, 1700) * 0.85  # 屋内听雨
    buf = muffled.copy()
    drips(buf, 7, 0.5, period=0.48)  # 屋檐滴水
    for _ in range(6):  # 檐下溅落
        sig = filt_pad(noise(0.09), "band", 900, 1.5, 3600) \
            * env_decay(int(round(0.09 * SR)), 0.002, 0.03)
        place(buf, sig, rng.uniform(0.5, total - 0.2), 0.35)
    return rms_normalize(make_loop(buf, dur, xf), 0.15)


def amb_night() -> np.ndarray:
    dur, xf = 5.0, 0.6
    total = dur + xf
    t = t_axis(total)
    buf = fft_filter(noise(total), "low", 380, 2.0) \
        * (0.65 + 0.35 * np.sin(2 * np.pi * t / 5.0 + 0.8)) * 0.4
    for carrier, pulse_hz, g, phase in ((4300, 19, 0.16, 0.0), (4850, 23, 0.11, 2.1)):
        burst = (0.5 + 0.5 * np.sin(2 * np.pi * 0.55 * t + phase)) ** 3
        crickets = np.sin(2 * np.pi * carrier * t) \
            * np.clip(np.sin(2 * np.pi * pulse_hz * t), 0.0, None) ** 2 * burst
        buf += crickets * g
    for at in (1.6, 2.15):  # 远处猫头鹰两声
        sig = chirp(0.34, 392, 349, (1.0, 0.25))
        sig *= np.sin(np.pi * np.arange(len(sig)) / len(sig)) ** 2
        place(buf, sig, at, 0.16)
    return rms_normalize(make_loop(buf, dur, xf), 0.11)


def amb_vehicle_interior() -> np.ndarray:
    dur, xf = 2.6, 0.5
    total = dur + xf
    t = t_axis(total)
    rumble = fft_filter(noise(total), "low", 240, 2.0) * 0.8
    road = fft_filter(noise(total), "band", 380, 1.5, 950) \
        * (0.75 + 0.25 * np.sin(2 * np.pi * t / 2.6)) * 0.4
    hum = tone(total, 55, (1.0, 0.4)) * 0.22
    return rms_normalize(make_loop(rumble + road + hum, dur, xf), 0.14)


SOUNDS = {
    # 一次性音效（非循环）
    "footstep_outdoor": (sfx_footstep_outdoor, False),
    "footstep_indoor": (sfx_footstep_indoor, False),
    "ui_click": (sfx_ui_click, False),
    "jump": (sfx_jump, False),
    "land": (sfx_land, False),
    "horn": (sfx_horn, False),
    "thunder": (sfx_thunder, False),
    "bird_chirp": (sfx_bird, False),
    "bell": (sfx_bell, False),
    "dialog": (sfx_dialog, False),
    "checkin": (sfx_checkin, False),
    # 载具/天气循环
    "vehicle_ebike_loop": (loop_ebike, True),
    "vehicle_car_loop": (loop_car, True),
    "helicopter_loop": (loop_helicopter, True),
    "rain_loop": (loop_rain, True),
    "snow_wind_loop": (loop_snow_wind, True),
    # 场景环境氛围循环
    "amb_plaza": (amb_plaza, True),
    "amb_playground": (amb_playground, True),
    "amb_teaching": (amb_teaching, True),
    "amb_canteen": (amb_canteen, True),
    "amb_dorm": (amb_dorm, True),
    "amb_rain_eaves": (amb_rain_eaves, True),
    "amb_night": (amb_night, True),
    "amb_vehicle_interior": (amb_vehicle_interior, True),
}


def write_wav(path: Path, x: np.ndarray, loop: bool) -> None:
    pcm = np.clip(np.round(x * 32767.0), -32768, 32767).astype("<i2").tobytes()
    fmt = struct.pack("<HHIIHH", 1, 1, SR, SR * 2, 2, 16)
    chunks = b"fmt " + struct.pack("<I", len(fmt)) + fmt
    if loop:
        frames = len(x)
        smpl = struct.pack("<9I", 0, 0, int(1e9 / SR), 60, 0, 0, 0, 1, 0)
        smpl += struct.pack("<6I", 0, 0, 0, frames - 1, 0, 0)  # 前向无限循环
        chunks += b"smpl" + struct.pack("<I", len(smpl)) + smpl
    chunks += b"data" + struct.pack("<I", len(pcm)) + pcm
    if len(pcm) % 2:
        chunks += b"\x00"
    path.write_bytes(b"RIFF" + struct.pack("<I", 4 + len(chunks)) + b"WAVE" + chunks)


def main() -> None:
    total = 0
    for name, (fn, loop) in SOUNDS.items():
        x = fn()
        path = OUT / f"{name}.wav"
        write_wav(path, x, loop)
        size = path.stat().st_size
        total += size
        seam = abs(float(x[0] - x[-1])) if loop else 0.0
        print(f"{name:24s} {len(x) / SR:5.2f}s {size / 1024:7.1f}KB "
              f"peak={np.max(np.abs(x)):.2f} rms={np.sqrt(np.mean(x ** 2)):.3f} "
              f"{'loop seam=%.4f' % seam if loop else ''}")
    print(f"TOTAL {len(SOUNDS)} files, {total / 1024 / 1024:.2f} MB")


if __name__ == "__main__":
    main()
