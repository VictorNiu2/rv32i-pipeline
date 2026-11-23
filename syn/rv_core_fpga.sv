// -----------------------------------------------------------------------------
// rv_core_fpga.sv - synthesis top for area/timing results
//
// rv_core without its retirement-trace port. That port exists only for
// verification, and leaving it unconnected lets synthesis remove the pipeline
// state that only feeds it (e.g. the PC and instruction carried to WB).
// The instruction and data memories stay outside: in a real system they are
// RAM blocks, not part of the core.
// -----------------------------------------------------------------------------
module rv_core_fpga (
  input  logic        clk,
  input  logic        rst,
  output logic [31:0] imem_addr,
  input  logic [31:0] imem_rdata,
  output logic [31:0] dmem_addr,
  output logic        dmem_re,
  output logic        dmem_we,
  output logic [3:0]  dmem_be,
  output logic [31:0] dmem_wdata,
  input  logic [31:0] dmem_rdata,
  output logic        halted,
  output logic        trap_illegal
);

  rv_core u_core (
    .clk               (clk),
    .rst               (rst),
    .imem_addr         (imem_addr),
    .imem_rdata        (imem_rdata),
    .dmem_addr         (dmem_addr),
    .dmem_re           (dmem_re),
    .dmem_we           (dmem_we),
    .dmem_be           (dmem_be),
    .dmem_wdata        (dmem_wdata),
    .dmem_rdata        (dmem_rdata),
    .halted            (halted),
    .trap_illegal      (trap_illegal),
    .commit_valid      (),
    .commit_pc         (),
    .commit_instr      (),
    .commit_rd_we      (),
    .commit_rd         (),
    .commit_rd_data    (),
    .commit_mem_we     (),
    .commit_mem_addr   (),
    .commit_mem_data   (),
    .commit_mem_funct3 ()
  );

endmodule
