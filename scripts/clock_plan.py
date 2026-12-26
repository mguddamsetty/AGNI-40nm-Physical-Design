"""Export placement-based clock guides, measured geometry and a KLayout view.

Run from the project root after place.py and layout.py. Only the guides and
legend are added to the placed stream. No buffers, clock routing or electrical
model are inferred. Centers are proxies for sink pins and the clock entry.
"""
from collections import Counter
from pathlib import Path
import json
import sqlite3
import klayout.db as k
import klayout.lay as lay

physical = Path("physical")
stream = physical / "agni_clocks.gds"
layout = k.Layout()
layout.read(str(physical / "agni_placed.gds"))
top = layout.top_cell()
scale = round(0.001 / layout.dbu)
assert top.name == "agni" and abs(scale*layout.dbu - 0.001) < 1e-9
db = sqlite3.connect("file:database/agni.sqlite?mode=ro", uri=True)
metadata = dict(db.execute("SELECT key, value FROM metadata"))
outline = json.loads(metadata["outline_nm"])
W, H = max(x for x,y in outline), max(y for x,y in outline)
NX, NY = next((x,y) for x,y in outline if 0 < x < W and 0 < y < H)
colors = {1:0x152d44, 3:0x18314b, 9:0x203653, 11:0x28435a, 99:0x7799b8,
          101:0x122940, 104:0x1b3951, 113:0x304e67, 114:0x314e67, 225:0xdcecff}
assert not {220,221,222,223,225}.intersection(info.layer for info in layout.layer_infos())
palette = {"sysClk":0x52e5e1, "cipherClk":0xffb352,
           "imageClk":0xf58fc2, "ioClk":0xafb3ff}
rows = db.execute("""
    SELECT p.name, i.name, i.block, i.master, pins.pin,
           i.x_nm+i.w_nm/2, i.y_nm+i.h_nm/2
    FROM ports p JOIN pins ON p.net=pins.net JOIN instances i ON i.id=pins.inst
    WHERE p.direction='input' AND p.name GLOB '*Clk'
    ORDER BY p.name, i.name
""").fetchall()
assert {r[0] for r in rows} == set(palette)
assert all((master.startswith("DFF") and pin=="CK") or
           (master.startswith("fakeram") and pin=="clk")
           for _,_,_,master,pin,_,_ in rows)
expected = db.execute("SELECT count(*) FROM instances WHERE master GLOB 'DFF*' OR master GLOB 'fakeram*'").fetchone()[0]
assert len(rows) == len({r[1] for r in rows}) == expected
# Detect a stale GDS before annotating it. Each instance origin references
# its oriented bounding box in the placement database.
placements = Counter((m,(x+w*(o=="FN"))*scale,(y+h*(o=="FS"))*scale)
                     for m,x,y,w,h,o in db.execute(
                         "SELECT master,x_nm,y_nm,w_nm,h_nm,orient FROM instances"))
assert placements == Counter((i.cell.name,i.trans.disp.x,i.trans.disp.y)
                             for i in top.each_inst()), "Run layout.py after placement"
db.close()

def inside(p):
    return p[0] <= NX or p[1] <= NY

