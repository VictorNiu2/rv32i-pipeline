#!/usr/bin/env python3
"""RV32I instruction-set simulator used as the golden reference model.

Executes a $readmemh image one instruction at a time and writes a retirement
trace in exactly the format produced by tb/tb_rv_soc.sv, so the two can be
compared line by line:

    PC <pc> INSN <insn> [W x<rd> <value>] [S <addr> <data> <bytes>]

Memory map matches rv_soc: 16 KiB instruction ROM at 0x0, 16 KiB data RAM at
0x0001_0000. Data accesses outside the RAM or misaligned are reported as
errors (they mean the test program is broken, not the CPU).
"""
import argparse
import sys

MASK = 0xffffffff
IMEM_WORDS = 4096
DMEM_BASE = 0x10000
DMEM_SIZE = 0x4000


class ISSError(Exception):
    pass


def sx(v, bits):
    v &= (1 << bits) - 1
    return v - (1 << bits) if v >> (bits - 1) else v


def s32(v):
    return sx(v, 32)


class RV32I:
    def __init__(self, words):
        if len(words) > IMEM_WORDS:
            raise ISSError('program larger than instruction memory')
        self.imem = list(words) + [0] * (IMEM_WORDS - len(words))
        self.dmem = bytearray(DMEM_SIZE)
        self.x = [0] * 32
        self.pc = 0
        self.halted = False

    def _dm(self, addr, size):
        if addr % size:
            raise ISSError(f'misaligned {size}-byte access at {addr:08x} (pc={self.pc:08x})')
        if not (DMEM_BASE <= addr and addr + size <= DMEM_BASE + DMEM_SIZE):
            raise ISSError(f'data access out of range at {addr:08x} (pc={self.pc:08x})')
        return addr - DMEM_BASE

    def load(self, addr, size, signed):
        i = self._dm(addr, size)
        v = int.from_bytes(self.dmem[i:i + size], 'little')
        return sx(v, 8 * size) & MASK if signed else v

    def store(self, addr, size, value):
        i = self._dm(addr, size)
        self.dmem[i:i + size] = (value & ((1 << 8 * size) - 1)).to_bytes(size, 'little')

    def step(self):
        """Execute one instruction and return its trace line."""
        pc = self.pc
        insn = self.imem[(pc >> 2) % IMEM_WORDS]
        op = insn & 0x7f
        rd = (insn >> 7) & 0x1f
        f3 = (insn >> 12) & 0x7
        rs1 = (insn >> 15) & 0x1f
        rs2 = (insn >> 20) & 0x1f
        f7 = insn >> 25
        a, b = self.x[rs1], self.x[rs2]
        imm_i = sx(insn >> 20, 12)
        imm_s = sx(((insn >> 25) << 5) | ((insn >> 7) & 0x1f), 12)
        imm_b = sx((((insn >> 31) & 1) << 12) | (((insn >> 7) & 1) << 11) |
                   (((insn >> 25) & 0x3f) << 5) | (((insn >> 8) & 0xf) << 1), 13)
        imm_u = insn & 0xfffff000
        imm_j = sx((((insn >> 31) & 1) << 20) | (((insn >> 12) & 0xff) << 12) |
                   (((insn >> 20) & 1) << 11) | (((insn >> 21) & 0x3ff) << 1), 21)

        wb = None
        st = None
        npc = (pc + 4) & MASK

        def alu(f3, alt, a, b):
            sh = b & 0x1f
            if f3 == 0: return (a - b) if alt else (a + b)
            if f3 == 1: return a << sh
            if f3 == 2: return int(s32(a) < s32(b))
            if f3 == 3: return int(a < b)
            if f3 == 4: return a ^ b
            if f3 == 5: return (s32(a) >> sh) if alt else (a >> sh)
            if f3 == 6: return a | b
            return a & b

        if insn & 3 != 3:
            raise ISSError(f'illegal instruction {insn:08x} at {pc:08x}')
        if op == 0x37:
            wb = imm_u
        elif op == 0x17:
            wb = pc + imm_u
        elif op == 0x6f:
            wb, npc = pc + 4, (pc + imm_j) & MASK
        elif op == 0x67 and f3 == 0:
            wb, npc = pc + 4, (a + imm_i) & MASK & ~1
        elif op == 0x63 and f3 not in (2, 3):
            cond = {0: a == b, 1: a != b, 4: s32(a) < s32(b), 5: s32(a) >= s32(b),
                    6: a < b, 7: a >= b}[f3]
            if cond:
                npc = (pc + imm_b) & MASK
        elif op == 0x03 and f3 in (0, 1, 2, 4, 5):
            size = 1 << (f3 & 3)
            wb = self.load((a + imm_i) & MASK, size, signed=not (f3 & 4))
        elif op == 0x23 and f3 in (0, 1, 2):
            size = 1 << f3
            addr = (a + imm_s) & MASK
            self.store(addr, size, b)
            st = (addr, b & ((1 << 8 * size) - 1), size)
        elif op == 0x13:
            if f3 == 1 and f7 != 0 or f3 == 5 and f7 not in (0, 0x20):
                raise ISSError(f'illegal instruction {insn:08x} at {pc:08x}')
            wb = alu(f3, f3 == 5 and bool(insn & (1 << 30)), a, imm_i & MASK)
        elif op == 0x33:
            if not (f7 == 0 or f7 == 0x20 and f3 in (0, 5)):
                raise ISSError(f'illegal instruction {insn:08x} at {pc:08x}')
            wb = alu(f3, f7 == 0x20, a, b)
        elif op == 0x0f:
            pass
        elif insn in (0x00000073, 0x00100073):
            self.halted = True
        else:
            raise ISSError(f'illegal instruction {insn:08x} at {pc:08x}')

        line = f"PC {pc:08x} INSN {insn:08x}"
        if wb is not None and rd != 0:
            self.x[rd] = wb & MASK
            line += f" W x{rd} {self.x[rd]:08x}"
        if st is not None:
            line += f" S {st[0]:08x} {st[1]:08x} {st[2]}"
        self.pc = npc
        return line


def load_hex(path):
    with open(path) as f:
        return [int(t, 16) for t in f.read().split() if not t.startswith('@')]


def run(words, max_steps=1_000_000):
    cpu = RV32I(words)
    trace = []
    while not cpu.halted:
        if len(trace) >= max_steps:
            raise ISSError(f'no ECALL within {max_steps} instructions')
        trace.append(cpu.step())
    return cpu, trace


def main():
    ap = argparse.ArgumentParser(description='RV32I reference ISS')
    ap.add_argument('hex')
    ap.add_argument('-t', '--trace', help='write retirement trace here')
    ap.add_argument('--max-steps', type=int, default=1_000_000)
    args = ap.parse_args()
    try:
        cpu, trace = run(load_hex(args.hex), args.max_steps)
    except ISSError as e:
        sys.exit(f'ISS error: {e}')
    if args.trace:
        with open(args.trace, 'w') as f:
            f.write('\n'.join(trace) + '\n')
    print(f'ISS: {len(trace)} instructions retired, a0=0x{cpu.x[10]:08x}')


if __name__ == '__main__':
    main()
