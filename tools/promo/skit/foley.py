"""BeatPeck, The Question. Original 42 s stereo effects and instrumental score.

Run with Python 3 + NumPy from the repo. No network or external sample packs.
Clean app audition uses the first four notes of BeatPeck's own demo_before.
"""
from pathlib import Path
from math import pi, tau
import sys
import wave
import numpy as np

ROOT = Path(__file__).resolve().parents[3]
sys.dont_write_bytecode = True
sys.path.insert(0, str(ROOT / "tools/promo/astra"))
from music import drum, string, pitch

SR = 48000
N = 42*SR
mix = np.zeros((N, 2), dtype=np.float64)
room = np.zeros(N)
rng = np.random.default_rng(49271)


def clock(d):
    return np.arange(round(SR*d))/SR


def shape(x, low=50., high=12000., order=3):
    f = np.fft.rfftfreq(len(x), 1/SR)
    curve = (1+(f/high)**(2*order))**-.5
    if low:
        curve *= (1+(low/(f+.1))**(2*order))**-.5
    return np.fft.irfft(np.fft.rfft(x)*curve, len(x))


def hiss(t, low=50, high=12000):
    x = shape(rng.normal(size=len(t)), low, high)
    return x/(2.35*np.std(x))


def osc(f, t):
    return np.sin(tau*f*t) if np.isscalar(f) else np.sin(tau*np.cumsum(f)/SR)


def add(at, x, volume, pan=0, d=None, send=.13, edge=.0004, tail=.012):
    i = int(round(at*SR))
    n = min(len(x), N-i, round(d*SR) if d else N)
    if n <= 0:
        return
    y = np.array(x[:n], dtype=float)
    fade = np.arange(n)
    y *= np.minimum(1, fade/(edge*SR))*np.minimum(1, (n-1-fade)/(tail*SR))
    y *= volume/max(1e-10, np.max(np.abs(y)))
    mix[i:i+n] += y[:, None]*np.sqrt([1-pan, 1+pan])
    room[i:i+n] += y*send


def kit(at, name, amp, pan=0):
    add(at, drum(name), amp, pan, send=.07 if name != 'kick' else .025)


def glass(at, note, amp, pan=0, d=.46, ring=7):
    t = clock(d)
    f = pitch(note)
    x = sum(a*osc(f*r, t)*np.exp(-ring*dec*t)
            for a, r, dec in [(1,1,1),(.39,2.006,1.27),(.35,3.95,1.72),(.12,5.33,2)])
    add(at, x, amp, pan, send=.19, edge=.002)


def swoosh(at, d, amp, direction=1, peak=.61):
    t = clock(d)
    p = t/d
    x = (hiss(t, 100, 860) + .5*hiss(t, 1200, 5400)*p
         + .32*osc(840*(1-p)**2+175, t))
    x *= np.exp(-((p-peak)/.21)**2)
    for side in (-1,1):
        add(at, x*(.54+side*direction*(p-peak)*1.75), amp*.69, side*.83)


def plank(at, f, amp, pan=0, decay=18, send=.22):
    t = clock(6./decay)
    phase = t+.0013*(1-np.exp(-t*300))
    x = sum(a*np.sin(tau*phase*r*f)*np.exp(-decay*dec*t)
            for a,r,dec in [(1,1,1),(.82,1.48,1.1),(.71,2.31,1.5),(.48,3.90,2),(.31,6.11,2.7)])
    x += 1.55*hiss(t, 420, 5500)*np.exp(-decay*5*t)
    add(at, x, amp, pan, send=send, edge=.00022)


def twang(at, note, amp, pan=0, d=.24, slide=0, grit=1.8):
    t = clock(d)
    u = np.maximum(t-.026, 0)
    f = pitch(note)*(1+slide*(1-np.exp(-8*u))+.009*np.sin(40*t)+.013*np.exp(-85*t))
    phi = tau*np.cumsum(f)/SR
    x = sum(np.sin(k*phi*(1+.000035*k*k)+.05*k)*np.exp(-(2+k*.75)*t)
            *np.sin(.69*k)*np.sin(.41*k)*k**-1.22 for k in range(1, 12))
    x += .21*hiss(t,1800,5900)*np.exp(-t*200)
    x = shape(np.tanh(grit*x), 130, 4600)
    add(at, x, amp, pan, send=.16, edge=.0008, tail=.028)


