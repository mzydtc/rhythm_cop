"""Local two-character Mandarin dialogue and per-frame mouth envelope for the BeatPeck short."""
import sys, os, json, subprocess, wave
from pathlib import Path
import numpy as np
ROOT=Path(__file__).resolve().parents[3]
work=ROOT/'build/skit'
work.mkdir(parents=True,exist_ok=True)
out=ROOT/'docs/promo/skit'
out.mkdir(parents=True,exist_ok=True)
os.chdir(work)
# start, slot length, performer, words, pitch ratio, manner
lines=[
(1.10, .56, 'kid', '老师！', 1.165,'ask'),
(1.82, 1.68, 'kid', '我弹得准不准？', 1.15,'ask'),
(3.92, .49, 'coach', '准！', .885,'ok'),
(4.55, .94, 'coach', '有天赋！', .925,'ok'),
(6.91, .46, 'kid', '老师！', 1.21,'ask'),
(7.49, 1.74, 'kid', '刚才那下准不准？', 1.17,'ask'),
(9.53, .53, 'coach', '准。', .855,'tired'),
(10.32, 1.4, 'coach', '我下班也很准。', .88,'tired'),
(13.51, .51, 'kid', '老师。', 1.12,'call'),
(14.14, 1.7, 'kid', '我弹得准不准？', 1.18,'call'),
(16.02, .99, 'coach', '大半夜了！', 1.015,'angry'),
(17.13, 1.16, 'coach', '让我睡觉！', .95,'angry'),
(25.59, .67, 'kid', '老师。', 1.08,'near'),
(26.52, 1.86, 'kid', '我弹得准不准？', 1.12,'ask'),
(28.89, .60, 'coach', '啊！', 1.05,'roar'),
(29.55, 1.39, 'coach', '我的门哪！', .995,'roar'),
(31.10, 1.07, 'coach', '以后练琴，', .94,'roar'),
(32.26, 1.00, 'coach', '问它！', .99,'roar'),
(36.98, .44, 'kid', '老师。', 1.18,'near'),
(37.48, 1.10, 'kid', '它说我抢拍。', 1.16,'ask'),
(38.75, .88, 'kid', '它准不准？', 1.20,'ask'),
(39.88, 1.42, 'coach', '啊！', 1.095,'scream')]
def run(cmd,**kw):
    return subprocess.run(cmd,check=True,**kw)
def voices():
    (work/'lines.json').write_text(json.dumps(lines,ensure_ascii=False),encoding='utf-8')
    ps=r'''
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
$synthType = [Windows.Media.SpeechSynthesis.SpeechSynthesizer,Windows.Media.SpeechSynthesis,ContentType=WindowsRuntime]
$resultType=[Windows.Media.SpeechSynthesis.SpeechSynthesisStream,Windows.Media.SpeechSynthesis,ContentType=WindowsRuntime]
$asTask=([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { $_.Name -eq 'AsTask' -and $_.IsGenericMethod -and $_.GetParameters().Length -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation' + [char]96 + '1' } | Select-Object -First 1).MakeGenericMethod($resultType)
$lines=Get-Content -Encoding utf8 -LiteralPath lines.json -Raw | ConvertFrom-Json
foreach ($cast in @('kid','coach')) {
    $engine=[Activator]::CreateInstance($synthType)
    $which=if($cast -eq 'coach'){'*Kangkang*'}else{'*Yaoyao*'}
    $engine.Voice=$synthType::AllVoices | Where-Object {$_.DisplayName -like $which} | Select-Object -First 1
    Write-Host $engine.Voice.DisplayName
    for($i=0;$i -lt $lines.Length;$i++){
        if($lines[$i][2] -ne $cast){continue}
        $job=$engine.SynthesizeTextToStreamAsync([string]$lines[$i][3])
        $task=$asTask.Invoke($null,@($job))
        $task.Wait()
        $w=$task.Result
        $reader=[System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead($w)
        $file=[IO.File]::Create((Join-Path (Get-Location) ("line"+$i+".wav")))
        $reader.CopyTo($file)
        $file.Dispose()
        $reader.Dispose()
        $w.Dispose()
    }
    $engine.Dispose()
}
'''
    run(['C:/Windows/System32/WindowsPowerShell/v1.0/powershell.exe','-NoProfile','-NonInteractive','-Command',ps])
