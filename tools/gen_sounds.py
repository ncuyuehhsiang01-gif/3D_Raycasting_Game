"""
gen_sounds.py - 產生遊戲用的 8-bit 風格音效（assets/sounds/*.wav）

音效全部由這個程式合成（方波、三角波、雜訊 + 音量包絡），沒有使用任何外部素材，
所以沒有版權問題。想調整音色就改下面的參數，重新執行：

    python tools/gen_sounds.py

只用到 Python 標準函式庫（math、random、struct、wave），不需要另外安裝套件。
輸出格式：44100 Hz、16-bit、單聲道 PCM（Windows PlaySoundA 可以直接播放）。
"""
import math
import os
import random
import struct
import wave

RATE = 44100
OUT_DIR = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "assets", "sounds")

# 音名 → 頻率（Hz）
NOTE = {
    "C3": 130.81, "G3": 196.00, "C4": 261.63, "E4": 329.63, "G4": 392.00,
    "C5": 523.25, "E5": 659.25, "G5": 783.99, "A5": 880.00,
    "C6": 1046.50, "E6": 1318.51, "G6": 1567.98, "C7": 2093.00, "E7": 2637.02,
}


# ---------------------------------------------------------------------------
# 基本波形（phase 是 0~1 的相位）
# ---------------------------------------------------------------------------
def square(phase, duty=0.5):
    return 1.0 if (phase % 1.0) < duty else -1.0


def triangle(phase):
    p = phase % 1.0
    return 4.0 * p - 1.0 if p < 0.5 else 3.0 - 4.0 * p


# ---------------------------------------------------------------------------
# 產生一段音，回傳 float 樣本列表
# ---------------------------------------------------------------------------
def tone(freq, dur, wave_fn=square, duty=0.5, vol=0.5, attack=0.004, decay=6.0,
         vibrato_hz=0.0, vibrato_depth=0.0, freq_end=None):
    """freq_end 不是 None 時，頻率會從 freq 線性滑到 freq_end（滑音）"""
    n = int(dur * RATE)
    out = []
    phase = 0.0
    for i in range(n):
        t = i / RATE
        f = freq if freq_end is None else freq + (freq_end - freq) * (i / n)
        if vibrato_hz:
            f *= 1.0 + vibrato_depth * math.sin(2 * math.pi * vibrato_hz * t)
        phase += f / RATE
        s = wave_fn(phase, duty) if wave_fn is square else wave_fn(phase)
        env = min(1.0, t / attack) * math.exp(-decay * t)   # 快速起音 + 指數衰減
        out.append(s * env * vol)
    return out


def noise(dur, vol=0.5, decay=40.0, seed=1):
    rng = random.Random(seed)
    n = int(dur * RATE)
    return [rng.uniform(-1, 1) * math.exp(-decay * i / RATE) * vol for i in range(n)]


def rumble(dur, vol=0.5, decay=3.0, seed=3, smooth=0.04):
    """低沉的隆隆聲：雜訊經過一階低通濾波（smooth 越小越低沉）"""
    rng = random.Random(seed)
    n = int(dur * RATE)
    out, y = [], 0.0
    for i in range(n):
        y += smooth * (rng.uniform(-1, 1) - y)
        t = i / RATE
        out.append(y * 6.0 * min(1.0, t / 0.03) * math.exp(-decay * t) * vol)
    return out


def silence(dur):
    return [0.0] * int(dur * RATE)


def mix(*tracks):
    n = max(len(t) for t in tracks)
    return [sum(t[i] for t in tracks if i < len(t)) for i in range(n)]


def concat(*parts):
    out = []
    for p in parts:
        out.extend(p)
    return out


def at(offset, samples):
    """把 samples 放在 offset 秒之後（前面補靜音）"""
    return silence(offset) + samples


# ---------------------------------------------------------------------------
# 五個音效
# ---------------------------------------------------------------------------
def snd_key():
    """撿到鑰匙：明亮的上行琶音，接著通道塌陷的隆隆聲（拿到鑰匙時會封路）"""
    notes = ["E6", "G6", "C7", "E7"]
    parts = [tone(NOTE[n], 0.055, duty=0.25, vol=0.45, decay=8) for n in notes]
    tail = tone(NOTE["E7"], 0.22, duty=0.25, vol=0.40, decay=12, vibrato_hz=12, vibrato_depth=0.01)
    chime = concat(*parts, tail)
    collapse = mix(rumble(0.75, vol=0.75, decay=3.5, seed=11),
                   tone(55, 0.6, duty=0.5, vol=0.25, decay=5, vibrato_hz=9, vibrato_depth=0.08))
    return mix(chime, at(0.30, collapse))


