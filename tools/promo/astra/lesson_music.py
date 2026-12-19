"""Render the 90-second tutorial's original stereo score, in sample time.

Run music.py first. The short's intro, A audition and close remain bit-exact.
The B audition gets the same reference click, stereo placement and gain as A.
"""
from array import array
from math import log10, tanh
import sys
import wave

sys.dont_write_bytecode = True
import music as m


RATE = m.RATE
PATH = m.BASE / 'astra'


def read_pcm(path, channels, duration):
    with wave.open(str(path), 'rb') as source:
        assert (source.getframerate(), source.getnchannels(), source.getsampwidth()) == (RATE, channels, 2)
        raw = array('h')
        raw.frombytes(source.readframes(round(duration * RATE)))
    if sys.byteorder != 'little':
        raw.byteswap()
    assert len(raw) == round(duration * RATE) * channels
    return raw


def light_bar(t, name, level, pattern=0):
    """Guitar comping with a half-time answer and occasional bass pickup."""
    bass, voicing = m.CHORDS[name]
    for i, (pos, jump, duration, amp) in enumerate((
            (0., 0, .69, .214), (1.21, 7, .42, .148), (1.96, 12, .194, .139))):
        if i == 2 and pattern == 0:
            continue
        m.play(m.string(bass + jump, 'bass'), t + pos, amp*level, 0, duration, .016, .06)
    m.hit(t, 'kick', .224*level)
    m.hit(t + 1.208, 'rim', .137*level, -.14)
    for i in range(4):
        m.hit(t + .307 + .6*i, 'hat', (.041 if i % 2 else .074)*level, .36)
    if pattern == 1:
        m.hit(t + 1.807, 'kick', .132*level)
        m.hit(t + 2.239, 'brush', .074*level, -.37)
    if pattern == 2:
        m.chop(t+.014, name, .092*level, .36, -.37)
        m.chop(t+1.502, name, .078*level, .239, .38, True)
    else:
        order = (0, 2, 1, 3, 2) if pattern == 0 else (1, 3, 2, 0, 2)
        for j, offset in enumerate((.01, .459, .904, 1.226, 1.811)):
            m.g(t + offset, voicing[order[j]], (.134 if j != 1 else .101)*level,
                .51 if j != 4 else .34, -.41 + .15*j)


def answer(t, notes, level=.12):
    for j,(offset, key, duration) in enumerate(notes):
        m.g(t + offset, key, level*(.86 if j%2 else 1), duration, -.14)
        m.g(t + offset + .16, key, level*.145, duration*.83, .42)