def power(at, note, d, level, mute=False, bend=0):
    """Two independently picked guitar takes through soft drive and speaker EQ."""
    t = clock(d)
    for hand in (-1,1):
        x = np.zeros_like(t)
        for j, offset in enumerate([0,7,12]):
            u = np.maximum(t-.0037*j,0)
            f = pitch(note+offset)*(1 + .0021*hand + .023*np.exp(-u*74)
                + .0024*np.sin((42+2*hand)*u) + bend*np.minimum(1,u/d)**2)
            ph = tau*np.cumsum(f)/SR
            part = np.zeros_like(u)
            for k in range(1,10):
                part += (np.sin(k*ph*(1+.000024*k*k)+.28*hand)*np.exp(-u*k*1.2)
                         *np.sin(1.22*k)*np.sin(.642*k)/k**1.57)
            x += part*np.minimum(1, u*550)*[1,.7,.43][j]
        x += .12*hiss(t, 1200, 5100)*np.exp(-72*t)
        driven = np.tanh(3.3*shape(np.tanh(x*4.1), 97, 5100))
        speaker = shape(driven, 82, 3880, 5) - .56*shape(driven, 320, 1190)
        speaker += .37*shape(driven, 1750,2920)
        env = np.exp(-t*(9 if mute else 1.6))
        add(at+.009*(hand>0), speaker*env, .149*level, hand*.79,
            send=.085, edge=.0012, tail=.019 if mute else .047)
    add(at, string(note-12, 'bass'), .204*level, 0, d, .02, tail=.033)


def crash(at, level, d=1.1):
    t = clock(d)
    for side in (-1,1):
        x = hiss(t, 3200, 14000) + .38*hiss(t, 1200, 4100)
        x += .08*sum(osc(rng.uniform(2200,6400), t) for _ in range(8))
        add(at+.007*(side==1), x*np.exp(-5*t/d), .168*level, side*.73)


def foot(at, pan, weight=1, f=152):
    t = clock(.18)
    x = (hiss(t,50,344) + .68*osc(f*(1-.41*t/.18),t))*np.exp(-t*32)
    x += .48*hiss(t,700,4400)*np.exp(-t*58)
    add(at, x, weight*.192, pan, send=.16)
    plank(at+.037, f*1.67, .066*weight, pan, 54, .13)


def squeak(at, amp, pan, d=.17):
    t = clock(d)
    f = 680 + 980*np.sin(pi*(t/d)**.63) + 52*osc(38,t)
    x = .65*osc(f,t)+.15*osc(f*2.05,t)+.23*hiss(t,1200,3500)
    add(at, x*np.sin(pi*t/d)**1.6, amp, pan, send=.13)


def question(at, level, key=0):
    """The last two beats of each innocent question leave a suspended tritone."""
    add(at, string(48+key,'mute'), .16*level, -.38, .16)
    glass(at+.152, 79+key, .098*level, .37, .195, 12)
    glass(at+.34, 85+key, .12*level, .16, .25, 9)


def lesson():
    twang(.10,52,.36,-.12,.35,grit=3.1)
    twang(.48,59,.32,.11,.345,grit=3.4)
    twang(.88,64,.32,-.12,.47,-.23,3.6)
    # Comedy pitch dive, then sparse pizzicato under the kid.
    for j, note in enumerate((40, 52, 47, 59, 45)):
        at = 1.43+j*.387
        add(at, string(note,'mute'),.106 if j%2 else .13, -.21 if j%2 else .15,.149)
        kit(at,'hat',.038,.3)
    question(3.24,.8)
    for i, note in enumerate([40,35,38]):
        at = 3.92+i*.46
        add(at, string(note,'bass'),.168,0,.24)
        kit(at,'rim',.047,-.36)
        twang(at+.206, note+19, .076, .31,.13)
    for at,note,d,level in [(5.30,40,.137,.57),(5.46,40,.117,.59),(5.62,43,.28,1.13)]:
        power(at,note,d,level,d<.16)
        kit(at,'kick',level*.27)
    crash(5.62,.72,.4)
    swoosh(5.76,.36,.163)


