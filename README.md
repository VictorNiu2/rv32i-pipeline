# RV32I 5-stage pipelined CPU (SystemVerilog)

A classic in-order IF / ID / EX / MEM / WB pipeline implementing the full
RV32I base ISA, with forwarding, load-use stalls, and branch flushing.
It is verified two ways: a lightweight flow (Python assembler, golden-model ISS,
random hazard tests, trace diff) and a UVM environment with two lock-step
reference models (a SystemVerilog ISS and Spike, the official RISC-V
simulator, over DPI-C), constrained-random programs, and functional
coverage. No RISC-V GCC toolchain is needed.

## Pipeline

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
| Distance 3 | Register file write-through bypass | 0 cycles |
| Load → immediate use | Hazard unit stalls PC and IF/ID, inserts a bubble | 1 cycle |
| Taken branch / JAL / JALR | Resolved in EX (predict not-taken), flush IF/ID and ID/EX | 2 cycles |
| ECALL / EBREAK / illegal | Treated like a redirect: younger instructions squashed, fetch stops, `halted` when it retires | — |

## Files

| Path | Contents |
|---|---|
| `rtl/rv_pkg.sv` | Opcodes, control word (`ctrl_t`), pipeline register structs |
| `rtl/rv_core.sv` | The pipeline: stage logic and pipeline registers |
| `rtl/rv_decoder.sv` | Decode, immediate generation, illegal-instruction detection |
| `rtl/rv_alu.sv` | ALU |
| `rtl/rv_regfile.sv` | 2R1W register file with write-through bypass |
| `rtl/rv_forward_unit.sv` | Forwarding select for EX operands |
| `rtl/rv_hazard_unit.sv` | Load-use stall and flush control |
| `rtl/rv_branch_unit.sv` | Branch condition and target |
| `rtl/rv_imem.sv`, `rtl/rv_dmem.sv` | Instruction ROM and byte-enable data RAM |
| `rtl/rv_soc.sv` | Core + memories |
| `tb/tb_rv_soc.sv` | Testbench: loads a program, writes a retirement trace, prints CPI |
| `sw/rvasm.py` | Two-pass RV32I assembler with common pseudo-instructions |
| `sw/rviss.py` | Instruction-set simulator used as the reference model |
| `sw/gen_random.py` | Random program generator biased toward hazards |
| `sw/regress.py` | Runs every test on RTL and ISS and diffs the traces |
| `tests/*.S` | Directed self-checking tests (ALU, hazards, branches, memory, programs) |
| `uvm/` | UVM environment (see below) |
| `scripts/uvm_regress.sh`, `scripts/cov_merge.py` | Parallel UVM regression and coverage merge |
| `syn/rv_core_fpga.sv` | FPGA synthesis top: `rv_core` without the verification-only trace port |
| `syn/pnr_sweep.sh` | nextpnr place and route over several seeds, Fmax summary |

## Running

Requires Python 3 and Icarus Verilog (≥ 12) or Verilator (≥ 5).

```bash
make test                       # directed + 20 random tests on Icarus
```

```bash
make test SIM=verilator RANDOM=300
```

```bash
make wave TEST=branches         # dump build/wave/wave.vcd for one test
```

```bash
make lint                       # verilator -Wall
```

Each test passes only if the RTL retires exactly the same instruction stream
as the ISS, with identical register writes and stores (`PC … INSN … W xN … S …`
per instruction). Directed tests must also end with `a0 == 0`.

## UVM testbench (`uvm/`)

A UVM 1800.2 environment that runs on Verilator. It uses the same toolchain
setup as `~/eda/axi_lite_uvm`: the UVM library in `~/eda/uvm-verilator` and
`~/eda/macos-shim/malloc.h`. The DUT is `rv_core` on its own; UVM agents
take the place of both memories.

```
tb_top.sv            clock/reset, rv_core, four interfaces, white-box probes, run_test()
rv_if.sv             imem / dmem / commit / pipe interfaces + bus and retirement assertions
rv_uvm_pkg.sv        memory map, includes the classes below
  rv_isa             independent RV32I decode / encode / disassembler / ALU
  rv_mem_model       word memory shared by a responder and the reference model
  rv_imem_agent      reactive responder: instruction fetch
  rv_dmem_agent      reactive responder (reads + byte-enable writes) + bus monitor
  rv_commit_agent    passive: retirement monitor + pipeline-probe monitor
  rv_ref_model       what the scoreboard needs from a reference model
  rv_iss             SystemVerilog reference model
  rv_spike_ref       Spike as a reference model (DPI-C imports; built with Spike only)
  rv_scoreboard      retirement compare + data-bus compare, against every model
cosim/rv_spike_dpi.cc  C++ bridge: one Spike hart, the rv_soc memory map, step(1) per call
  rv_coverage        127 functional bins (below), illegal bins as invariants
  rv_env             wires it together
  rv_gen             constrained-random program generator (cfg / instr / program)
  rv_test_lib        tests (below)
```