def snd_door():
    """開門：喀一聲解鎖 + 低沉的門板滑動聲"""
    click = noise(0.03, vol=0.55, decay=120, seed=7)
    clunk = tone(110, 0.08, duty=0.5, vol=0.45, decay=30)
    slide = tone(180, 0.32, duty=0.125, vol=0.30, decay=5, freq_end=90,
                 vibrato_hz=18, vibrato_depth=0.06)
    return mix(click, at(0.02, clunk), at(0.07, slide))


def snd_win():
    """過關：短小的勝利旋律（方波主旋律 + 三角波低音）"""
    melody = []
    for n in ["C5", "E5", "G5", "C6"]:
        melody += tone(NOTE[n], 0.085, duty=0.5, vol=0.38, decay=4) + silence(0.015)
    melody += tone(NOTE["G5"], 0.085, duty=0.5, vol=0.38, decay=4) + silence(0.015)
    melody += tone(NOTE["C6"], 0.55, duty=0.5, vol=0.40, decay=2.5, vibrato_hz=6, vibrato_depth=0.012)
    bass = concat(
        tone(NOTE["C3"], 0.40, wave_fn=triangle, vol=0.45, decay=2),
        tone(NOTE["G3"], 0.10, wave_fn=triangle, vol=0.45, decay=2),
        tone(NOTE["C4"], 0.55, wave_fn=triangle, vol=0.45, decay=2.5),
    )
    return mix(melody, bass)


def snd_flash():
    """閃光燈：「啪」一聲加上往上衝的高頻掃頻"""
    pop = noise(0.04, vol=0.6, decay=90, seed=21)
    zap = tone(700, 0.20, duty=0.125, vol=0.35, decay=9, freq_end=3200)
    return mix(pop, zap)


def snd_caught():
    """被抓到：刺耳的下行音 + 不和諧的低音，帶一點雜訊"""
    fall = tone(420, 0.55, duty=0.5, vol=0.40, decay=3, freq_end=70, vibrato_hz=14, vibrato_depth=0.05)
    low = tone(98, 0.55, wave_fn=triangle, vol=0.45, decay=3)
    low2 = tone(104, 0.55, wave_fn=triangle, vol=0.30, decay=3)       # 和 98 Hz 打拍，聽起來很不安
    hit = noise(0.08, vol=0.5, decay=40, seed=31)
    return mix(fall, low, low2, hit)


def snd_pause():
    """暫停：兩個音往下（高 → 低）"""
    return concat(tone(NOTE["A5"], 0.06, duty=0.5, vol=0.40, decay=10),
                  tone(NOTE["E5"], 0.10, duty=0.5, vol=0.40, decay=14))


def snd_resume():
    """繼續：兩個音往上（低 → 高），和暫停相反"""
    return concat(tone(NOTE["E5"], 0.06, duty=0.5, vol=0.40, decay=10),
                  tone(NOTE["A5"], 0.10, duty=0.5, vol=0.40, decay=14))


# ---------------------------------------------------------------------------
# 輸出
# ---------------------------------------------------------------------------
def write_wav(name, samples, peak=0.7):
    # 正規化到 peak，最後 5 ms 淡出，避免結尾的「啪」聲
    m = max(abs(s) for s in samples) or 1.0
    samples = [s / m * peak for s in samples]
    fade = int(0.005 * RATE)
    for i in range(fade):
        samples[-1 - i] *= i / fade
    path = os.path.join(OUT_DIR, name)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, s)) * 32767)) for s in samples))
    print(f"{name:12} {len(samples) / RATE:5.2f} s")


if __name__ == "__main__":
    os.makedirs(OUT_DIR, exist_ok=True)
    write_wav("key.wav", snd_key())
    write_wav("door.wav", snd_door())
    write_wav("win.wav", snd_win())
    write_wav("pause.wav", snd_pause())
    write_wav("resume.wav", snd_resume())
    write_wav("flash.wav", snd_flash())
    write_wav("caught.wav", snd_caught())
