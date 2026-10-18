#!/usr/bin/env python3
"""Minimal two-pass RV32I assembler.

Produces a $readmemh image (one 32-bit word per line) so tests can be written
without a GNU RISC-V toolchain. Supports every RV32I instruction plus the
common pseudo-instructions (li, mv, j, call, ret, beqz, ...).

    python3 sw/rvasm.py tests/alu.S -o build/alu.hex
"""
import argparse
import re
import sys

ABI = {
    'zero': 0, 'ra': 1, 'sp': 2, 'gp': 3, 'tp': 4, 't0': 5, 't1': 6, 't2': 7,
    's0': 8, 'fp': 8, 's1': 9, 'a0': 10, 'a1': 11, 'a2': 12, 'a3': 13,
    'a4': 14, 'a5': 15, 'a6': 16, 'a7': 17, 's2': 18, 's3': 19, 's4': 20,
    's5': 21, 's6': 22, 's7': 23, 's8': 24, 's9': 25, 's10': 26, 's11': 27,
    't3': 28, 't4': 29, 't5': 30, 't6': 31,
}

R_OPS = {'add': (0, 0x00), 'sub': (0, 0x20), 'sll': (1, 0x00), 'slt': (2, 0x00),
         'sltu': (3, 0x00), 'xor': (4, 0x00), 'srl': (5, 0x00), 'sra': (5, 0x20),
         'or': (6, 0x00), 'and': (7, 0x00)}
I_OPS = {'addi': 0, 'slti': 2, 'sltiu': 3, 'xori': 4, 'ori': 6, 'andi': 7}
SHIFT_I = {'slli': (1, 0x00), 'srli': (5, 0x00), 'srai': (5, 0x20)}
LOADS = {'lb': 0, 'lh': 1, 'lw': 2, 'lbu': 4, 'lhu': 5}
STORES = {'sb': 0, 'sh': 1, 'sw': 2}
BRANCHES = {'beq': 0, 'bne': 1, 'blt': 4, 'bge': 5, 'bltu': 6, 'bgeu': 7}

OPC = {'lui': 0x37, 'auipc': 0x17, 'jal': 0x6f, 'jalr': 0x67, 'branch': 0x63,
       'load': 0x03, 'store': 0x23, 'imm': 0x13, 'reg': 0x33}


class AsmError(Exception):
    pass


def reg(s):
    s = s.strip().lower()
    if s in ABI:
        return ABI[s]
    m = re.fullmatch(r'x(\d+)', s)
    if m and int(m.group(1)) < 32:
        return int(m.group(1))
    raise AsmError(f"bad register '{s}'")


def parse_int(s):
    try:
        return int(s.strip().replace('_', ''), 0)
    except ValueError:
        raise AsmError(f"bad immediate '{s}'")


def check_range(v, lo, hi, what):
    if not lo <= v <= hi:
        raise AsmError(f"{what} {v} out of range [{lo}, {hi}]")


def mem_operand(s):
    """'imm(rs1)' -> (imm_str, rs1)"""
    m = re.fullmatch(r'\s*(.*?)\s*\(\s*(\w+)\s*\)\s*', s)
    if not m:
        raise AsmError(f"expected imm(reg), got '{s}'")
    return (m.group(1) or '0'), reg(m.group(2))