if __name__=='__main__' and 'voices' in sys.argv:
    voices()

R=48000
def read(name):
    with wave.open(str(name),'rb') as w:
        return np.frombuffer(w.readframes(w.getnframes()),dtype='<i2').astype('f')/32768,w.getframerate()
def write(name,v):
    with wave.open(str(name),'wb') as w:
        w.setparams((2,2,R,0,'NONE','not compressed'))
        w.writeframes((np.clip(v,-1,1)*32766).astype('<i2').tobytes())
def parts():
    voice=np.zeros((R*42,2))
    lips={k:[0.]*630 for k in ('kid','coach')}
    for i,(t,length,k,words,p,mood) in enumerate(lines):
        raw,r=read('line%d.wav'%i)
        hit=np.flatnonzero(np.abs(raw)>.01)
        raw=raw[max(0,hit[0]-240):hit[-1]+540]
        size=round(length*R)
        if mood=='scream':
            seg=raw[int(len(raw)*.34):int(len(raw)*.54)]
            raw=np.r_[raw[:int(len(raw)*.34)],np.tile(seg,15),raw[int(len(raw)*.34):]]
        ratio=(len(raw)/r)/length/p
        flt='asetrate=%d,aresample=48000,atempo=%.6f,atempo=%.6f,highpass=f=86,lowpass=f=7650' % (round(r*p),ratio**.5,ratio**.5)
        if mood=='call':flt+=',highpass=f=500,lowpass=f=2700,lowpass=f=3100'
        a=run(['ffmpeg','-v','error','-f','f32le','-ar',str(r),'-ac','1','-i','pipe:0','-af',flt,'-f','f32le','-'],input=raw.astype('<f4').tobytes(),stdout=subprocess.PIPE)
        v=np.frombuffer(a.stdout,dtype='<f4').astype('d')[:size]
        # Vary the stress inside each sentence, keeping both ends on the cue.
        x=np.linspace(0,1,len(v))
        if mood in ('angry','roar','scream'):
            stress=.041 if mood=='scream' else .025
            y=x+stress*np.sin(np.pi*x)+(.007 if i==21 else .003)*np.sin(np.pi*6*x)
            v=np.interp(y,x,v)*(.89+.26*np.sin(np.pi*x))
        elif k=='kid' and words.endswith('？'):
            amt={1:.046,5:.034,9:.052,13:.062,20:.063}[i]
            v=np.interp(x-amt*np.sin(np.pi*x),x,v)
        v*=np.minimum(1,np.arange(len(v))[::-1]/1100)
        v*=np.minimum(1,np.arange(len(v))/290)
        v/=np.sqrt((v*v).mean())+.00001
        v=np.tanh(v*(.55 if mood in ('roar','angry','scream') else .34))
        v*= (.55 if mood in ('roar','angry','scream') else .47)/max(.01,max(abs(v)))
        if mood in ('scream','roar','angry'):
            x=np.arange(len(v))
            rate=.836 if mood=='scream' else .923
            h=np.interp(x*rate,x,v) if mood=='scream' else np.interp(x*.988,x,v)
            v=.91*v+.31*h
            if mood=='scream':v*=np.minimum(1,x[::-1]/13033)
        pos=round(R*t)
        for j in range(int(t*15),int((t+length)*15+.96)):
            vv=v[max(0,j*3200-pos):max(0,j*3200+3200-pos)]
            if len(vv)>20:lips[k][j]=round(min(1,float(np.sqrt((vv**2).mean())*4.1)),3)
        for offset,amp in ([(0,1),(.079,.19),(.146,.107),(.258,.054)] if mood in ('scream','roar') else [(0,1),(.058,.067),(.082,.041)]):
            ix=pos+round(R*offset)
            voice[ix:ix+len(v)]+=v[:,None]*amp*np.array([1,.92] if k=='coach' else [.94,1])
    Path('lip.json').write_text(json.dumps(lips))
    write('dialogue.wav',voice)
    if Path('foley.wav').exists():
        bed,r=read('foley.wav')
        assert r==R
        mixed=bed.reshape((-1,2))*.83+voice
        write('mix.wav',np.tanh(1.35*mixed)*.9)
if __name__=='__main__':
    parts()

