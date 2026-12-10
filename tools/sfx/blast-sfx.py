#!/usr/bin/env python3
"""榴弹器音效合成（2026-12-07）：发射“嗵”与爆炸“砰 + 泥土落地沙沙”。纯 Python、固定随机种子，可重复生成。

  python3 -I tools/sfx/blast-sfx.py [输出目录=runtime/shared/assets/audio]

输出 44.1 kHz 单声道 16 位 WAV。手机外放听不到 80 Hz 以下，所以“砰”的主体放在 120–400 Hz 并叠加压低的噪声爆破声。
"""
import math, os, random, struct, sys, wave

SR = 44100


class LowPass:
    def __init__(self):
        self.y = 0.0

    def __call__(self, x, fc):
        a = 1 - math.exp(-2 * math.pi * fc / SR)
        self.y += a * (x - self.y)
        return self.y


def write(path, samples, peak=0.89):
    top = max(abs(s) for s in samples) or 1.0
    g = peak / top
    with wave.open(path, 'wb') as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(SR)
        w.writeframes(b''.join(struct.pack('<h', int(max(-1.0, min(1.0, s * g)) * 32767)) for s in samples))


def fade_tail(out, ms=30):
    n = int(SR * ms / 1000)
    for i in range(n):
        out[-1 - i] *= i / n
    return out


def boom():
    rnd = random.Random(20261207)
    n = int(SR * 0.95)
    out = [0.0] * n
    lp1, lp2 = LowPass(), LowPass()
    phase = 0.0
    for i in range(n):
        t = i / SR
        f = 62 + 150 * math.exp(-t / 0.085)            # 212 Hz → 62 Hz 的下扫“砰”
        phase += 2 * math.pi * f / SR
        attack = 1 - math.exp(-t / 0.003)
        body = math.sin(phase) * attack * math.exp(-t / 0.19)
        punch = math.sin(phase * 2.03) * attack * math.exp(-t / 0.07) * 0.45   # 二次谐波：手机外放的“砰”感
        noise = rnd.uniform(-1, 1)
        fc = 260 + 2600 * math.exp(-t / 0.055)
        blast = lp2(lp1(noise, fc), fc) * attack * math.exp(-t / 0.15) * 1.9
        crack = noise * math.exp(-t / 0.005) * 0.55 if t < 0.03 else 0.0
        out[i] = body + punch + blast + crack
    # 泥土落地：0.22–0.8 秒间 10 下渐弱的沙沙声
    for k in range(10):
        t0 = 0.22 + k * 0.058 + rnd.uniform(-0.02, 0.025)
        amp = 0.30 * (1 - k / 12)
        lp = LowPass()
        start = int(t0 * SR)
        for j in range(int(0.035 * SR)):
            if start + j >= n:
                break
            tt = j / SR
            out[start + j] += lp(rnd.uniform(-1, 1), 2400) * amp * math.exp(-tt / 0.009) * 3.2
    out = [math.tanh(1.5 * s) for s in out]
    return fade_tail(out)


def launch():
    rnd = random.Random(1207)
    n = int(SR * 0.30)
    out = [0.0] * n
    lp1, lp2, hp = LowPass(), LowPass(), LowPass()
    phase = 0.0
    for i in range(n):
        t = i / SR
        f = 135 + 420 * math.exp(-t / 0.045)           # 555 Hz → 135 Hz 的“嗵”
        phase += 2 * math.pi * f / SR
        attack = 1 - math.exp(-t / 0.002)
        tone = math.sin(phase) * attack * math.exp(-t / 0.075)
        noise = rnd.uniform(-1, 1)
        band = lp2(lp1(noise, 3200), 3200)
        band -= hp(band, 500)                           # 500–3200 Hz 的气流“噗”
        puff = band * attack * math.exp(-t / 0.04) * 2.4
        out[i] = tone * 0.9 + puff
    out = [math.tanh(1.3 * s) for s in out]
    return fade_tail(out, 20)


def main():
    dst = sys.argv[1] if len(sys.argv) > 1 else 'runtime/shared/assets/audio'
    os.makedirs(dst, exist_ok=True)
    write(os.path.join(dst, 'blast_boom.wav'), boom())
    write(os.path.join(dst, 'blast_launch.wav'), launch(), peak=0.8)
    print('ok', dst)


if __name__ == '__main__':
    main()
