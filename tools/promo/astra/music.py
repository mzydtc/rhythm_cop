"""BeatPeck • original 45-second score. Run with Python 3, no sample packs.

Sections use a 100 BPM pulse. The listening exercise is intentionally dry.
The only recorded buffer used is the project's own synthetic demo_before.wav.
"""
from array import array
from functools import lru_cache
from math import cos, exp, log10, pi, sin, sqrt, tanh, tau
from pathlib import Path
from random import Random
import sys
import wave


BASE = Path(__file__).resolve().parents[3] / 'docs' / 'promo'
RATE, LENGTH = 48000, 45
N = RATE * LENGTH
BEAT = .6
L, R, ROOM = [array('f', [0]) * N for _ in range(3)]


def pitch(note):
    return 440 * 2 ** ((note - 69) / 12)


def norm(buffer):
    peak = max(abs(max(buffer)), abs(min(buffer)))
    return array('f', (v / peak for v in buffer))


def play(sound, start, level=.25, pan=0, length=None, room=.06, tail=.016):
    a = round(start * RATE)
    n = min(len(sound), N - a, round(length * RATE) if length else N)
    release = max(1, round(tail * RATE))
    left, right = level * sqrt(1 - pan), level * sqrt(1 + pan)
    for j in range(max(0, -a), n):
        x = sound[j]
        if n - j < release:
            x *= (n - j) / release
        L[a + j] += x * left
        R[a + j] += x * right
        ROOM[a + j] += x * level * room


@lru_cache(None)
def string(note, kind='pick'):
    # Modal string model. Pickup position and pick contact suppress selected
    # overtones. Slightly inharmonic upper partials decay much faster than E1.
    bass, muted, bell = kind == 'bass', kind == 'mute', kind == 'bell'
    freq = pitch(note)
    duration = .4 if muted else (1.45 if bell else 1.14)
    n = round(duration * RATE)
    wavelet = [0.] * n
    partials = 7 if bass else (4 if bell else 13)
    for k in range(1, partials + 1):
        if bell:
            weight = [1, .42, .13, .07][k-1]
            f = freq * [1, 2.003, 3.014, 4.18][k-1]
            decay = .42 / k ** .65
        else:
            weight = sin(.195 * pi * k) * sin((.26 if bass else .13) * pi * k)
            weight /= k ** (1.83 if bass else 1.38)
            f = freq * k * sqrt(1 + (k * .003) ** 2)
            decay = (.079 if muted else .45 if bass else .373) / k ** .65
        w = tau * f / RATE
        # Damped recurrence keeps generation practical on plain Python.
        amp = exp(-1 / (RATE * decay))
        feedback, leak = 2 * amp * cos(w), amp * amp
        old, now = 0., sin(w) * weight
        for j in range(min(n, int(decay * RATE * 8))):
            wavelet[j] += now
            old, now = now, feedback * now - leak * old
    # Quiet aperiodic pick, pickup saturation and touch-dependent attack.
    rng = Random(note)
    pick = .001 if bell else (.007 if bass else .022)
    attack = RATE * (.005 if bell else .0006)
    low = 0.
    for i in range(n):
        noise = rng.uniform(-1, 1) if i < 1450 else 0
        low += .39 * (noise - low)
        x = wavelet[i] + low * pick * max(0, 1 - i / 1450) ** 2
        wavelet[i] = tanh(x * (.94 if bell else 3.8)) * min(1, (i+1) / attack)
    return norm(wavelet)


@lru_cache(None)
def drum(name):
    rng = Random(1234 + sum(map(ord, name)))
    length = {'kick': .28, 'rim': .15, 'snare': .29, 'hat': .113,
              'open': .37, 'brush': .21, 'tick': .094, 'high': .09,
              'servo': .29, 'shut': .16, 'flip': .23}[name]
    data, mid, low, pink = [], 0., 0., 0.
    for i in range(round(RATE * length)):
        t = i / RATE
        noise = rng.uniform(-1, 1)
        mid += .61 * (noise - mid)
        low += .18 * (noise - low)
        pink += .06 * (noise - pink)
        if name == 'kick':
            x = sin(tau * (48*t + 2.1 * (1 - exp(-t*58)))) * exp(-t*14)
            x += .16 * (mid - low) * exp(-t * 300)
        elif name in ('snare', 'rim'):
            rim = name == 'rim'
            x = (.73 * sin(tau*(448 if rim else 185)*t) +
                 .34 * sin(tau*(835 if rim else 338)*t)) * exp(-t*(54 if rim else 32))
            x += (mid - pink) * exp(-t*(35 if rim else 19)) * (.66 if rim else 1.88)
            x += .16 * (noise-mid) * exp(-t*16)
        elif name in ('hat', 'open', 'brush'):
            x = (noise - mid) * exp(-t * {'hat': 57, 'open': 12, 'brush': 27}[name])
            x += .16 * (mid - low) * exp(-t*20)
        elif name in ('high', 'tick'):
            f = 1640 if name == 'high' else 1200
            x = (sin(tau*f*t) + .34*sin(tau*f*1.53*t)) * exp(-t * 113)
            x += .28 * (mid - pink) * exp(-t * 188)
        elif name == 'servo':
            x = (.79*sin(tau*(220*t + 750*t*t)) + .25*(mid - low)) * sin(pi*t/length)**2
        elif name == 'shut':
            x = (sin(tau*(107*t + .55*(1-exp(-t*75)))) + 1.1*low) * exp(-t*38)
        else:
            x = (low - pink) * sin(pi * t/length)**2 * (1 + .36*sin(36*t))
        data.append(x * min(1, (i+1)/18))
    return norm(data)