def center(points):
    x,y = zip(*points)
    p = ((min(x)+max(x))//2, (min(y)+max(y))//2)
    return p if inside(p) else (min(p[0],NX-1000),min(p[1],NY-1000))

def label(layer,x,y,text,mag=8):
    shapes = k.TextGenerator.default_generator().text(text,layout.dbu,mag)
    top.shapes(layout.layer(layer,0)).insert(shapes.moved(x*scale,y*scale))

def build(index,name):
    layer = 220+index
    colors[layer] = palette[name]
    guide = top.shapes(layout.layer(layer,0))
    sinks = [r for r in rows if r[0]==name]
    regs = [(r[5],r[6]) for r in sinks if r[4]=="CK"]
    rams = [(r[5],r[6]) for r in sinks if r[4]=="clk"]
    lengths, paths = [], []

    def node(p,radius):
        x,y = p
        guide.insert(k.Box((x-radius)*scale,(y-radius)*scale,
                           (x+radius)*scale,(y+radius)*scale))

    def edge(start,end,depth):
        x,y = start
        u,v = end
        elbow = (u,y) if abs(u-x) >= abs(v-y) else (x,v)
        if not inside(elbow):
            elbow = (x,v) if elbow==(u,y) else (u,y)
        assert inside(start) and inside(elbow) and inside(end)
        points = [start]+([elbow] if elbow not in (start,end) else [])+[end]
        length = abs(x-u)+abs(y-v)
        if length:
            width = max(210,1150-160*depth)
            guide.insert(k.Path([k.Point(a*scale,b*scale) for a,b in points],width*scale))
            lengths.append(length)
        return length

    def split(points,origin,depth,distance):
        # Separate SRAM and flop loads first. Bisect each group along the
        # widest axis, balancing population to within one sink at every cut.
        mid = center(points)
        distance += edge(origin,mid,depth)
        if len(points)==1:
            paths.append(distance)
            return
        xs,ys = zip(*points)
        axis = int(max(ys)-min(ys) > max(xs)-min(xs))
        order = sorted(points,key=lambda p:(p[axis],p[1-axis]))
        n = len(order)//2
        split(order[:n],mid,depth+1,distance)
        split(order[n:],mid,depth+1,distance)

    groups = [p for p in (regs,rams) if p]
    root = center([center(p) for p in groups])
    for group in groups:
        split(group,root,0,0)
    assert len(paths)==len(sinks)
    for p in regs:
        node(p,390)
    for p in rams:
        node(p,1530)
    x,y = root
    guide.insert(k.Polygon([k.Point((x+a)*scale,(y+b)*scale)
                            for a,b in ((-3000,0),(0,3000),(3000,0),(0,-3000))]))
    line = H-23800-index*11100
    node((NX+10000,line+2700),2040)
    label(layer,NX+16900,line,name)
    label(layer,NX+86300,line,f"{len(regs):3d}")
    label(layer,NX+133000,line,f"{len(rams):2d}")
    return dict(layer=layer,dff=len(regs),sram=len(rams),sinks=len(sinks),
                by_block=dict(sorted(Counter(r[2] for r in sinks).items())),
                root_um=[x/1000,y/1000],edges=len(lengths),
                summed_edge_um=sum(lengths)/1000,
                shortest_path_um=min(paths)/1000,longest_path_um=max(paths)/1000)

label(225,NX+7000,H-12000,"CLOCK GUIDES")
label(225,NX+86300,H-12000,"DFF")
label(225,NX+130000,H-12000,"RAM")
clocks = {name:build(index,name) for index,name in enumerate(palette)}
layout.write(str(stream))
report = dict(stage="clock distribution planning",platform=metadata["platform"],
              method="Bounding-box centers, separate DFF and SRAM branches, longest-axis median splits.",
              units="Manhattan lengths in micrometres. Shared geometry counted per tree edge.",
              limits="Instance centers and virtual roots. No buffers, RC, latency or skew analysis.",
              sinks=len(rows),clocks=clocks)
Path("reports").mkdir(exist_ok=True)
Path("reports/clocks.json").write_text(json.dumps(report,indent=2)+"\n")

view = lay.LayoutView()
view.load_layout(str(stream),0)
view.max_hier()
view.set_config("background-color","#081725")
view.set_config("grid-visible","false")
view.set_config("text-visible","false")
for item in view.each_layer():
    n = item.source_layer
    item.visible = n in colors
    if n in colors:
        item.frame_color = colors[n]
        item.fill_color = colors[n]
        item.dither_pattern = 0
view.save_layer_props(str(physical / "clocks.lyp"))
screen = Path("docs/screenshots/clocks.png")
screen.parent.mkdir(parents=True,exist_ok=True)
view.save_image_with_options(str(screen),1800,1010,1,2,1,
                             k.DBox(-8,-8,W/1000+8,H/1000+8),False)
print("Clock guides", {name:values["sinks"] for name,values in clocks.items()})
