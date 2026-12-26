"""Render two annotated, time-scaled views of the tb_agni pin trace.

Run vvp with +waves first. The reader accepts the Icarus binary/scalar VCD
subset emitted by verification/tb_agni.sv. Times below are in nanoseconds.
"""
from pathlib import Path
import re
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
SOURCE = ROOT / "reports/agni.vcd"
OUT = ROOT / "docs/screenshots"
BG, TEAL, GOLD = "#081725", "#58dacc", "#f2b866"
WHITE, DIM, GRID = "#f0f5f7", "#aec3d4", "#223a4c"
SANS = "Segoe UI, Helvetica, Arial, sans-serif"
MONO = "Consolas, Menlo, DejaVu Sans Mono, monospace"
W, LEFT, RIGHT = 1320, 178, 1278


def read_vcd(path):
    text = path.read_text(encoding="ascii")
    unit = re.search(r"\$timescale\s+(\d+)\s*(ps|ns|fs)\s+\$end", text)
    if not unit:
        raise ValueError("Expected a VCD timescale in fs, ps or ns")
    scale = int(unit[1]) * {"ns": 1, "ps": .001, "fs": .000001}[unit[2]]
    names, changes, t = {}, {}, 0
    for line in text.splitlines():
        if line.startswith("$var"):
            _, _, _, symbol, name, *_ = line.split()
            names.setdefault(symbol, []).append(name)
            changes[name] = {}
            continue
        if line.startswith("#"):
            t = round(int(line[1:]) * scale, 6)
            continue
        if line.startswith("b"):
            bits, symbol = line[1:].split()
        elif line and line[0] in "10xz":
            bits, symbol = line[0], line[1:]
        else:
            continue
        for name in names[symbol]:
            changes[name][t] = int(bits, 2) if bits.isdigit() else None
    return changes, t


def at(name, t):
    for when in reversed(trace[name]):
        if when <= t:
            return trace[name][when]
    raise ValueError(f"No {name} sample at {t} ns")


def spans(name, start, end):
    if end > last or end <= start:
        raise ValueError(f"Trace does not cover {start} to {end} ns")
    times = [start] + [t for t in trace[name] if start < t < end] + [end]
    for a, b in zip(times, times[1:]):
        v = at(name, a)
        if v is None:
            raise ValueError(f"Unknown {name} at {a} ns")
        yield a, b, v


def shape(kind, **attrs):
    return ET.SubElement(svg, kind, {k.replace("_", "-"): str(v) for k, v in attrs.items()})


def label(x, y, value, size=18, color=WHITE, anchor="start", weight=400, font=SANS):
    shape("text", x=x, y=y, fill=color, text_anchor=anchor,
          font_size=size, font_weight=weight, font_family=font).text = str(value)


def rule(x1, y1, x2, y2, color=GRID, width=1):
    shape("line", x1=x1, y1=y1, x2=x2, y2=y2, stroke=color, stroke_width=width)


def begin(title, description, height, tag):
    global svg
    svg = ET.Element("svg", xmlns="http://www.w3.org/2000/svg",
                     width=str(W), height=str(height), viewBox=f"0 0 {W} {height}",
                     role="img")
    shape("title").text = title
    shape("desc").text = description
    shape("rect", x=0, y=0, width=W, height=height, fill=BG)
    label(34, 37, "AGNI   /   SYSTEM VERIFICATION", 16, TEAL, weight=700)
    label(RIGHT, 37, "tb_agni    /    reports/agni.vcd", 16, DIM, "end", font=MONO)
    label(33, 84, title, 34, weight=600)
    label(RIGHT, 82, tag, 20, GOLD, "end", 600)
    rule(34, 106, RIGHT, 106)


def save(name):
    OUT.mkdir(parents=True, exist_ok=True)
    ET.indent(svg)
    path = OUT / name
    ET.ElementTree(svg).write(path, encoding="utf-8", xml_declaration=True)
    print(f"Wrote {path.relative_to(ROOT)}")


class Window:
    def __init__(self, start, end, step, top, bottom):
        self.start, self.end, self.top, self.bottom = start, end, top, bottom
        label(34, top - 13, "Time (ns)", 17, DIM, weight=600)
        for t in range(start, end + 1, step):
            x = self.x(t)
            rule(x, top, x, bottom)
            label(x, top - 13, t, 16, DIM, "middle", font=MONO)

    def x(self, t):
        return round(LEFT + (RIGHT - LEFT) * (t - self.start) / (self.end - self.start), 2)

    def highlight(self, a, b, caption, color=TEAL):
        x, z = self.x(a), self.x(b)
        shape("rect", x=x, y=self.top, width=z-x, height=self.bottom-self.top,
              fill=color, fill_opacity=.09)
        rule(x, self.top, z, self.top, color, 2)
        label((x+z)/2, self.top-48, caption, 18, color, "middle", 600)

    def row(self, name, y, color=TEAL, digits=0):
        label(34, y+6, name, 20, WHITE, font=MONO)
        items = list(spans(name, self.start, self.end))
        if digits:
            for a, b, value in items:
                x, z = self.x(a), self.x(b)
                d = min(6, (z-x)/4)
                path = (f"M{x},{y} L{x+d},{y-14} H{z-d} L{z},{y} "
                        f"L{z-d},{y+14} H{x+d} Z")
                shape("path", d=path, fill=BG, stroke=color, stroke_width=1.7)
                if z-x >= 11*digits+14:
                    label((x+z)/2, y+6, f"{value:0{digits}X}", 18, WHITE,
                          "middle", 500, MONO)
        else:
            path = ""
            for a, b, value in items:
                h = y-11 if value else y+11
                path += (f"V{h}" if path else f"M{self.x(a)},{h}") + f"H{self.x(b)}"
            shape("path", d=path, fill="none", stroke=color, stroke_width=2.2)