**Memories as responders.** The core reads both memories combinationally.
Each responder drives `rdata` on the falling edge, half a cycle after the
address settles, and applies stores on the rising edge from clocking-block
samples. The directed programs take exactly the same number of cycles here as
with the RTL memories in `rv_soc`, which confirms the timing matches.

**Stimulus is the program.** As in riscv-dv and the Ibex UVM environment,
the test generates a program before reset and loads it into the instruction
memory model:

- `rv_instr` is a randomized instruction: opcode, registers, immediate,
  branch distance, and memory offset.
- `rv_program_gen` lays the instructions out. The prologue seeds registers
  and data, the body runs inside a short loop, and all branches go forward
  so every program terminates.
- `rv_gen_cfg` holds the register pool and per-kind weights that the tests
  reshape.

**Checking.** Three independent checks:

1. **Retirement compare.** The scoreboard steps `rv_iss` and Spike on every
   retired instruction. PC, encoding, register write and store must match
   exactly, for each model.
2. **Bus compare.** Every retired load or store must match the oldest
   unclaimed data-bus access: address, byte enables, and the data on the
   enabled lanes. No bus access may be left over at the end, so a squashed
   store that still reaches memory is caught, as is a wrong byte lane that a
   trace comparison would only notice when the byte is read back.
3. **SVA in the interfaces.** Aligned fetch, legal byte enables for the
   address, no simultaneous read and write, nothing retiring after halt, and
   no writes to x0.

| Test | Stimulus |
|---|---|
| `rv_random_test` | default mix, 8-register pool |
| `rv_hazard_test` | 3-register pool, ALU/load heavy: dense forwarding and load-use stalls |
| `rv_branch_test` | branch/JAL/JALR heavy: redirects and flushes |
| `rv_mem_test` | load/store heavy on a 16-byte window: byte lanes and aliasing |
| `rv_hex_test` | any assembled program (`+HEX=`); the program checks itself (`a0 == 0`) |

```bash
make uvm                                        # rv_random_test, seed 1
```

```bash
make uvm UVM_TEST=rv_hazard_test SEED=7
```

```bash
make uvm UVM_TEST=rv_hex_test HEX_TEST=branches
```

```bash
make uvm WAVES=1 VERBOSITY=UVM_HIGH             # waves.fst + every retirement and bus access
```

```bash
make uvm-regress NSEEDS=25                      # 4 random tests x 25 seeds + 5 programs, merged coverage
```

Other plusargs: `+NUM_INSTR=<n>`, `+MAX_CYCLES=<n>`, `+SHOW_PROGRAM` (print the
generated program with disassembly), `+REF=iss|spike|both`, `+SPIKE_LOG=<file>`.

### Spike co-simulation

`rv_iss` was written alongside the RTL, so a misreading of the spec would
be in both and go unnoticed. Spike, the RISC-V reference simulator, closes that
gap. It is linked into the simulator and stepped in lock-step through DPI-C:

1. On the first retired instruction, `rv_spike_ref` calls `rv_spike_init()`,
   which creates an RV32I machine-mode Spike hart at PC 0 with the `rv_soc`
   memory map. It then copies the program in with `rv_spike_write_word()`.
2. For every instruction the DUT retires, the scoreboard calls
   `rv_spike_step()`. That runs `processor_t::step(1)` and returns the PC,
   encoding, register write and memory access from Spike's commit log, which
   are compared exactly like `rv_iss`'s prediction.
3. `ecall`/`ebreak` are reported as a halt and not executed, because Spike
   would trap to `mtvec`. Any other trap (for example a load outside RAM) is
   an error.

Report IDs name the model: `SCB_ISS` / `SCB_SPIKE` for retirement mismatches,
`BUS_ISS` / `BUS_SPIKE` for bus mismatches. `+REF=` picks the models (default
`both`). The Makefile turns co-sim on when it finds Spike under `SPIKE_HOME`
(default `~/eda/spike`); `make uvm SPIKE=0` builds without it.

**Results.** `make uvm-regress NSEEDS=25`: 105/105 runs pass with coverage
127/127, and 47,389 retired instructions were each checked against both
models. To show what Spike adds, the same misreading (LH zero-extends) was
put into both the RTL and `rv_iss`. The ISS raised no errors, because it
agreed with the broken RTL. Spike failed all 12 random runs (`SCB_SPIKE`,
`BUS_SPIKE`).

**Building Spike** (tested at riscv-isa-sim commit `7d1ee24`; needs `brew install dtc`):