def g(t, note, vol=.24, d=.32, pan=-.27, kind='pick'):
    play(string(note, kind), t, vol, pan, d, .115, min(.045, d*.28))


def hit(t, name, vol, pan=0):
    play(drum(name), t, vol, pan, room=.01 if name in ('kick','tick','high') else .052)


def shimmer(t, note, vol=.185, pan=.24, d=.85):
    play(string(note, 'bell'), t, vol, pan, d, room=.16, tail=.1)


# E minor ninth, A thirteenth, C major seventh and B dominant. The upper
# guitar voicings lead into one another, leaving space for the bass part.
CHORDS = {'Em': (28, (55, 59, 62, 66)), 'A': (33, (55, 61, 64, 66)),
          'C': (36, (55, 59, 64, 67)), 'B': (35, (54, 57, 63, 66))}


def chop(t, chord, level, d, pan, reverse=False):
    pitches = CHORDS[chord][1]
    for i, n in enumerate(reversed(pitches) if reverse else pitches):
        g(t + .0062*i, n, level * (1 - i*.098), d, pan + (i-1.5)*.05,
          'mute' if d < .21 else 'pick')


def bar(t, chord, level=1., flavor=0):
    bass, _ = CHORDS[chord]
    for when, note, duration, vel in [(0, bass, .45, 1), (.91, bass+12, .16, .75),
                                      (1.19, bass, .42, .92), (1.815, bass+7, .21, .74),
                                      (2.11, bass+12, .14, .62)]:
        play(string(note, 'bass'), t + when, .31 * vel * level, 0, duration, .018, .046)
    for n in range(8):
        pos = t + n*.3 + (.014 if n%2 else 0)
        hit(pos, 'open' if n == 7 and flavor == 2 else 'hat',
            (.091 if n%2 else .063)*level, .38 if n%2 else .2)
    for offset, vol in [(0,.34), (1.198,.288), (1.64,.158)]:
        hit(t+offset, 'kick', vol*level)
    for offset in (.606, 1.81):
        hit(t+offset, 'rim', .19*level, -.22)
        hit(t+offset+.007, 'snare', .17*level, .115)
    for pos, d, amp, p in [(.01,.29,.111,-.52),(.465,.12,.078,.43),(.91,.18,.113,-.51),
                           (1.504,.18,.092,.44),(2.112,.13,.095,-.51)]:
        chop(t+pos, chord, amp*level, d, p, p > 0)
    if flavor == 2:
        hit(t+2.25,'snare',.088*level,-.19)


def motif(t, intensity=1, variation=0):
    riff = [
        [(0,67,.2),(.311,71,.19),(.598,76,.38),(1.35,74,.118),
         (1.513,71,.22),(1.819,67,.33)],
        [(.01,69,.31),(.61,73,.18),(.906,76,.15),(1.205,78,.47),(1.98,76,.27)],
        [(0,76,.27),(.461,74,.19),(.76,71,.27),(1.2,67,.49),(1.92,71,.18)],
        [(.156,71,.14),(.313,74,.25),(.907,71,.18),(1.19,66,.31),(1.81,63,.37)]
    ][variation]
    for j,(when, note, dur) in enumerate(riff):
        vol = intensity * (.197 if j % 2 else .238)
        g(t+when, note, vol, dur, .13)
        g(t+when+.222, note, vol*.13, dur*.82, -.54)


def rest(start, stop, ramp=.04):
    for ch in (L,R,ROOM):
        for i in range(round(start*RATE), round(stop*RATE)):
            ch[i] *= max(0, 1 - (i - start*RATE) / (RATE*ramp))


