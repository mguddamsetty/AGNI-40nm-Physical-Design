"""Rebuild or check the LC3 firmware images. No external packages needed.

The assembler accepts the source subset used by these examples. Hex files
contain one word per line, beginning at .ORIG. No object-file header.
"""
import argparse
from pathlib import Path
import re

FIRMWARE = Path(__file__).resolve().parents[1] / "firmware"
OPCODES = "BR ADD LD ST JSR AND LDR STR RTI NOT LDI STI JMP RES LEA TRAP".split()


def number(value):
    if value.startswith("X"):
        return int(value[1:], 16)
    return int(value.removeprefix("#"))


def register(value):
    if not re.fullmatch(r"R[0-7]", value):
        raise ValueError(f"invalid register {value}")
    return int(value[1])


def field(value, width):
    bound = 1 << (width - 1)
    if not -bound <= value < bound:
        raise ValueError(f"{value} does not fit a signed {width}-bit field")
    return value & (2 * bound - 1)


def encode(pc, tokens, symbols):
    op, *args = tokens

    def relative(label, width):
        return field(symbols[label] - pc - 1, width)

    if op == ".FILL":
        value = symbols[args[0]] if args[0] in symbols else number(args[0])
        if not -32768 <= value < 65536:
            raise ValueError("word out of range")
        return value & 0xFFFF
    if re.fullmatch(r"BRN?Z?P?", op):
        mask = sum(1 << i for i, cc in enumerate("PZN") if cc in op) or 7
        return (mask << 9) | relative(args[0], 9)
    if op == "JSRR":
        return 0x4000 | register(args[0]) << 6
    base = OPCODES.index(op) << 12
    if op in {"ADD", "AND"}:
        a, b, c = args
        last = register(c) if c.startswith("R") else 32 | field(number(c), 5)
        return base | register(a) << 9 | register(b) << 6 | last
    if op == "NOT":
        a, b = args
        return base | register(a) << 9 | register(b) << 6 | 63
    if op in {"LD", "ST", "LEA", "LDI", "STI"}:
        a, label = args
        return base | register(a) << 9 | relative(label, 9)
    if op in {"LDR", "STR"}:
        a, b, imm = args
        return base | register(a) << 9 | register(b) << 6 | field(number(imm), 6)
    if op == "JSR":
        return base | 0x800 | relative(args[0], 11)
    if op == "JMP":
        return base | register(args[0]) << 6
    if op == "TRAP" and 0 <= number(args[0]) <= 255:
        return base | number(args[0])
    raise ValueError(f"unsupported instruction {op}")


def assemble(path):
    symbols, instructions = {}, []
    pc = None
    for line in path.read_text(encoding="utf-8").splitlines():
        code = line.partition(";")[0].upper().replace(",", " ")
        tokens = code.split()
        if not tokens:
            continue
        if tokens[0] == ".ORIG":
            pc = number(tokens[1])
            continue
        if tokens[0] == ".END":
            break
        if pc is None:
            raise ValueError("expected .ORIG before first instruction")
        if not code[0].isspace():
            name = tokens.pop(0)
            if name in symbols:
                raise ValueError(f"duplicate symbol {name}")
            symbols[name] = pc
        if tokens:
            instructions.append((pc, tokens))
            pc += 1
    return [encode(addr, words, symbols) for addr, words in instructions], symbols


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="replace the hex images")
    options = parser.parse_args()
    for program in ["lc3_sum", "lc3_paths", "agni_mmio"]:
        source = FIRMWARE / (program + ".asm")
        image = source.with_suffix(".hex")
        words, names = assemble(source)
        text = "".join(f"{word:04x}\n" for word in words)
        if options.write:
            image.write_text(text, encoding="ascii")
        if image.read_text(encoding="ascii") != text:
            raise SystemExit(f"{image.name} differs from {source.name}")
        print(f"PASS {program} ({len(words)} words)", " ".join(
            f"{label}=x{address:04X}" for label, address in names.items()))