def hallway():
    # A mechanical school bell with a repeated clapper strike.
    for i in range(12):
        t = clock(.54)
        f = 856+rng.uniform(-4.9,4.9)
        x = sum(amp*osc(f*ratio,t)*np.exp(-t*dec)
                for ratio, amp, dec in [(1,.73,11),(1.016,.4,11),(1.55,.6,16),(2.28,1,20),(3.8,.65,28)])
        add(6+i*.055, x, .151*(1-.035*i), -.36, send=.34)
    for j in range(9):
        foot(6.19+j*.161,.68-.144*j,.93-j*.045,181+23*(j%2))
    squeak(6.89,.127,-.26,.24)
    # Chase cue on plucked strings.
    for i,note in enumerate([40,52,55,47,40,59,55,47,42,54,57,48,43,55,59,50,44,56,60,51,45,57,61,52]):
        at=7.02+i*.192
        add(at, string(note,'mute'), .125 if i%4==0 else .074,(-1)**i*.35,.116)
        if i%4==0:
            kit(at,'kick',.14)
        elif i%4==2:
            plank(at,422+i*4,.051,.34,54)
        if i%2:
            kit(at,'brush',.054,-.41)
    question(9.04,.73,2)
    # Reel stopping hard before the telephone.
    t = clock(.298)
    speed = (1-t/.298)**1.7
    x = np.tanh(osc(850*speed+36,t) + .39*osc(1910*speed+107,t))
    add(11.69, x*np.exp(-4*t) + .48*hiss(t, 1000,4800)*speed, .221, -.25)
    kit(11.91,'shut',.18)


def phone():
    for start in (12.025,12.57):
        t = clock(.46)
        gate = np.maximum(0, .045+osc(2.33,t))**.35
        buzz = np.tanh(1.8*(osc(142,t)+.66*osc(281,t)))+.25*hiss(t,80,650)
        add(start,buzz*gate,.185,-.15)
        for j,note in enumerate((83,88,91,88)):
            glass(start+.10*j,note,.143,.26,.31,13)
    kit(13.16,'shut',.24)
    plank(13.182,585,.123,-.24,77)
    glass(13.209,79,.115,.1,.105,22)
    t = clock(4.58)
    add(13.27, hiss(t,300,3150),.018,-.32,edge=.08,tail=.11)
    question(15.48,.6,5)
    for i in range(4):
        at = 16.02+i*.44
        kit(at,'kick',.128+.018*i)
        power(at,38+i,.17,.36+i*.05,True)
    kit(18.19,'shut',.29)
    for j in range(2):
        glass(18.23+.11*j, 74-j*4, .09, .2, .14, 19)


def night():
    for i in range(5):
        plank(18.56+i*.995, 780-i%2*150, .097, .61, 105)
        plank(18.59+i*.995, 1354-i%2*255, .032, .54, 133)
    for j, start in enumerate((18.68,19.55,20.28,21.51,24.91,27.55,37.97)):
        for i in range(4):
            t = clock(.036)
            carrier = osc(3540+260*(j%3)+340*t/.036, t)
            add(start+.069*i, carrier*np.sin(t*pi/.036)**2, .018 if j<4 else .009,
                .64 if j%2 else -.52, send=.31)
    ambience = clock(9.89)
    add(18.5,hiss(ambience,131,475),.027,.4,edge=.35,tail=.7)
    # Non-verbal, cartoon snore. A resonant flutter and a tiny whistle out.
    for start in (18.59,20.32):
        t = clock(.83)
        f = 69+36*np.sin(pi*.74*t)+3*osc(17,t)
        rasp = (.51+.32*osc(f,t)+.22*osc(2*f,t))**2
        x = np.tanh((.46*osc(2*f,t)+hiss(t,160,1150))*rasp*2.7)
        add(start, x*np.sin(t*pi/.83)**1.4, .177,-.23,send=.135)
        t = clock(.635)
        whistle = osc(1190-462*t+35*osc(6,t),t)
        add(start+.86, (.35*whistle+.85*hiss(t,305,1550))*np.sin(pi*t/.635)**2, .084,-.26)
    for i, at in enumerate((21.3,21.86)):
        plank(at,164-i*23,.378+i*.084,.34,19,.45)
        plank(at+.018,401,.213,.37,46,.27)
        kit(at,'kick',.173)
    swoosh(22.13,.392,.174,-1,.84)