def transfers(start, end):
    for a, b, active in spans("dataReq", start, end):
        if active:
            write = at("dataWrite", a)
            data = at("dataOut" if write else "dataIn", a)
            yield a, b, write, data


def bus():
    begin("LC3 memory transfers and CPU isolation",
          "Two stores surround a load. Isolation temporarily clamps the halted CPU outputs.",
          727, "10 ns system clock   /   Hexadecimal buses")
    panel = Window(850, 1130, 20, 190, 661)
    for a, b, write, value in transfers(panel.start, panel.end):
        op = "Store" if write else "Load"
        panel.highlight(a, b, f"{op} {value:04X}", TEAL if write else GOLD)
    for a, b, mask in spans("isolate", panel.start, panel.end):
        if mask & 1:
            panel.highlight(a, b, "CPU clamp", GOLD)
    rows = [("sysClk", DIM, 0), ("pc", TEAL, 4), ("instrReq", TEAL, 0),
            ("ackInstr", GOLD, 0), ("dataReq", TEAL, 0), ("ackData", GOLD, 0),
            ("dataWrite", TEAL, 0), ("dataAddr", TEAL, 4), ("dataOut", TEAL, 4),
            ("dataIn", GOLD, 4), ("halted", TEAL, 0), ("isolate", GOLD, 1)]
    for i, (name, color, digits) in enumerate(rows):
        panel.row(name, 211 + 39*i, color, digits)
    rule(34, 673, RIGHT, 673)
    label(34, 706, "The CPU stores 55, reads it back, then stores 56 at the next word address.", 19)
    label(RIGHT, 706, "Two wait cycles per transfer", 18, DIM, "end")
    save("bus.svg")


def uart():
    # The test program chooses eight I/O clocks per bit. Recover the period
    # and byte from the trace and verify that the CPU stored that same byte.
    edges = [t for t, v in trace["ioClk"].items() if v == 1]
    bit = int(8*(edges[1]-edges[0]))
    start = int(next(t for t, v in trace["tx"].items() if v == 0 and not at("rst", t)))
    samples = [at("tx", start+(i+.5)*bit) for i in range(10)]
    byte = sum(v << i for i, v in enumerate(samples[1:9]))
    if samples[0] or not samples[-1] or trace["tx"] != trace["rx"]:
        raise ValueError("Invalid 8N1 loopback frame")
    results = [(a,b,d) for a,b,w,d in transfers(start, last)
               if w and at("dataAddr", a) in (0x400c, 0x400d)]
    if [d for a,b,d in results] != [2, byte]:
        raise ValueError("UART receive status or readback differs")
    begin("UART loopback and CPU readback",
          f"Serial frame 0x{byte:02X} and external stores of the receive status and payload.",
          720, f"8N1   /   {bit} ns per bit   /   0x{byte:02X}")
    panel = Window(start, start+10*bit, bit, 160, 340)
    panel.row("tx", 244)
    panel.row("rx", 309, GOLD)
    label(34, 194, "Frame", 18, DIM)
    for i, name in enumerate(["Start"]+[f"D{k}" for k in range(8)]+["Stop"]):
        x = panel.x(start+(i+.5)*bit)
        label(x, 194, f"{name}   {samples[i]}", 18, WHITE, "middle", 600)
        for y, color in [(244, TEAL), (309, GOLD)]:
            shape("circle", cx=x, cy=y+(-11 if samples[i] else 11),
                  r=4.5, stroke=BG, stroke_width=1.5, fill=color)
    rule(34, 355, RIGHT, 355)
    label(34, 396, "External stores after reception", 25, weight=600)
    label(RIGHT, 396, "Hexadecimal buses", 18, DIM, "end")
    first = int(results[0][0])-55
    panel = Window(first, first+300, 30, 476, 688)
    for (a,b,data), what, color in zip(results, ("Status", "Byte"), (GOLD,TEAL)):
        panel.highlight(a, b, f"{what} {data:04X}", color)
    for i, name in enumerate(("dataReq","ackData","dataWrite","dataAddr","dataOut")):
        panel.row(name, 499+i*42, GOLD if name == "ackData" else TEAL,
                  4 if name in ("dataAddr","dataOut") else 0)
    save("uart.svg")


if __name__ == "__main__":
    trace, last = read_vcd(SOURCE)
    bus()
    uart()