```bash
git clone https://github.com/riscv-software-src/riscv-isa-sim.git ~/eda/riscv-isa-sim
cd ~/eda/riscv-isa-sim && git submodule update --init
mkdir build && cd build
CFLAGS="-O2 -g0" CXXFLAGS="-O2 -g0" ../configure --prefix=$HOME/eda/spike \
    --with-boost=no --with-boost-asio=no --with-boost-regex=no
make -j && make install
```

Building without debug info (`-g0`) keeps the build directory near 300 MB
instead of over 1.3 GB.

### Functional coverage (127 bins)

| Group | Bins | Contents |
|---|---:|---|
| `instr` | 40 | every RV32I instruction including FENCE, ECALL, EBREAK |
| `branch` | 12 | each branch × taken / not taken (sampled in EX) |
| `branch_eq` | 6 | each branch with equal operands (the boundary of every condition) |
| `jump` | 4 | JAL, JALR × link to x0 / link to a register |
| `mem` | 20 | each load/store × every naturally aligned byte offset (misaligned is illegal) |
| `load_sign` | 4 | LB, LH × negative / positive value |
| `raw` | 24 | producer {ALU, load, link, LUI/AUIPC} × {rs1, rs2} × distance 1/2/3 |
| `x0` | 6 | writes to x0 by ALU, load, link, LUI/AUIPC; x0 read 1 or 2 instructions after such a write |
| `pipe` | 11 | EX/MEM and MEM/WB forwarding per operand, load-use stall per operand, register-file bypass per operand, redirect by branch / JAL / JALR |

Two illegal bins act as pipeline invariants: forwarding a load's *address*
from EX/MEM (a missing load-use stall), and a stall in the same cycle as a
redirect. `make uvm-regress` fails unless merged coverage is 100% with no
illegal hits. The last regression (`NSEEDS=25`, 105 runs) reached 127/127
bins; the least-hit bin had 21 hits.

### Bug-injection check

Each of these bugs was put into a copy of the RTL and run through
`make uvm-regress NSEEDS=5` (20 random runs + 5 directed programs). All 12
are caught. The checks that fired are listed by error ID: `SCB` is the
retirement compare, `SCB_BUS` the bus compare, `COV_ILLEGAL` an illegal
coverage bin, and `SVA:` an interface assertion. These runs predate Spike
co-sim; `SCB` and `SCB_BUS` are now `SCB_ISS` and `BUS_ISS`.

| Injected bug | Failing runs | Caught by |
|---|---:|---|
| No EX/MEM → EX forwarding | 25/25 | SCB, SCB_BUS |
| No MEM/WB → EX forwarding | 23/25 | SCB, SCB_BUS |
| Forwarding priority reversed (older result wins) | 18/25 | SCB, SCB_BUS, COV_ILLEGAL, SVA:a_fetch_aligned |
| No register-file write-through | 24/25 | SCB, SCB_BUS |
| No load-use stall | 23/25 | COV_ILLEGAL (`fwd_from_load_in_mem`), SCB, SCB_BUS |
| Load-use stall ignores rs2 | 17/25 | SCB, COV_ILLEGAL, SCB_BUS |
| IF/ID not flushed on redirect | 24/25 | SCB, SCB_BUS |
| ID/EX not flushed on redirect | 24/25 | SCB, SCB_BUS |
| x0 result forwarded | 5/25 † | SCB, COV_ILLEGAL, SCB_BUS |
| SB uses byte lane 0 regardless of address | 20/25 | SVA:a_byte_be |
| LH zero-extends | 17/25 | SCB, SCB_BUS |
| BGE behaves as BGT | 14/25 † | SCB, SCB_BUS |

† The first pass caught these two in only 2/25 and 9/25 runs, and for
"x0 forwarded" only the directed programs caught it. Neither situation (a
read of x0 right after a write to it, or a branch comparing equal values) had
a coverage bin. The `branch_eq` and `x0:raw` bins were added for them, along
with stimulus to fill the bins: 25% of branches compare a register with
itself, and `rv_hazard_test` uses x0 three times as often. With these
changes, `rv_hazard_test` catches the x0 bug on 3 of 5 seeds, and
`rv_random_test` catches the BGE bug on all 5.

### Verilator notes

- **Covergroups** compile but collect nothing in Verilator 5.052, and cross
  selects with `intersect` raise `COVERIGN` warnings. `rv_coverage` keeps
  covergroups for commercial simulators and counts every bin by hand.
- **Implication chains** (`kind == K -> ...`) on a non-random member are
  mis-solved and reported as unsatisfiable, so `rv_instr` uses constraint
  `if`/`else`. Alignment and corner immediates are applied in
  `post_randomize` instead of `dist`/modulo constraints.
- **Paths with spaces.** GNU make, which Verilator uses, cannot build in one.
  When the project path contains a space, the Makefile places the object
  directory under `/tmp`.

