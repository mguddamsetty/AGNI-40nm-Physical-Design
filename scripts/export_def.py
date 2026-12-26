"""Export the Nangate placement database and check it with the KLayout reader.

Run from the repository root after place.py. DEF component Ii maps to
instances.id=i. Signal nj maps to nets.id=j, except port nets use port names.
GND and VDD represent the SQLite constant bits -1 and -2. The exported
connectivity precedes tie-cell insertion, IO placement, PDN and routing.
"""
from collections import Counter, defaultdict
from pathlib import Path
import json
import re
import sqlite3
import klayout.db as k

lef = Path("pdk/nangate45/lef")
files = [lef / f for f in ("NangateOpenCellLibrary.tech.lef",
                           "NangateOpenCellLibrary.macro.lef",
                           "fakeram45_256x16.lef")]
tech = files[0].read_text()
units = int(re.search(r"DATABASE MICRONS (\d+)",tech)[1])
assert units == 2000
scale = units//1000
site,dx,dy = re.search(r"^SITE (\S+).*?SIZE ([\d.]+) BY ([\d.]+)",tech,re.M|re.S).groups()
sx,sy = round(float(dx)*1000),round(float(dy)*1000)
library = {}
for path in files[1:]:
    for master,body in re.findall(r"^MACRO (\S+)(.*?)^END \1\s*$",path.read_text(),re.M|re.S):
        library[master] = set(re.findall(r"^\s*PIN\s+(\S+)",body,re.M))

db = sqlite3.connect("file:database/agni.sqlite?mode=ro",uri=True)
outline = json.loads(db.execute("SELECT value FROM metadata WHERE key='outline_nm'").fetchone()[0])
cells = db.execute("SELECT id,master,x_nm,y_nm,w_nm,h_nm,orient FROM instances ORDER BY id").fetchall()
ports = db.execute("SELECT name,direction,net FROM ports ORDER BY net").fetchall()
net_sizes = dict(db.execute("SELECT id,pin_count FROM nets ORDER BY id"))
masters = {i:master for i,master,*_ in cells}
assert all({"VDD","VSS"} <= library[m] for m in set(masters.values()))
net_names = {n:f"n{n}" for n in net_sizes}
net_names.update({-1:"GND",-2:"VDD"})
net_names.update({n:name for name,_,n in ports})
connections = defaultdict(list)
for i,pin,n in db.execute("SELECT inst,pin,net FROM pins ORDER BY net,inst,pin"):
    assert pin in library[masters[i]], (i,masters[i],pin)
    connections[n].append((f"I{i}",pin))
db.close()
assert {n:len(connections[n]) for n in net_sizes} == net_sizes
assert len(set(net_names.values())) == len(net_sizes)
for name,_,n in ports:
    connections[n].append(("PIN",name))
# Wildcards explicitly connect the LEF supply terminals on all instances.
# The individual SRAM data and mask bits are also on the corresponding rails.
connections[-1].append(("*","VSS"))
connections[-2].append(("*","VDD"))

def use(n):
    if n < 0:
        return {-1:"GROUND",-2:"POWER"}[n]
    return "CLOCK" if net_names[n].endswith("Clk") else "SIGNAL"

lines = ['VERSION 5.8 ;','DIVIDERCHAR "/" ;','BUSBITCHARS "[]" ;','DESIGN agni ;',
         f'UNITS DISTANCE MICRONS {units} ;',
         'DIEAREA ' + ' '.join(f'( {x*scale} {y*scale} )' for x,y in outline) + ' ;']
# Intersect each site row with the die polygon, then remove fixed SRAM spans.
edges = list(zip(outline,outline[1:]+outline[:1]))
macros = [(x,y,w,h) for _,_,x,y,w,h,_ in cells if h>sy]
row_count = 0
for y in range(0,max(p[1] for p in outline),sy):
    cut = sorted(x for (x,a),(_,b) in edges if min(a,b)<=y<max(a,b))
    assert len(cut)==2
    blocked = sorted((x,x+w) for x,a,w,h in macros if a<=y<a+h)
    start = cut[0]
    for left,right in blocked+[(cut[1],cut[1])]:
        assert start<=left and (left-start)%sx==0
        if left>start:
            orient = "FS" if y//sy%2 else "N"
            lines.append(f"ROW R{row_count} {site} {start*scale} {y*scale} {orient}"
                         f" DO {(left-start)//sx} BY 1 STEP {sx*scale} 0 ;")
            row_count += 1
        start = right

lines.append(f"COMPONENTS {len(cells)} ;")
for i,master,x,y,w,h,o in cells:
    status = "FIXED" if h>sy else "PLACED"
    lines.append(f"- I{i} {master} + {status} ( {x*scale} {y*scale} ) {o} ;")
lines.extend(["END COMPONENTS",f"PINS {len(ports)} ;"])
for name,direction,n in ports:
    lines.append(f"- {name} + NET {net_names[n]} + DIRECTION {direction.upper()} + USE {use(n)} ;")
lines.append("END PINS")
for section,ids in (("SPECIALNETS",[-2,-1]),("NETS",[n for n in net_sizes if n>=0])):
    lines.append(f"{section} {len(ids)} ;")
    for n in ids:
        lines.append(f"- {net_names[n]}")
        pins = connections[n]
        for j in range(0,len(pins),6):
            lines.append("  "+" ".join(f"( {i} {p} )" for i,p in pins[j:j+6]))
        lines.append(f"  + USE {use(n)} ;")
    lines.append(f"END {section}")
lines.append("END DESIGN")
path = Path("physical/agni.def")
path.parent.mkdir(exist_ok=True)
path.write_bytes(("\n".join(lines)+"\n").encode("ascii"))

# Check all net endpoints, then use an independent DEF reader for geometry.
text = path.read_text()
records = re.findall(r"^- (\S+)\n(.*?)\+ USE (\w+) ;",text,re.M|re.S)
by_name = {name:n for n,name in net_names.items()}
assert len(records)==len(by_name)==len({r[0] for r in records})
for name,body,kind in records:
    n = by_name[name]
    assert kind==use(n) and re.findall(r"\( (\S+) (\S+) \)",body)==connections[n]
assert set(re.findall(r"^- (\S+) \+ NET (\S+) \+ DIRECTION (\w+)",text,re.M)) == {
    (name,net_names[n],d.upper()) for name,d,n in ports}
opts = k.LoadLayoutOptions()
config = opts.lefdef_config
config.dbu = 1.0/units
config.lef_files = [str(f.resolve()) for f in files]
config.read_lef_with_def = True
opts.lefdef_config = config
layout = k.Layout()
layout.read(str(path),opts)
block = layout.cell("agni")
nm = round(0.001/layout.dbu)
assert abs(nm*layout.dbu-0.001)<1e-9
rot = {"N":k.Trans.R0,"FN":k.Trans.M90,"FS":k.Trans.M0}
expected = Counter((m,k.Trans(rot[o],nm*(x+w*(o=="FN")),nm*(y+h*(o=="FS"))).to_s())
                   for _,m,x,y,w,h,o in cells)
observed = Counter((i.cell.name,i.trans.to_s()) for i in block.each_inst())
assert observed==expected, (list((expected-observed).items())[:2],list((observed-expected).items())[:2])
print(f"DEF readback OK: {len(cells)} instances, {len(ports)} ports, {len(records)} nets"
      f" including two supplies, {sum(net_sizes.values())} logic pins, {row_count} row segments")
