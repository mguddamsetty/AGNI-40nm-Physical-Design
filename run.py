#!/usr/bin/env python3
"""Run from the checkout or pass an absolute path to this script."""
from pathlib import Path
import argparse
import os
import hashlib
import shutil
import sqlite3
import json
import gzip
import sys
import subprocess

ROOT = Path(__file__).resolve().parent
os.chdir(ROOT)
BUILD = Path("build")
for d in (BUILD,Path("reports"),Path("physical"),Path("netlist"),Path("database"),Path("docs/screenshots")):
    d.mkdir(parents=True,exist_ok=True)
rtl = sorted(p.as_posix() for p in Path("rtl").glob("*.v"))
gate = ["pdk/logic_cells.v","pdk/fakeram45_256x16.v","netlist/agni_mapped.v"]

def command(argv,echo=True):
    proc = subprocess.run(argv, input="", text=True, capture_output=True, timeout=600)
    data = proc.stdout + proc.stderr
    if proc.returncode:
        raise RuntimeError(f"{argv[0]} returned {proc.returncode}\n{data[-2200:]}")
    if echo:
        print(data.rstrip())
    return data

def sim(mapped=False):
    mode = "gate" if mapped else "rtl"
    report = Path(f"reports/{mode}.log")
    report.unlink(missing_ok=True)
    results = [command([sys.executable,"verification/lc3_assemble.py"])]
    benches = ["tb_lc3","tb_aes","tb_aes_system","tb_agni"]
    if not mapped:
        benches.insert(2,"tb_peripherals") # Fault injection uses internal RTL hierarchy.
    for name in benches:
        image = (BUILD/f"{mode}_{name}.vvp").as_posix()
        inputs = gate if mapped else rtl
        print("Compiling",name,flush=True)
        compiler = ["iverilog","-g2012","-o",image,"-s",name,*inputs,f"verification/{name}.sv"]
        log = command(compiler,False)
        args = (["+waves","+mapped"] if mapped else ["+waves"]) if name=="tb_agni" else []
        text = command(["vvp",image,*args])
        if ("PASS "+name not in text if name!="tb_lc3" else text.count("PASS LC3")!=7):
            raise RuntimeError(f"Incomplete run of {name}")
        results.append(f"=== {mode} / {name} ===\n"+log+text)
    report.write_text("\n".join(results),encoding="utf-8")
    print("Passed",len(benches),mode,"benches")
    if mapped:
        command([sys.executable,"scripts/compare_pins.py"])

def synth():
    flat=BUILD/"agni_flat.json"
    flat.unlink(missing_ok=True)
    for script in ["models","synth"]:
        if shutil.which("yosys"):
            argv = ["yosys"]
        else:
            argv = [sys.executable,"-c","from yowasp_yosys import _run_yosys_argv; _run_yosys_argv()"]
        logfile = BUILD/(script+".log")
        with logfile.open("w") as handle:
            status = subprocess.run([*argv,"-s",f"flow/{script}.ys"],input="",text=True,stdout=handle,
                                    stderr=subprocess.STDOUT,timeout=1200)
        if status.returncode or "End of script." not in logfile.read_text(errors="replace"):
            # A few WebAssembly builds finish writing files before flushing stdout.
            if status.returncode or script=="models" or not flat.is_file():
                raise RuntimeError(logfile.read_text(errors="replace")[-1600:])
        print("Yosys",script,"complete")
    mod = json.loads(Path("build/agni_flat.json").read_text())["modules"]["agni"]
    assert sum(c["type"]=="fakeram45_256x16" for c in mod["cells"].values())==34
    Path("netlist/agni_flat.json.gz").write_bytes(gzip.compress(flat.read_bytes(),mtime=0))

def physical():
    (BUILD/"agni_flat.json").write_bytes(gzip.decompress(Path("netlist/agni_flat.json.gz").read_bytes()))
    for f in ["place","layout","clock_plan","power_plan","export_def"]:
        command([sys.executable,f"scripts/{f}.py"])

def waves():
    command([sys.executable,"scripts/waveform.py"])

def check():
    db = sqlite3.connect("file:database/agni.sqlite?mode=ro",uri=True)
    assert db.execute("PRAGMA integrity_check").fetchone()==("ok",)
    assert not db.execute("PRAGMA foreign_key_check").fetchall()
    assert hashlib.sha256(Path(gate[-1]).read_bytes()).hexdigest()==dict(db.execute(
        "SELECT * FROM metadata"))["netlist_sha256"]
    assert hashlib.sha256(gzip.decompress(Path("netlist/agni_flat.json.gz").read_bytes())).hexdigest()==dict(
        db.execute("SELECT * FROM metadata"))["flat_json_sha256"]
    command([sys.executable,"scripts/compare_pins.py","--check"])
    placement = json.loads(Path("reports/placement.json").read_text())
    for table,metric in (("instances","instances"),("pins","instance_pins"),("ports","port_bits"),("nets","nets")):
        assert db.execute("SELECT count(*) FROM "+table).fetchone()[0]==placement[metric]
    assert db.execute("SELECT sum(srams) FROM block_summary").fetchone()[0]==34
    for name in ("rtl","gate"):
        assert "PASS tb_agni" in Path(f"reports/{name}.log").read_text()
    for path in ["physical/agni_placed.gds","reports/agni.vcd","netlist/agni_mapped.v"]:
        assert Path(path).stat().st_size>10000
    print("Database, netlist digest, report totals and simulation checks passed.")
    db.close()

if __name__=="__main__":
    parser=argparse.ArgumentParser(description="AGNI open implementation and verification")
    tasks={"rtl":sim, "synth":synth, "gate":lambda:sim(True), "physical":physical,
           "waves":waves, "check":check}
    parser.add_argument("task",choices=[*tasks,"all"],nargs="?",default="check")
    option=parser.parse_args().task
    if not __debug__:
        raise SystemExit("Run without Python -O to retain the engineering checks.")
    for key,action in tasks.items():
        if option in (key,"all"):
            print(">>",key,flush=True)
            action()

