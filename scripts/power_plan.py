"""Plan a single-supply upper mesh for the Nangate placement.

Use LEF routing grids. Check stripe-to-stripe connectivity at candidate via
sites, separately for each rail. Review geometry only, no mask or extraction.
"""
import json
from pathlib import Path
import re
import klayout.db as k
import klayout.lay as lay
from place import PDK, NX, NY, W, H

tech = (PDK/"lef/NangateOpenCellLibrary.tech.lef").read_text()
def grid(layer,axis):
    section = tech.split("\nLAYER "+layer+"\n")[1].split("END "+layer)[0]
    pitch = float(re.search(r"\bPITCH\s+([\d.]+)",section)[1])
    offset = float(re.search(r"\bOFFSET\s+([\d.]+)\s+([\d.]+)",section)[axis+1])
    direction = re.search(r"\bDIRECTION\s+(\w+)",section)[1]
    assert direction==("VERTICAL","HORIZONTAL")[axis]
    return round(pitch*1000),round(offset*1000)

def lines(layer,axis,polarity):
    pitch,offset=grid(layer,axis)
    step=22400
    assert step%pitch==0
    start=offset+round((5000+polarity*3200-offset)/pitch)*pitch
    for at in range(start,(W,H)[axis]-2600,step):
        if axis==0:
            yield at, (H if at+600 < NX else NY)-2200
        else:
            yield at, (W if at+600 < NY else NX)-2200

layout=k.Layout()
layout.read("physical/agni_placed.gds")
unit=round(.001/layout.dbu)
top=layout.top_cell()
def rect(layer,x0,y0,x1,y1):
    assert 0<=x0<x1<=W and 0<=y0<y1<=H and (x1<=NX or y1<=NY)
    top.shapes(layout.layer(layer,0)).insert(k.Box(unit*x0,unit*y0,unit*x1,unit*y1))

results={"view":"Nangate45, single supply, M6 and M7 planning only",
         "pitch_um":22.4,"width_um":1.2,"rails":{},
         "scope":"Candidate via intersections only. No pad sources, local PG, switches, vias or rail analysis."}
for p,name in enumerate(["VDD","VSS"]):
    vertical=list(lines("metal6",0,p))
    horizontal=list(lines("metal7",1,p))
    base=230+3*p
    links={}
    for x,endY in vertical:
        rect(base,x-600,2200,x+600,endY)
        links["V",x]=set()
    for y,endX in horizontal:
        rect(base+1,2200,y-600,endX,y+600)
        links["H",y]=set()
        for x,endY in vertical:
            if x+600<=endX and y+600<=endY:
                links["V",x].add(("H",y))
                links["H",y].add(("V",x))
                rect(base+2,x-420,y-420,x+420,y+420)
    seen=set()
    queue=[next(iter(links))]
    while queue:
        key=queue.pop()
        if key not in seen:
            seen.add(key)
            queue.extend(links[key]-seen)
    assert len(seen)==len(links)
    results["rails"][name]={"vertical":len(vertical),"horizontal":len(horizontal),
                           "candidate_sites":sum(map(len,links.values()))//2,
                           "connected_stripe_graph":True}
for axis,layer in enumerate(("metal6","metal7")):
    centers=sorted(t for p in (0,1) for t,_ in lines(layer,axis,p))
    assert min(b-a for a,b in zip(centers,centers[1:]))>1200
layout.write("physical/agni_mesh.gds")
Path("reports/mesh.json").write_text(json.dumps(results,indent=2)+"\n")
view=lay.LayoutView()
view.load_layout("physical/agni_mesh.gds",0)
view.max_hier()
for key,value in [("background-color","#081725"),("grid-visible","false"),("text-visible","false")]:
    view.set_config(key,value)
colors={3:0x1b3852,11:0x355376,101:0x15304a,104:0x1c435f,99:0x96ccd9,
        230:0xe69955,231:0xffb865,232:0xffe0a1,233:0x249b97,234:0x36c5b8,235:0x8afde5}
for prop in view.each_layer():
    n=prop.source_layer
    prop.visible=n in colors
    if prop.visible:
        prop.frame_color=prop.fill_color=colors[n]
        prop.dither_pattern=0
view.save_layer_props("physical/mesh.lyp")
view.save_image_with_options("docs/screenshots/mesh.png",1800,1010,1,2,1,
                             k.DBox(-8,-8,W/1000+8,H/1000+8),False)
print(results["rails"])

