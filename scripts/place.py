"""Floorplan, row placement, net accounting and early routing demand for AGNI.

The SQLite file is the join point between synthesis and layout. Geometry uses
integer nanometres. Cell names come directly from flattened Yosys JSON.
"""
import collections as co
from pathlib import Path
import re
import json
import sqlite3
import math
import hashlib
from refine import refine

PDK = Path("pdk/nangate45")
RAM = "fakeram45_256x16"
SX, SY = 190, 1400
W, H = 3360*SX, 250*SY
NX, NY = 2488*SX, 205*SY
outline = [(0,0), (W,0), (W,NY), (NX,NY), (NX,H), (0,H)]
dbfile = Path("database/agni.sqlite")
# Windows for row placement, in micrometres. Upper-right corner is excluded.
windows = {
    "uDma": (11,201,149,231), "uTransform": (152,200,193,231),
    "uBist": (197,200,267,231), "uImage": (550,154,627,193),
    "uCipher": (278,201,464,283), "uCpu": (474,201,627,239),
    "uUart": (474,243,530,281), "uImageLink": (534,243,574,263),
    "uUartLink": (534,264,574,282), "uCipherLink": (366,300,414,340),
    "top": (580,243,626,281),
}
banks = {"uDma":(16,4,56,7), "uImage":(11,3,1950,7),
         "uBist":(1,1,992,171), "uTransform":(2,2,56,171),
         "uCipher":(4,4,56,214)}

def lefSizes():
    sizes = {}
    for path in (PDK/"lef").glob("*.lef"):
        for n, w, h in re.findall(r"^MACRO\s+(\S+).*?^\s*SIZE\s+([\d.]+)\s+BY\s+([\d.]+)",
                                  path.read_text(), re.S | re.M):
            sizes[n] = (round(1000*float(w)), round(1000*float(h)))
    return sizes

def group(name):
    block = name.replace("$flatten\\","").split(".")[0]
    return block if block in windows else "top"

def natural(name):
    return re.sub(r"\d+", lambda m: m[0].zfill(10), name)

