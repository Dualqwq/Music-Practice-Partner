"""Build the original eight-bar practice mix used in the app and in regression checks."""
from pathlib import Path
import math
import wave
import numpy as np

root = Path(__file__).resolve().parents[1]
sr = 44100
beat = 0.5
mix = np.zeros((16 * sr, 2))
rng = np.random.default_rng(440)

def add(time, signal, pan):
    start = round(time * sr)
    n = min(len(signal), len(mix) - start)
    mix[start:start+n, 0] += signal[:n] * math.sqrt(1-pan)
    mix[start:start+n, 1] += signal[:n] * math.sqrt(pan)

def pitched(midi, duration, kind):
    t = np.arange(round(duration*sr))/sr
    hz = 440 * 2**((midi-69)/12)
    if kind == "voice":
        inst = hz * 2**((.10*np.sin(2*np.pi*5*t))/12)
        phase = 2*np.pi*np.cumsum(inst)/sr
        signal = np.zeros(len(t))
        for k in range(1, 18):
            amp = .2/k + .5*np.exp(-((hz*k-760)/140)**2) + .22*np.exp(-((hz*k-1250)/210)**2)
            signal += amp*np.sin(k*phase)
        return .22*signal*np.minimum(1,t/.045)*np.minimum(1,(duration-t)/.065)
    phase = 2*np.pi*hz*t
    signal = sum(np.sin(k*phase)*a*np.exp(-t*k*(2.3 if kind=="piano" else 1.6))
                 for k,a in enumerate([0,1,.43,.21,.12,.06,.035]) if k)
    return (.16 if kind=="bass" else .14)*signal*np.minimum(1,t/.009)*np.minimum(1,(duration-t)/.04)

melody = [[66,69,69],[71,69,66],[64,66,69],[67,66,64],
          [66,69,74],[73,71,69],[67,64,61],[62,66,62]]
roots = [38,35,40,33,38,35,33,38]
for bar in range(8):
    start = bar*4*beat
    for i, note in enumerate(melody[bar]):
        add(start+[0,.5,1][i], pitched(note,[.44,.44,.89][i],"voice"), .49)
    for j in range(4):
        pos = start+j*beat
        add(pos, pitched(roots[bar] + (7 if j==2 else 0), .40,"bass"), .46)
        for h in (12,16 if bar not in (1,2,5) else 15,19):
            add(pos+(.0 if j==0 else .14), pitched(roots[bar]+h,.34,"piano"), .66)
        t = np.arange(round(.19*sr))/sr
        if j in (0,2):
            kick = .52*np.sin(2*np.pi*(43*t+10*(1-np.exp(-t*12))))*np.exp(-t*24)
            add(pos, kick*(1.35 if j==0 else .75), .5)
        else:
            add(pos,.23*rng.normal(size=len(t))*np.exp(-t*42), .44)
        for off in (0,.25):
            noise=rng.normal(size=round(.045*sr))
            add(pos+off,.05*np.diff(noise,prepend=0)*np.exp(-np.arange(len(noise))/sr*95),.6)
mix *= .82/np.max(np.abs(mix))
with wave.open(str(root/'assets/practice.wav'),'wb') as out:
    out.setparams((2,2,sr,0,'NONE','not compressed'))
    out.writeframes((mix*32767).astype('<i2').tobytes())
