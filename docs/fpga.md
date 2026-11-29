# FPGA synthesis (Lattice ECP5)

[Back to README](../README.md)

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
  Synchronous block RAM would need registered memory interfaces (see "Simplifications and next steps" in the [README](../README.md)).
- **I/O pins are placed automatically** (no LPF file). That's fine for area and
  timing estimates; a board needs pin constraints.