## FPGA synthesis (Lattice ECP5)

Yosys reads the SystemVerilog unchanged through the yosys-slang front end,
maps it with `synth_ecp5`, and nextpnr-ecp5 places and routes it. Both come
from YosysHQ OSS CAD Suite (tested with the 2026-11-22 build, unpacked to
`~/eda/oss-cad-suite`; override with `OSS_CAD=`).

- **Device:** LFE5U-25F, CABGA381 package, speed grade 6 (the ULX3S board's
  chip). Override with `ECP5_DEV`, `ECP5_PKG`, `ECP5_SPEED`.
- **Top:** `syn/rv_core_fpga.sv`, which is `rv_core` without its trace port, so
  state that only feeds the trace is optimized away.
- **Memories are not included.** They read in the same cycle, which no block
  RAM supports, so they would become flip-flops. In a real system they are
  RAM outside the core.

```bash
make syn                 # synthesize, print cell counts
```

```bash
make pnr                 # place and route over 8 seeds, post-route Fmax per seed
```

```bash
make gatesim             # simulate the ECP5 netlist against the ISS
```

**Results**

| Resource | Used | LFE5U-25F |
|---|---:|---:|
| LUT4 | 3,128 | |
| Logic cells (TRELLIS_COMB) | 3,376 | 13% |
| Flip-flops | 1,438 | 5% |
| Carry cells (CCU2C) | 109 | |
| Block RAM, DSP | 0 | 0% |
| I/O | 170 | 86% |

Post-route Fmax over 8 placement seeds ranges from 59.3 to 66.6 MHz (median
63.5 MHz) against a 50 MHz target. The critical path is about 15 ns, a
third logic and two-thirds routing:

> MEM/WB result → write-back mux → MEM/WB forwarding mux → ALU operand →
> 32-bit adder carry chain → EX/MEM result register

That's the cost of forwarding: a result computed in one cycle has to cross
the write-back mux, the forwarding mux and a full adder before the next edge.

**Gate-level check.** `make gatesim` replaces `rv_core` with the ECP5-mapped
netlist: one flat module of LUT4, carry and flip-flop cells, simulated with
Yosys's cell models. It then runs the same trace-vs-ISS regression as the
RTL. 25/25 pass (5 directed, 20 random) with cycle counts identical to the
RTL. The testbench only uses `rv_core`'s ports when `GATE_SIM` is defined.

**Notes**

- **The register file is 1,024 of the 1,438 flip-flops.** Its reset stops
  Yosys from using the ECP5's distributed RAM, which can't be reset. Without
  the reset: 414 flip-flops, 1,855 LUT4s plus 32 DPR16X4 RAM cells, and a
  median Fmax of 65.5 MHz. Not applied, because the reference models (and
  the tests) assume registers start at zero.
- **Memory paths are outside the register-to-register Fmax.** The best seed
  has 10.0 ns from inputs to registers and 8.2 ns from registers to
  outputs. In a full system, `dmem_addr` → RAM → `dmem_rdata` → load
  alignment → MEM/WB is a single cycle that includes the RAM access.
  Synchronous block RAM would need registered memory interfaces (see below).
- **I/O pins are placed automatically** (no LPF file). That's fine for area and
  timing estimates; a board needs pin constraints.

## Memory map and software conventions

| Region | Address | Size |
|---|---|---|
| Instruction ROM | `0x0000_0000` | 16 KiB |
| Data RAM | `0x0001_0000` | 16 KiB |

Programs start at PC 0 and finish with `ecall`; `a0 == 0` means pass.
Only naturally aligned loads and stores are supported.

## Results

| Test | Instructions | Cycles | CPI |
|---|---|---|---|
| alu | 93 | 99 | 1.07 |
| hazards | 90 | 103 | 1.14 |
| memory | 79 | 85 | 1.08 |
| branches | 89 | 138 | 1.55 |
| programs (fib, recursive factorial, bubble sort) | 883 | 1321 | 1.50 |

The cycle counts include 4 cycles of pipeline fill. Loop-heavy code is
dominated by the 2-cycle taken-branch penalty.

## Simplifications and next steps

- **Memories are combinational-read.** Real SRAM/BRAM is synchronous, which
  usually means registering the PC address into the memory one stage early, or
  adding stall/valid handshakes (needed for caches or a bus anyway).
- **No CSRs, interrupts, or exceptions.** ECALL/EBREAK/illegal simply halt.
  Adding Zicsr and precise traps fits naturally at the EX-stage redirect point.
- **Branch penalty.** Moving JAL to ID, or adding a BTB/BHT, reduces the
  2-cycle penalty that dominates CPI in loops.
- **M extension.** A multi-cycle multiplier/divider in EX needs a stall input
  to the hazard unit for the instructions behind it.