def door():
    # Impact, splitting planks, falling chunks, skittering chips, with space for the run.
    t = clock(1.35)
    boom = osc(42+83*np.exp(-t*37),t)+.65*hiss(t,31,145)
    add(22.5,boom*np.exp(-t*4.94),.621,0,send=.27)
    for p in (-.57,.57):
        t = clock(.95)
        x = (hiss(t,140,2500)+.49*hiss(t,2540,8500))*np.exp(-t*5.7)
        add(22.501,x,.442,p,send=.34)
    for i in range(11):
        plank(22.501+i*.019+rng.uniform(0,.012),rng.uniform(114,390),.31-.012*i,
              rng.uniform(-.6,.6),rng.uniform(15,40),.26)
    # Snaps follow one another irregularly. The splinters bounce faster and softer.
    for i in range(58):
        delay = rng.random()**1.8*.98
        t=clock(.065)
        snap = (hiss(t,850,7550)+.32*osc(rng.uniform(890,3550),t))*np.exp(-t*88)
        add(22.519+delay,snap,.217*np.exp(-delay*2.9),rng.uniform(-.9,.9),send=.38)
    for i in range(24):
        p = rng.uniform(-.91,.91)
        at = 22.71+rng.random()**1.23*.84
        f = rng.uniform(300,1560)
        delay = rng.uniform(.08,.27)
        for b in range(4):
            plank(at, f, .136*.53**b*(1.04-.37*(at-22.71)), p, 44+b*12, .16)
            at += delay
            delay *= .56
    for j in range(13):
        at = 23.16+j*.151
        p=.69-.087*j
        foot(at,p,.79+.036*j,165+(j%2)*28)
        if j%2==0:
            add(at,string([48,52,55,58,59,62,64][j//2],'mute'),.185,p,.155)
            plank(at,465+j*32,.1,p,44)
    squeak(25.01,.181,-.34,.275)
    kit(25.26,'shut',.198)
    glass(25.38,95,.129,-.31,.37)
    # Almost dead silence as the small student asks again.
    question(27.92,.54,7)
    swoosh(28.22,.336,.173,1,.78)


def metal():
    # 150 bpm, 16ths on double kick, two overdriven guitar takes, sharp stops.
    for j in range(39):
        at=28.5+j*.1
        level=1.18 if j<4 else .605 if j<32 else .69
        if j not in (7,15,23,31,33,36):
            kit(at+(.003 if j%2 else 0),'kick',level*(.265 if j%2 else .337),.04*(-1)**j)
        if j%8==4 or j in (34,36,37):
            kit(at,'snare',.292*level,.08)
            plank(at,174,.117*level,-.06,23)
        if j%2==0:
            kit(at,'open' if j%8==0 else 'hat', level*.135, .3*(-1)**(j//2))
        if j%8==0:
            crash(at, level*.92,.79)
    riff=[(0,38,4),(4,38,1),(5,38,1),(6,41,2),(8,38,2),(10,38,1),(11,38,1),
          (12,44,2),(14,43,2),(16,38,3),(19,38,1),(20,41,2),(22,40,2),
          (24,38,1),(25,38,1),(26,38,2),(28,44,2),(30,45,2),(32,46,2),
          (34,45,2),(36,41,1),(37,40,1),(38,38,2)]
    for j,n,k in riff:
        power(28.5+j*.1,n,k*.1-.01,1.05 if j==0 else .56 if j<32 else .64,k==1)
    # A pick scrape on the cutoff.
    t=clock(.39)
    add(32.36,hiss(t,1390,5450)*(.42+.43*osc(150-270*t,t))*np.exp(-t*7),.23,.26)


def toss():
    swoosh(32.69,.91,.29,1,.54)
    t = clock(.77)
    trill = osc(1090-790*t+.07*osc(8,t),t)*(.42+.33*osc(8,t))
    add(32.93,trill*np.sin(pi*t/.77),.086,.34)
    kit(33.80,'shut',.323,.33)
    plank(33.818,490,.253,.34,46)
    glass(33.869,88,.194,.32,.29,13)
    glass(34.105,95,.122,0,.29,11)
    path = ROOT/'docs/promo/assets/audio/demo_before.wav'
    with wave.open(str(path),'rb') as src:
        assert src.getparams()[:3] == (1,2,SR)
        track = np.frombuffer(src.readframes(int(2.94*SR)),dtype='<i2').astype(float)
    # First attack at .600 s is now at 34.520 s. Later attacks stay sample-accurate.
    add(33.92,track,.359,-.12,send=0,tail=.055)
    for i in range(4):
        kit(34.52+.6*i,'high' if i==0 else 'tick',.232,.24)
    glass(36.78,86,.103,.31,.26,13)


def tag():
    # An unfinished question and a comically short answer from the band.
    question(39.12,.68,7)
    for i, note in enumerate((38,38,39,38,44,43)):
        at = 39.75+i*.132
        kit(at,'kick',.327-i*.018)
        if i in (0,2,5):
            kit(at,'snare',.264,.04)
        if i==0:
            crash(at,.98,.78)
        power(at,note,.123,.98-i*.046,True)
    power(40.54,38,.93,1.04,False,-.52)
    crash(40.54,1,.86)
    kit(40.54,'kick',.387)
    twang(40.56,74,.207,.11,.58,-.52,4.1)
    # Final tiny notification after the guitar plunges out of tune.
    glass(41.47,88,.205,-.12,.49,6)
    glass(41.548,95,.116,.21,.45,8)


def master():
    # Early reflections with independent stereo diffusion and a short room response.
    for channel, delays in enumerate(((.019,.038,.057,.113),(.027,.051,.071,.098))):
        for dt,a in zip(delays,(.76,.55,.32,.28)):
            k = round(dt*SR)
            mix[k:,channel] += room[:-k]*a
        impulse = clock(.66)
        decay = hiss(impulse, 157,4600)*np.exp(-impulse*11)
        decay[:round(.061*SR)]=0
        decay *= .56/np.sqrt(np.sum(decay**2))
        size=1<<((len(room)+len(decay)-1).bit_length())
        mix[:,channel] += np.fft.irfft(np.fft.rfft(room,size)*np.fft.rfft(decay,size),size)[:N]
    # The first crash and last sting bookend the shouted line. Duck the
    # distorted rhythm guitars through its middle so speech stays intelligible.
    gain = np.interp(np.arange(N)/SR,
                     [1.06, 1.18, 1.33, 1.6, 3.88, 4.0, 5.47, 5.62,
                      28.83, 28.95, 32.37, 32.55, 39.72],
                     [1, .61, .61, 1, 1, .77, .77, 1, 1, .44, .44, 1, 1])
    signal = np.tanh(mix*1.39*gain[:,None])*.808
    signal[-4800:] *= np.linspace(1,0,4800)[:,None]
    signal += (rng.random(signal.shape)-rng.random(signal.shape))/65536
    dst=ROOT/'build/skit/foley.wav'
    dst.parent.mkdir(exist_ok=True,parents=True)
    with wave.open(str(dst),'wb') as file:
        file.setparams((2,2,SR,0,'NONE','not compressed'))
        file.writeframes(np.rint(signal*32767).astype('<i2').tobytes())
    print(dst, 'peak', round(20*np.log10(np.max(np.abs(signal))),2), 'dBFS')


if __name__=='__main__':
    lesson()
    hallway()
    phone()
    night()
    door()
    metal()
    toss()
    tag()
    master()

