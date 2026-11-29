# RV32I 5-Stage Pipelined CPU

A classic in-order RISC-V CPU (IF → ID → EX → MEM → WB) in SystemVerilog that
implements the full RV32I base ISA. It has full operand forwarding, load-use
stalls and branch flushing, is verified against two independent reference
models, and is taken through FPGA synthesis and place and route.

No RISC-V GCC toolchain is needed: the repo includes its own assembler,
instruction-set simulator and random program generator.

## Highlights

- **Complete RV32I:** all 40 instructions, including FENCE, ECALL and EBREAK.
  Illegal encodings are detected and halt the core cleanly.
- **Hazard handling:** EX/MEM and MEM/WB forwarding, a write-through register
  file, a 1-cycle load-use stall, and branches resolved in EX with a 2-cycle
  flush.
- **Two verification flows:**
  - A quick flow: every program runs on the RTL and on a Python ISS, and the
    two retirement traces must match line for line.
  - A UVM environment on Verilator: constrained-random programs, with every
    retired instruction checked in lock-step against a SystemVerilog ISS *and*
    [Spike](https://github.com/riscv-software-src/riscv-isa-sim), the official
    RISC-V simulator, over DPI-C.
- **Measured thoroughness:** 127/127 functional coverage bins, and 12 bugs
  injected into the pipeline by hand, all caught.
- **Taken to hardware:** synthesized for a Lattice ECP5-25F with Yosys and
  nextpnr: 3.4k logic cells, 59–67 MHz after routing. The gate-level netlist
  passes the same regression.

## Quick start

Requires Python 3 and [Icarus Verilog](https://github.com/steveicarus/iverilog) ≥ 12
(or Verilator ≥ 5).

```bash
make test
```

This assembles 5 directed test programs and generates 20 random ones, runs
each on the RTL and on the ISS, and compares the traces:

```
test           result  instret   cycles    CPI
alu            PASS         93       99  1.065
branches       PASS         89      138  1.551
hazards        PASS         90      103  1.144
memory         PASS         79       85  1.076
programs       PASS        883     1321  1.496
rand_1         PASS        218      277  1.271
rand_2         PASS        235      297  1.264
...
25/25 passed
```

The full UVM regression needs Verilator and a UVM library (setup in
[docs/verification.md](docs/verification.md)):

```bash
make uvm-regress NSEEDS=5
```

```
runs: 25   failed: 0
Merged functional coverage over 25 runs: 127/127 bins (100.0%)
```

`make help` lists every target.

## How to review

Suggested reading order, about 30 minutes:

1. **The pipeline:** [`rtl/rv_pkg.sv`](rtl/rv_pkg.sv) defines the control
   word and the four pipeline-register structs.
   [`rtl/rv_core.sv`](rtl/rv_core.sv) is laid out top to bottom as IF, ID,
   EX, MEM, WB.
2. **Hazards:** [`rtl/rv_hazard_unit.sv`](rtl/rv_hazard_unit.sv),
   [`rtl/rv_forward_unit.sv`](rtl/rv_forward_unit.sv), and the write-through
   in [`rtl/rv_regfile.sv`](rtl/rv_regfile.sv). The table below maps each
   hazard to the logic that handles it.
3. **Checking:** [`uvm/rv_scoreboard.sv`](uvm/rv_scoreboard.sv) defines what
   counts as a pass; [`uvm/rv_coverage.sv`](uvm/rv_coverage.sv) defines what
   was exercised.

## Microarchitecture

```
           IF/ID            ID/EX              EX/MEM            MEM/WB
  ┌────┐   ┌─┐   ┌────────┐  ┌─┐  ┌───────────┐  ┌─┐  ┌─────────┐  ┌─┐  ┌──────┐
  │ PC │──▶│ │──▶│decoder │─▶│ │─▶│ fwd mux   │─▶│ │─▶│  dmem   │─▶│ │─▶│ wb   │
  │imem│   │ │   │regfile │  │ │  │ ALU       │  │ │  │ ld align│  │ │  │ mux  │
  └────┘   └─┘   │hazard  │  └─┘  │ branch    │  └─┘  └─────────┘  └─┘  └──┬───┘
     ▲           └────────┘       └─────┬─────┘   │                 │      │
     │                ▲                 │         └──── EX/MEM fwd ─┤      │
     └── redirect (taken branch/jump) ──┘               MEM/WB fwd ─┘      │
                      └──────────── regfile write (write-through) ─────────┘
```

| Hazard | Handling | Cost |
|---|---|---|
| ALU → ALU (distance 1) | EX/MEM → EX forward | 0 cycles |
| ALU/load → use (distance 2) | MEM/WB → EX forward | 0 cycles |
| Distance 3 | Register-file write-through bypass | 0 cycles |
| Load → immediate use | Hazard unit stalls PC and IF/ID, inserts a bubble | 1 cycle |
| Taken branch / JAL / JALR | Resolved in EX (predict not-taken), flush IF/ID and ID/EX | 2 cycles |
| ECALL / EBREAK / illegal | Treated like a redirect: younger instructions squashed, fetch stops, `halted` when it retires | — |

### Memory map

| Region | Address | Size |
|---|---|---|
| Instruction ROM | `0x0000_0000` | 16 KiB |
| Data RAM | `0x0001_0000` | 16 KiB |

Programs start at PC 0 and finish with `ecall`; `a0 == 0` means pass. Only
naturally aligned loads and stores are supported.

## Verification

| Layer | What it checks |
|---|---|
| Trace compare (`make test`) | RTL and Python ISS retire the same instructions with the same register writes and stores; directed programs also self-check (`a0 == 0`) |
| UVM retirement compare | every retired instruction matches both the SV ISS and Spike (PC, encoding, register write, store) |
| UVM bus compare | every load/store matches a real data-bus access (address, byte enables, data lanes); a squashed store that still reaches memory is caught |
| SVA | aligned fetch, legal byte enables, no read and write together, nothing retires after halt, no writes to x0 |
| Functional coverage | 127 bins: every instruction, branch outcomes, every byte offset, RAW distances 1–3 per producer and operand, every forwarding and stall path |

Spike catches mistakes that a home-made reference model would share with the
RTL. To demonstrate this, the same bug (LH zero-extends) was put into both the
RTL and the SV ISS: the ISS raised no errors, and Spike failed all 12 random
runs.

Full details, including the bug-injection table, are in
[docs/verification.md](docs/verification.md).

## Results

**Performance** (directed programs, including 4 cycles of pipeline fill):

| Program | Instructions | Cycles | CPI |
|---|---:|---:|---:|
| alu | 93 | 99 | 1.07 |
| hazards | 90 | 103 | 1.14 |
| memory | 79 | 85 | 1.08 |
| branches | 89 | 138 | 1.55 |
| programs (fib, recursive factorial, bubble sort) | 883 | 1321 | 1.50 |

Loop-heavy code is dominated by the 2-cycle taken-branch penalty.

**FPGA** (Lattice LFE5U-25F, speed grade 6, core only):

| Logic cells | Flip-flops | Block RAM / DSP | Post-route Fmax (8 seeds) |
|---:|---:|---:|---|
| 3,376 (13%) | 1,438 (5%) | 0 | 59.3–66.6 MHz, median 63.5 |

The critical path is MEM/WB result → forwarding mux → ALU adder → EX/MEM.
Details are in [docs/fpga.md](docs/fpga.md).

## Repository layout

| Path | Contents |
|---|---|
| `rtl/` | The CPU: `rv_core` (pipeline), decoder, ALU, register file, forward/hazard/branch units, memories, `rv_soc` top |
| `tb/tb_rv_soc.sv` | Plain testbench: loads a program, writes a retirement trace, prints CPI |
| `sw/` | `rvasm.py` assembler, `rviss.py` reference ISS, `gen_random.py` program generator, `regress.py` trace-compare driver |
| `tests/*.S` | Directed self-checking programs: ALU, hazards, branches, memory, small programs |
| `uvm/` | UVM environment and Spike DPI-C bridge ([docs/verification.md](docs/verification.md)) |
| `scripts/` | Parallel UVM regression and coverage merge |
| `syn/` | FPGA synthesis top and place-and-route sweep ([docs/fpga.md](docs/fpga.md)) |
| `docs/` | Verification and FPGA write-ups |

Build outputs go to `build/`, `logs/` and `cov/` (git-ignored); `make clean`
removes them.

## Limitations and next steps

- **Memories are combinational-read.** Real SRAM/BRAM is synchronous, which
  usually means registering the PC address into the memory one stage early, or
  adding stall/valid handshakes (needed for caches or a bus anyway).
- **No CSRs, interrupts, or exceptions.** ECALL/EBREAK/illegal simply halt.
  Adding Zicsr and precise traps fits naturally at the EX-stage redirect point.
- **Branch penalty.** Moving JAL to ID, or adding a BTB/BHT, reduces the
  2-cycle penalty that dominates CPI in loops.
- **M extension.** A multi-cycle multiplier/divider in EX needs a stall input
  to the hazard unit for the instructions behind it.
