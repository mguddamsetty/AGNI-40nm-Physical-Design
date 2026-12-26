"""Compare settled top-level values at every recorded timestamp after reset."""
from waveform import read_vcd
import sys
from pathlib import Path
import json

rtl, end = read_vcd(Path("reports/agni.vcd"))
gate, endGate = read_vcd(Path("reports/agni_gate.vcd"))
assert end==endGate and set(rtl)==set(gate) and len(rtl)==21
start = min(t for t,v in rtl["rst"].items() if v==0)
times = sorted({t for view in [rtl,gate] for changes in view.values() for t in changes})
states = [{},{}]
samples = 0
for t in times:
    for i,view in enumerate((rtl,gate)):
        for k,changes in view.items():
            if t in changes:
                states[i][k] = changes[t]
    if t<start:
        continue
    samples+=1
    for k,v in states[0].items():
        if v!=states[1][k]:
            raise SystemExit(f"Pin mismatch at {t} ns on {k}: RTL {v} gate {states[1][k]}")
assert samples>0
result={"bench":"tb_agni","from_ns":start,"to_ns":end,"timestamps":samples,
        "signals":len(rtl),"mismatches":0,"names":sorted(rtl)}
out=Path("reports/pin_comparison.json")
if "--check" in sys.argv:
    assert result==json.loads(out.read_text())
else:
    out.write_text(json.dumps(result,indent=2)+"\n")
print(f"PASS tb_agni  {len(rtl)} signals at {samples} recorded times from {start:g} to {end:g} ns")