def place(cells, clocks):
    sizes, placed = lefSizes(), {}
    for name, (count, cols, x, y) in banks.items():
        macros = sorted((k for k, v in cells.items() if group(k)==name and v["type"]==RAM), key=natural)
        assert len(macros)==count, (name, macros)
        for j, key in enumerate(macros):
            # Even columns face right, odd columns face left across a channel.
            placed[key] = ((x+j%cols*468)*SX, (y+j//cols*34)*SY,
                           *sizes[RAM], "FN" if j%2==0 else "N")
    for name, (left, bottom, right, top) in windows.items():
        keys = sorted((k for k in cells if group(k)==name and k not in placed), key=natural)
        x0, x1 = math.ceil(left*1000/SX)*SX, right*1000//SX*SX
        rows = list(range(math.ceil(bottom*1000/SY), top*1000//SY))
        width = sum(sizes[cells[k]["type"]][0] for k in keys)
        # Preserve hierarchy and adjacent mapper IDs. Balance width across rows.
        pos = 0
        for i, row in enumerate(rows):
            target, used, begin = width/(len(rows)-i), 0, pos
            while pos < len(keys) and used < target:
                w,h = sizes[cells[keys[pos]]["type"]]
                assert w%SX==0 and h==SY
                if used+w > x1-x0:
                    break
                used += w
                pos += 1
            n = pos-begin
            width -= used
            x = x0
            for j,k in enumerate(keys[begin:pos]):
                w,h = sizes[cells[k]["type"]]
                gap = int((x1-x0-used)//SX*(j+1)/(n+1))*SX
                placed[k] = (x+gap, row*SY, w, h, "FS" if row%2 else "N")
                x += w
        assert pos == len(keys), f"Increase {name} placement window"
    assert len(cells)==len(placed)
    improvement = refine(cells, placed, clocks, group)
    occupied = co.defaultdict(list)
    for k,(x,y,w,h,orient) in placed.items():
        assert x>=0 and y>=0 and x+w<=W and y+h<=H and (x+w<=NX or y+h<=NY)
        assert x%SX==y%SY==0 and h%SY==0
        for row in range(y//SY,(y+h)//SY):
            occupied[row].append((x,x+w,k))
    for cellsInRow in occupied.values():
        cellsInRow.sort()
        for a,b in zip(cellsInRow,cellsInRow[1:]):
            assert a[1]<=b[0], (a,b)
    return placed, improvement

def dbBuild():
    flat = Path("build/agni_flat.json")
    mod = json.loads(flat.read_text())["modules"]["agni"]
    cells = {n:c for n,c in mod["cells"].items() if c["type"]!="$scopeinfo"}
    clocks = {p["bits"][0] for n,p in mod["ports"].items() if n.endswith("Clk")}
    locations, improvement = place(cells, clocks)
    # Use negative IDs for tie values, distinct from integer signal IDs.
    def net(bit):
        return bit if isinstance(bit,int) else {"0":-1,"1":-2}[bit]
    def bits(name, pin):
        for i,b in enumerate(pin):
            yield (name if len(pin)==1 else f"{name}[{i}]",net(b))
    ports = [(s,p["direction"],b) for n,p in mod["ports"].items() for s,b in bits(n,p["bits"])]
    names = {-1:"GND", -2:"VDD"}
    for n,p in sorted(mod["netnames"].items(),key=lambda kv: len(kv[0])):
        for s,b in bits(n,p["bits"]):
            names.setdefault(b,s)
    pinRows, centers = [], co.defaultdict(list)
    instanceRows = []
    for i,(n,c) in enumerate(sorted(cells.items()),1):
        x,y,w,h,o = locations[n]
        instanceRows.append((i,n,group(n),c["type"],x,y,w,h,o))
        for pin,connections in c["connections"].items():
            for p,b in bits(pin,connections):
                pinRows.append((i,p,c["port_directions"][pin],b))
                centers[b].append((x+w//2,y+h//2))
    # Port-only nets and constant ties stay in the DB. Neither has pad geometry.
    clockNets = {b for p,d,b in ports if p.endswith("Clk")}
    bins, netRows = co.Counter(), []
    pitch = 7000
    for b in sorted(set(centers)|{r[2] for r in ports}):
        points = centers[b]
        hpwl = 0
        used = len(points)>1 and b>=0 and b not in clockNets
        if used:
            xs,ys = zip(*points)
            lx,rx,by,ty = min(xs),max(xs),min(ys),max(ys)
            hpwl = rx-lx+ty-by
            # Uniform wire length per grid bin covered by the net bounding box.
            X, Y = range(lx//pitch,rx//pitch+1), range(by//pitch,ty//pitch+1)
            share = hpwl/(len(X)*len(Y)*1000)
            for a in X:
                for j in Y:
                    if a*pitch<NX or j*pitch<NY:
                        bins[a*pitch,j*pitch] += share
        netRows.append((b,names.get(b,f"n{b}"),len(points),hpwl,int(used)))
    dbfile.parent.mkdir(exist_ok=True)
    db = sqlite3.connect(":memory:")
    db.executescript("""
        PRAGMA foreign_keys=ON;
        CREATE TABLE metadata(key TEXT PRIMARY KEY,value TEXT NOT NULL);
        CREATE TABLE instances(id INTEGER PRIMARY KEY,name TEXT UNIQUE,block TEXT,master TEXT,
                   x_nm INTEGER,y_nm INTEGER,w_nm INTEGER,h_nm INTEGER,orient TEXT);
        CREATE TABLE nets(id INTEGER PRIMARY KEY,name TEXT,pin_count INTEGER,hpwl_nm INTEGER,in_estimate INTEGER);
        CREATE TABLE ports(name TEXT PRIMARY KEY,direction TEXT,net INTEGER REFERENCES nets);
        CREATE TABLE pins(inst INTEGER REFERENCES instances,pin TEXT,direction TEXT,net INTEGER REFERENCES nets,
                   PRIMARY KEY(inst,pin)) WITHOUT ROWID;
        CREATE INDEX pins_by_net ON pins(net);
        CREATE TABLE demand(x_nm INTEGER,y_nm INTEGER,wire_um REAL,PRIMARY KEY(x_nm,y_nm));
        CREATE VIEW block_summary AS SELECT block,count(*) AS cells,
            sum(master='fakeram45_256x16') AS srams,round(sum(w_nm*h_nm)/1e6,3) AS area_um2
            FROM instances GROUP BY block;
    """)
    meta = {"platform":"Nangate45","stage":"placement","grid_nm":str(pitch),
            "outline_nm":json.dumps(outline),"flat_json_sha256":hashlib.sha256(flat.read_bytes()).hexdigest(),
            "netlist_sha256":hashlib.sha256(Path("netlist/agni_mapped.v").read_bytes()).hexdigest()}
    for table,rows in (("metadata",list(meta.items())),("instances",instanceRows),("nets",netRows),
                       ("ports",ports),("pins",pinRows),("demand",[(a,j,v) for (a,j),v in sorted(bins.items())])):
        db.executemany(f"INSERT INTO {table} VALUES ({','.join('?' for _ in rows[0])})",rows)
    db.commit()
    assert db.execute("PRAGMA integrity_check").fetchone()==("ok",)
    with sqlite3.connect(dbfile) as out:
        db.backup(out)
    summary = dict(instances=len(cells),srams=sum(c["type"]==RAM for c in cells.values()),
                   flip_flops=sum(c["type"].startswith("DFF") for c in cells.values()),
                   nets=len(netRows),instance_pins=len(pinRows),port_bits=len(ports),
                   cell_area_um2=round(sum(w*h for x,y,w,h,o in locations.values())/1e6,3),
                   outline_um2=(W*H-(W-NX)*(H-NY))/1e6,
                   signal_hpwl_um=round(sum(r[3] for r in netRows)/1000,3),
                   overlap_pairs=0,off_grid=0,out_of_bounds=0)
    assert abs(summary["signal_hpwl_um"]-improvement["hpwl_um_by_pass"][-1])<0.001
    summary["refinement"] = improvement
    summary["blocks"] = [dict(zip(("block","instances","srams","area_um2"),r))
                         for r in db.execute("SELECT * FROM block_summary ORDER BY block")]
    Path("reports/placement.json").write_text(json.dumps(summary,indent=2)+"\n")
    print({k:v for k,v in summary.items() if k!="blocks"})
    db.close()

if __name__ == "__main__":
    dbBuild()

