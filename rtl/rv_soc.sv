// -----------------------------------------------------------------------------
// rv_soc.sv - core + Harvard instruction/data memories
// -----------------------------------------------------------------------------
module rv_soc #(
  parameter int    IMEM_WORDS = 4096,  // 16 KiB at 0x0000_0000
  parameter int    DMEM_WORDS = 4096,  // 16 KiB at 0x0001_0000
  parameter        IMEM_INIT  = ""     // optional $readmemh file
) (
  input  logic clk,
  input  logic rst,
  output logic halted,
  output logic trap_illegal
);

  logic [31:0] imem_addr, imem_rdata;
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic        dmem_re, dmem_we;
  logic [3:0]  dmem_be;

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

  rv_imem #(.WORDS(IMEM_WORDS), .INIT_FILE(IMEM_INIT)) u_imem (
    .addr  (imem_addr),
    .rdata (imem_rdata)
  );

  rv_dmem #(.WORDS(DMEM_WORDS)) u_dmem (
    .clk   (clk),
    .addr  (dmem_addr),
    .we    (dmem_we),
    .be    (dmem_be),
    .wdata (dmem_wdata),
    .rdata (dmem_rdata)
  );

endmodule