def arrange():
    # 15–27. Five spacious bars, including a bar of isolated count-in ticks.
    for bar, chord in enumerate(('Em', 'A', 'C', 'B', 'Em')):
        t = 15 + 2.4*bar
        if bar == 3:
            for i in range(4):
                m.hit(t+.6*i, 'high' if i == 0 else 'tick', .181 if i == 0 else .146, .21)
            m.chop(t+.005, chord, .079, .58, -.34)
            continue
        light_bar(t, chord, .78, bar%3)
    answer(15, ((0,67,.24),(.303,71,.26),(.61,76,.51),(1.81,71,.29)))
    answer(19.8, ((.61,76,.47),(1.506,74,.23),(1.817,71,.41)))
    m.shimmer(24.6, 83, .108, -.19)
    m.shimmer(24.753, 88, .118, .21)

    # 27–33. Short, airy half-time import cue with two pickup notes.
    m.hit(26.77, 'flip', .069, .34)
    light_bar(27, 'A', .73, 2)
    light_bar(29.4, 'C', .71)
    answer(27, ((.304,69,.27),(.912,73,.39),(1.497,76,.36),(1.80,78,.38)), .137)
    m.chop(31.808, 'B', .082, .51, -.22)
    m.hit(31.8, 'kick', .193)
    m.hit(32.409, 'rim', .124, .19)
    m.hit(32.734, 'brush', .078, -.26)

    # A and B use identical harmony, with a more settled response for B.
    for start in (33., 41.):
        steady = start == 41
        for k, chord in enumerate(('Em','A','C')):
            t = start + k*2.4
            if k == 1:
                light_bar(t, chord, .8, 2)
            else:
                m.bar(t, chord, .63 if steady else .576, k)
            for j, key in enumerate(((67,71,76,74),(69,73,76,78),(67,71,74,76))[k]):
                delta = 0 if steady else (0,-.065,0,.075)[j]
                m.g(t+.6*j+delta, key, .139 if j%2 else .167, .26, .06)
        m.hit(start+7.20,'kick',.15)
        m.chop(start+7.204, 'Em' if steady else 'B', .102, .332, -.18)
        if steady:
            m.shimmer(start, 83, .098, -.22)
            m.shimmer(start+.15, 88, .127, .26)
    m.hit(40.745, 'flip', .069, .16)
    # 49–56 is spliced from the short after mastering. 56–63 uses a second
    # pristine sample with exactly the same switch sound and click track.
    m.hit(56.035,'shut',.17,-.22)
    m.hit(56.10,'flip',.082,.21)
    sample = read_pcm(m.BASE / 'assets/audio/demo_after.wav', 1, 6.56)
    m.play(sample, 56.4, .77/32768, -.12, room=0)
    for i in range(11):
        m.hit(56.4+.6*i, 'high' if i%4 == 0 else 'tick', .216, .22)

    # 63–72. A short rhythmic study, ending in a deliberately missing beat.
    for bar, chord in enumerate(('Em', 'A', 'C')):
        t = 63 + 2.4*bar
        light_bar(t, chord, .865, bar%3)
        order = ((0,1,2,3),(0,.5,1,1.5,2,3),(0,2,2.5,3))[bar]
        scale = ((64,67,71,76), (69,73,76,73,69,76), (67,71,74,76))[bar]
        for i,(pos,key) in enumerate(zip(order,scale)):
            m.g(t+.6*pos,key,.166 if not i else .139,.187 if pos%1 else .29,.14)
    m.chop(70.2,'B',.09,.39,-.31)
    m.hit(70.2,'kick',.202)
    m.hit(70.803,'rim',.126,.20)
    m.hit(71.694,'brush',.093,-.21)

    # 72–80. Bring back the hook, then make room for the calendar.
    for k, chord in enumerate(('Em','A','C')):
        t=72+2.4*k
        light_bar(t,chord,.807,(k+2)%3)
        if k == 0:
            m.motif(t,.555,0)
        else:
            m.shimmer(t+.01, 81 if k == 1 else 79, .107, .18)
            m.shimmer(t+.169, 85 if k == 1 else 83, .109, -.22)
    m.chop(79.2,'B',.097,.323,-.31)
    m.hit(79.2,'kick',.195)
    m.hit(79.703,'flip',.064,.26)
    # 80–86. Reintroduce the bass pickups before the bit-exact closing cue.
    for k,chord in enumerate(('Em','A')):
        t=80+2.4*k
        m.bar(t,chord,.674+k*.054,k+1)
        m.motif(t,.625+k*.084,k)
    m.chop(84.8,'B',.096,.389,-.2)
    m.hit(84.8,'kick',.202)
    m.hit(85.4,'rim',.168,.26)
    m.hit(85.696,'brush',.075,-.14)
    m.hit(85.768,'flip',.096,.23)


def master():
    # Use the same stereo room and soft saturation for the new cues.
    taps = ((.019,.56,m.L),(.026,.53,m.R),(.047,.31,m.R),(.061,-.29,m.L),
            (.091,.24,m.L),(.117,.21,m.R),(.158,-.16,m.R),(.183,.14,m.L),
            (.251,.093,m.L),(.263,.09,m.R))
    start, end = 15*RATE, 86*RATE
    for delay,amount,chan in taps:
        offset = round(delay*RATE)
        for i in range(start, end-offset):
            chan[i+offset] += m.ROOM[i]*amount
    short = read_pcm(PATH / 'music.wav', 2, 45)
    mixed = array('h', [0]) * (90*2*RATE)
    for i in range(start,end):
        mixed[2*i] = round(28550*tanh(m.L[i]*1.77))
        mixed[2*i+1] = round(28550*tanh(m.R[i]*1.77))
    for source, dest, seconds in ((0,0,15),(29,49,7),(41,86,4)):
        mixed[2*RATE*dest:2*RATE*(dest+seconds)] = short[2*RATE*source:2*RATE*(source+seconds)]
    assert len(mixed) == 90 * RATE * 2
    peak = max(abs(min(mixed)),max(mixed))
    assert 0 < peak < 32767
    path = PATH / 'lesson-music.wav'
    if sys.byteorder != 'little':
        mixed.byteswap()
    with wave.open(str(path), 'wb') as output:
        output.setparams((2, 2, RATE, 0, 'NONE', 'not compressed'))
        output.writeframes(mixed.tobytes())
    print(f'{path} 90.000 s, stereo {RATE} Hz, peak {20*log10(peak/32768):.2f} dBFS')


if __name__ == '__main__':
    m.N = 90 * RATE
    m.L, m.R, m.ROOM = [array('f', [0]) * m.N for _ in range(3)]
    arrange()
    master()