# ---------------------------------------------------------------------------
# Encoders
# ---------------------------------------------------------------------------
def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    check_range(imm, -2048, 2047, 'I-immediate')
    return ((imm & 0xfff) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    check_range(imm, -2048, 2047, 'S-immediate')
    imm &= 0xfff
    return ((imm >> 5) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | ((imm & 0x1f) << 7) | op


def enc_b(off, rs2, rs1, f3, op):
    check_range(off, -4096, 4094, 'branch offset')
    if off & 1:
        raise AsmError('branch offset must be even')
    o = off & 0x1fff
    return (((o >> 12) & 1) << 31) | (((o >> 5) & 0x3f) << 25) | (rs2 << 20) | (rs1 << 15) | \
           (f3 << 12) | (((o >> 1) & 0xf) << 8) | (((o >> 11) & 1) << 7) | op


def enc_u(imm20, rd, op):
    check_range(imm20, -(1 << 19), (1 << 20) - 1, 'U-immediate')
    return ((imm20 & 0xfffff) << 12) | (rd << 7) | op


def enc_j(off, rd, op):
    check_range(off, -(1 << 20), (1 << 20) - 2, 'jump offset')
    if off & 1:
        raise AsmError('jump offset must be even')
    o = off & 0x1fffff
    return (((o >> 20) & 1) << 31) | (((o >> 1) & 0x3ff) << 21) | (((o >> 11) & 1) << 20) | \
           (((o >> 12) & 0xff) << 12) | (rd << 7) | op


# ---------------------------------------------------------------------------
# Pseudo-instruction expansion (sizes must be known in pass 1)
# ---------------------------------------------------------------------------
def expand(mn, a):
    def need(n):
        if len(a) != n:
            raise AsmError(f"'{mn}' expects {n} operands, got {len(a)}")

    if mn == 'nop':
        return [('addi', ['x0', 'x0', '0'])]
    if mn == 'li':
        need(2)
        v = parse_int(a[1])
        check_range(v, -(1 << 31), (1 << 32) - 1, 'li value')
        if v >= 1 << 31:
            v -= 1 << 32
        if -2048 <= v <= 2047:
            return [('addi', [a[0], 'x0', str(v)])]
        lo = ((v & 0xfff) ^ 0x800) - 0x800
        hi = ((v - lo) >> 12) & 0xfffff
        out = [('lui', [a[0], str(hi)])]
        if lo:
            out.append(('addi', [a[0], a[0], str(lo)]))
        return out
    if mn == 'mv':
        need(2); return [('addi', [a[0], a[1], '0'])]
    if mn == 'not':
        need(2); return [('xori', [a[0], a[1], '-1'])]
    if mn == 'neg':
        need(2); return [('sub', [a[0], 'x0', a[1]])]
    if mn == 'seqz':
        need(2); return [('sltiu', [a[0], a[1], '1'])]
    if mn == 'snez':
        need(2); return [('sltu', [a[0], 'x0', a[1]])]
    if mn == 'j':
        need(1); return [('jal', ['x0', a[0]])]
    if mn == 'jal' and len(a) == 1:
        return [('jal', ['ra', a[0]])]
    if mn == 'call':
        need(1); return [('jal', ['ra', a[0]])]
    if mn == 'jr':
        need(1); return [('jalr', ['x0', f'0({a[0]})'])]
    if mn == 'jalr' and len(a) == 1:
        return [('jalr', ['ra', f'0({a[0]})'])]
    if mn == 'ret':
        need(0); return [('jalr', ['x0', '0(ra)'])]
    zb = {'beqz': ('beq', 0), 'bnez': ('bne', 0), 'bltz': ('blt', 0),
          'bgez': ('bge', 0), 'blez': ('bge', 1), 'bgtz': ('blt', 1)}
    if mn in zb:
        need(2)
        op, swap = zb[mn]
        return [(op, ['x0', a[0], a[1]] if swap else [a[0], 'x0', a[1]])]
    sw = {'bgt': 'blt', 'ble': 'bge', 'bgtu': 'bltu', 'bleu': 'bgeu'}
    if mn in sw:
        need(3); return [(sw[mn], [a[1], a[0], a[2]])]
    return [(mn, a)]


# ---------------------------------------------------------------------------
# Assembler
# ---------------------------------------------------------------------------
def assemble(src, name='<input>'):
    labels = {}
    items = []   # (pc, mnemonic, args, lineno, text)
    pc = 0

    # Pass 1: labels and addresses
    for lineno, raw in enumerate(src.splitlines(), 1):
        line = re.split(r'#|//', raw, maxsplit=1)[0].strip()
        try:
            while True:
                m = re.match(r'([A-Za-z_.$][\w.$]*)\s*:\s*(.*)', line)
                if not m:
                    break
                if m.group(1) in labels:
                    raise AsmError(f"duplicate label '{m.group(1)}'")
                labels[m.group(1)] = pc
                line = m.group(2)
            if not line:
                continue
            if line.startswith('.'):
                d = line.split()[0]
                if d not in ('.text', '.globl', '.global', '.section', '.align', '.p2align'):
                    raise AsmError(f"unsupported directive '{d}'")
                continue
            parts = line.split(None, 1)
            mn = parts[0].lower()
            args = [x.strip() for x in parts[1].split(',')] if len(parts) > 1 else []
            for emn, eargs in expand(mn, args):
                items.append((pc, emn, eargs, lineno, raw.strip()))
                pc += 4
        except AsmError as e:
            raise AsmError(f"{name}:{lineno}: {e}  [{raw.strip()}]")

    # Pass 2: encode
    words = []
    for pc, mn, a, lineno, text in items:
        try:
            words.append(encode(pc, mn, a, labels))
        except AsmError as e:
            raise AsmError(f"{name}:{lineno}: {e}  [{text}]")
    return words, labels


def encode(pc, mn, a, labels):
    def target(s):
        s = s.strip()
        if s in labels:
            return labels[s] - pc
        return parse_int(s)

    def need(n):
        if len(a) != n:
            raise AsmError(f"'{mn}' expects {n} operands, got {len(a)}")

    if mn in R_OPS:
        need(3)
        f3, f7 = R_OPS[mn]
        return enc_r(f7, reg(a[2]), reg(a[1]), f3, reg(a[0]), OPC['reg'])
    if mn in I_OPS:
        need(3)
        return enc_i(parse_int(a[2]), reg(a[1]), I_OPS[mn], reg(a[0]), OPC['imm'])
    if mn in SHIFT_I:
        need(3)
        f3, f7 = SHIFT_I[mn]
        sh = parse_int(a[2])
        check_range(sh, 0, 31, 'shift amount')
        return enc_r(f7, sh, reg(a[1]), f3, reg(a[0]), OPC['imm'])
    if mn in LOADS:
        need(2)
        imm, rs1 = mem_operand(a[1])
        return enc_i(parse_int(imm), rs1, LOADS[mn], reg(a[0]), OPC['load'])
    if mn in STORES:
        need(2)
        imm, rs1 = mem_operand(a[1])
        return enc_s(parse_int(imm), reg(a[0]), rs1, STORES[mn], OPC['store'])
    if mn in BRANCHES:
        need(3)
        return enc_b(target(a[2]), reg(a[1]), reg(a[0]), BRANCHES[mn], OPC['branch'])
    if mn == 'lui':
        need(2); return enc_u(parse_int(a[1]), reg(a[0]), OPC['lui'])
    if mn == 'auipc':
        need(2); return enc_u(parse_int(a[1]), reg(a[0]), OPC['auipc'])
    if mn == 'jal':
        need(2); return enc_j(target(a[1]), reg(a[0]), OPC['jal'])
    if mn == 'jalr':
        if len(a) == 2:
            imm, rs1 = mem_operand(a[1])
        else:
            need(3)
            imm, rs1 = a[2], reg(a[1])
        return enc_i(parse_int(imm), rs1, 0, reg(a[0]), OPC['jalr'])
    if mn == 'ecall':
        return 0x00000073
    if mn == 'ebreak':
        return 0x00100073
    if mn == 'fence':
        return 0x0ff0000f
    raise AsmError(f"unknown instruction '{mn}'")


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument('source')
    ap.add_argument('-o', '--output', required=True, help='output .hex file')
    ap.add_argument('-l', '--listing', help='optional listing file')
    args = ap.parse_args()

    with open(args.source) as f:
        src = f.read()
    try:
        words, labels = assemble(src, args.source)
    except AsmError as e:
        sys.exit(f"error: {e}")

    with open(args.output, 'w') as f:
        for w in words:
            f.write(f"{w:08x}\n")
    if args.listing:
        by_addr = {}
        for k, v in labels.items():
            by_addr.setdefault(v, []).append(k)
        with open(args.listing, 'w') as f:
            for i, w in enumerate(words):
                for lab in by_addr.get(4 * i, []):
                    f.write(f"{lab}:\n")
                f.write(f"  {4 * i:08x}: {w:08x}\n")


if __name__ == '__main__':
    main()