def arrange():
    bar(0,'Em',.99)
    motif(0)
    bar(2.4,'A',.94,1)
    motif(2.4, .93, 1)
    rest(3.934,4.98,.055)
    # Toy switch, spring motor and a two-note deadpan answer.
    hit(4.46, 'rim', .19, -.23)
    hit(4.52, 'servo', .079, .12)
    hit(4.8,'shut',.23)
    shimmer(4.805,88,.224,-.16,.64)
    shimmer(4.969,83,.204,.22,.56)
    for n, note in enumerate((40, 47, 43, 42)):
        t=5.4+.6*n
        play(string(note,'bass'), t, .214, -.03, .19, .03)
        hit(t+.31,'rim',.105,.24)
    hit(7.585,'flip',.083,-.25)
    hit(7.8,'shut',.25)
    shimmer(7.8, 83, .18, .12)
    shimmer(7.95, 88, .188, -.12)
    hit(8.403,'tick',.104)
    # The reference and each attack have different timbres and a small stereo
    # separation. No strum, echo or backing track obscures the comparison.
    for i in range(10):
        t = 9 + BEAT*i
        strong = i in (1,4,7)
        hit(t,'high' if strong else 'tick',.269 if strong else .156,.21)
    for start in (9.535, 11.4, 13.275):
        play(string(59),start,.349,-.15,.43,0,.057)
    hit(14.742,'flip',.118,-.12)
    # A and B share a pulse and matching riff. A has selectively anticipated
    # and delayed lead notes. B makes a clean landing on the same groove.
    for idx, chord in enumerate(('Em','A','C','Em','A','C')):
        t=15+idx*2.4
        bar(t,chord,.79 if idx<3 else .94,idx%3)
        if idx<3:
            for j, offset in enumerate((0,-.065,0,.075)):
                g(t+.6*j+offset, ((67,71,76,74),(69,73,76,78),(67,71,74,76))[idx][j],.216,.287,.12)
        else:
            motif(t,.9,idx-3)
    shimmer(22.2,83,.113,-.23)
    shimmer(22.348,88,.128,.23)
    rest(28.846,29.51,.104)
    hit(29.035,'shut',.17,-.22)
    hit(29.10,'flip',.082,.21)
    # Exact source buffer, with no tempo, pitch, trim or time offset. Reference
    # click t=0, first four plucks at 30.000, 30.535, 31.200 and 31.875 seconds.
    with wave.open(str(BASE / 'assets/audio/demo_before.wav'),'rb') as source:
        assert (source.getframerate(),source.getnchannels(),source.getsampwidth()) == (RATE,1,2)
        samples=array('h')
        samples.frombytes(source.readframes(round(6.56*RATE)))
        if sys.byteorder != 'little':
            samples.byteswap()
        play(samples,29.4,.77/32768,-.12,room=0)
    for i in range(11):
        hit(29.4+.6*i,'high' if i%4 == 0 else 'tick',.216,.22)
    for i, chord in enumerate(('Em','A')):
        bar(36+i*2.4,chord,.92,i+1)
        motif(36+i*2.4,.95,i)
    hit(40.78,'flip',.093,.2)
    # Brand cadence and a quiet two-note wave back.
    for t,n in [(41.00,67),(41.308,71),(41.6,76),(42.2,74),(42.5,71)]:
        g(t,n,.204,.27,.12)
    for t in (41.0,42.2):
        hit(t,'kick',.28)
        play(string(28,'bass'),t,.28,0,.49,.018)
    chop(41,'Em',.11,.38,-.43)
    chop(41.905,'A',.105,.195,-.35)
    hit(41.60,'rim',.18,.21)
    hit(42.63,'brush',.102,-.32)
    hit(42.80,'kick',.31)
    play(string(28,'bass'),42.80,.306,0,.86,.03,.13)
    chop(42.80,'Em',.154,.96,-.22)
    shimmer(42.82,88,.153,.26,1.3)
    shimmer(43.696,83,.113,-.21,.78)
    shimmer(43.85,88,.119,.23,.99)


def master():
    # Sparse, diffuse early reflections keep the instruction section legible.
    # Create both channels from the same send, with unequal reflection paths.
    taps = ((.019,.56,L),(.026,.53,R),(.047,.31,R),(.061,-.29,L),
            (.091,.24,L),(.117,.21,R),(.158,-.16,R),(.183,.14,L),
            (.251,.093,L),(.263,.09,R))
    for delay,amount,chan in taps:
        offset=round(delay*RATE)
        for i in range(N-offset):
            chan[i+offset] += ROOM[i]*amount
    dst=BASE / 'astra' / 'music.wav'
    dst.parent.mkdir(exist_ok=True,parents=True)
    data=array('h')
    peak=0
    for i in range(N):
        fade=min(1,(N-i)/(.28*RATE))
        left=round(28550*fade*tanh(L[i]*1.77))
        right=round(28550*fade*tanh(R[i]*1.77))
        peak=max(peak,abs(left),abs(right))
        data.append(left)
        data.append(right)
    if sys.byteorder != 'little':
        data.byteswap()
    with wave.open(str(dst),'wb') as output:
        output.setparams((2,2,RATE,0,'NONE','not compressed'))
        output.writeframes(data.tobytes())
    print(f'{dst} — {LENGTH}s, stereo, {RATE} Hz, peak {20*log10(peak/32768):.1f} dBFS')


if __name__ == '__main__':
    arrange()
    master()
