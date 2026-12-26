"""Stream the placed hierarchy into KLayout and export three viewport captures."""
from pathlib import Path
import sqlite3
import re
import math
import klayout.db as k
import klayout.lay as lay
from place import PDK, RAM, W, H, NX, NY, outline, dbfile

out = Path("physical")
screens = Path("docs/screenshots")
out.mkdir(exist_ok=True)
screens.mkdir(parents=True,exist_ok=True)
db = sqlite3.connect(dbfile)
l = k.Layout()
l.read(str(PDK/"gds/NangateOpenCellLibrary.gds"))
scale = round(0.001/l.dbu)
assert abs(scale*l.dbu-.001)<1e-9
top = l.create_cell("agni")
macro = l.create_cell(RAM)
# Review layers 101-104 hold LEF obstructions, 113/114 hold ports.
# They are kept apart from the mask geometry in the standard cells.
text = (PDK/"lef"/(RAM+".lef")).read_text()
obstruction = False
for line in text.splitlines():
    line=line.strip()
    if line=="OBS":
        obstruction=True
    if line.startswith("LAYER metal"):
        layer=int(re.search(r"metal(\d+)",line)[1])
    if line.startswith("RECT "):
        coords = [round(float(s)/l.dbu) for s in line.split()[1:5]]
        macro.shapes(l.layer((100 if obstruction else 110)+layer,0)).insert(k.Box(*coords))
boundary = [k.Point(x*scale,y*scale) for x,y in outline+[outline[0]]]
top.shapes(l.layer(99,0)).insert(k.Path(boundary,300*scale))
instances = db.execute("SELECT master,x_nm,y_nm,w_nm,h_nm,orient FROM instances").fetchall()
for master,x,y,w,h,o in instances:
    tr = {"N":k.Trans.R0,"FN":k.Trans.M90,"FS":k.Trans.M0}[o]
    trans = k.Trans(tr, scale*(x+(w if o=="FN" else 0)),scale*(y+(h if o=="FS" else 0)))
    top.insert(k.CellInstArray(l.cell(master).cell_index(),trans))
l.delete_cells([c.cell_index() for c in l.top_cells() if c.name!="agni"])
l.write(str(out/"agni_placed.gds"))
review=k.Layout()
review.read(str(out/"agni_placed.gds"))
reopen=review.top_cell()
assert reopen.name=="agni" and sum(1 for _ in reopen.each_inst())==len(instances)
assert sum(i.cell.name==RAM for i in reopen.each_inst())==34
print("GDS readback OK",reopen.name,len(instances),"instances")
# Derive equal-population bins for a separate visual inspection overlay.
bins=db.execute("SELECT x_nm,y_nm,wire_um FROM demand ORDER BY wire_um").fetchall()
pitch=int(db.execute("SELECT value FROM metadata WHERE key='grid_nm'").fetchone()[0])
cuts=[bins[math.floor(len(bins)*i/10)][2] for i in range(1,10)]
for x,y,wire in bins:
    right=min(W if y<NY else NX,x+pitch)
    ceiling=min(H if x<NX else NY,y+pitch)
    if x>=right or y>=ceiling:
        continue
    layer=200+sum(wire>=v for v in cuts)
    top.shapes(l.layer(layer,0)).insert(k.Box(x*scale,y*scale,right*scale,ceiling*scale))
(out/"agni_demand.csv").write_text("layer,minimum_wire_um\n" + "".join(
    f"{200+i},{a:.6f}\n" for i,a in enumerate([0]+cuts)))
l.write(str(out/"agni_demand.gds"))
db.close()
colors={1:0x37b2b7,2:0x366c8f,3:0x184568,4:0x214765,5:0x155760,
        9:0xed5265,10:0xeac687,11:0x7da1e6,99:0x91e6fa,
        101:0x0f3756,102:0x153750,103:0x175876,104:0x3099a2,
        113:0xf0b459,114:0xffdc9a}
heat=[0x142541,0x153d60,0x175c76,0x1c7b8b,0x279a94,0x63baa1,
      0xbdd899,0xf0d47c,0xf39854,0xd84943]
for i,h in enumerate(heat):
    colors[200+i]=h

def capture(mode,gds,box,width,height):
    view=lay.LayoutView()
    view.load_layout(str(out/gds),0)
    view.max_hier()
    view.set_config("background-color","#081725")
    view.set_config("grid-visible","false")
    view.set_config("text-visible","false")
    for item in view.each_layer():
        n=item.source_layer
        if n in colors:
            item.fill_color=colors[n]
            item.frame_color=colors[n]
            item.dither_pattern=0
        if mode=="demand":
            item.visible=n==99 or 200<=n<=209
        elif mode=="placement":
            item.visible=n in (1,3,9,11,99,101,104,113,114)
        else:
            item.visible=n in (1,3,9,10,11)
            if n==11:
                item.dither_pattern=3
    view.save_layer_props(str(out/(mode+".lyp")))
    view.save_image_with_options(str(screens/(mode+".png")),width,height,1,2,1,k.DBox(*box),False)
    print(mode,"viewport",width,height)

capture("placement","agni_placed.gds",(-8,-8,W/1000+8,H/1000+8),1800,1010)
capture("detail","agni_placed.gds",(352,224,378,236),1560,720)
capture("demand","agni_demand.gds",(-8,-8,W/1000+8,H/1000+8),1800,1010)

