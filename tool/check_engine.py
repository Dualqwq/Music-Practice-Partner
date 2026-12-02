"""Exercise the shipped native pipeline on Windows. Call with the xianyin_audio.dll path."""
import ctypes
import os
from pathlib import Path
import sys
import tempfile

root = Path(__file__).resolve().parents[1]
dllpath = Path(sys.argv[1]).resolve()
ort = ctypes.CDLL(str(root / 'native/vendor/windows/onnxruntime.dll'))
lib = ctypes.CDLL(str(dllpath))
lib.xy_last_error.restype = ctypes.c_char_p
source = Path(sys.argv[2]) if len(sys.argv)>2 else root / 'assets/practice.wav'
with tempfile.TemporaryDirectory() as work:
    result = Path(work) / 'events.tsv'
    lib.xy_prepare_analysis()
    precise = int(os.environ.get('XIAN_COMPLEX', '0'))
    ok = lib.xy_analyze(*[str(p).encode('utf-8') for p in (source, root/'assets/models', result)], precise)
    if not ok:
        raise RuntimeError(lib.xy_last_error().decode())
    rows = [s.split('\t') for s in result.read_text().splitlines()]
    beats = [float(r[1]) for r in rows if r[0]=='B']
    bars = [float(r[1]) for r in rows if r[0]=='M']
    notes = [r for r in rows if r[0]=='N']
    print('beats',len(beats),'downbeats',bars,'notes',len(notes),
          'per section',[sum(r[1]==str(i) for r in notes) for i in range(5 if precise else 4)])
    if len(sys.argv)==2:
        assert len(beats)>=25 and len(bars)>=5
        assert len(notes)>=24
        assert any(r[1]=='1' and r[4]=='38' for r in notes), 'missing bass D2'
