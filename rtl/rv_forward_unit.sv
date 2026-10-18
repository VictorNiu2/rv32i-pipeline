// -----------------------------------------------------------------------------
// rv_forward_unit.sv - operand forwarding into the EX stage
//
// The youngest producer wins: a result in EX/MEM is newer than one in MEM/WB.
// Loads in EX/MEM never need forwarding here, because the hazard unit stalls a
// dependent instruction for one cycle so the load data arrives via MEM/WB.
// -----------------------------------------------------------------------------
module rv_forward_unit
  import rv_pkg::*;
(
  input  logic [4:0] ex_rs1,
  input  logic [4:0] ex_rs2,
  input  logic       mem_reg_write,
  input  logic [4:0] mem_rd,
  input  logic       wb_reg_write,
  input  logic [4:0] wb_rd,
  output fwd_sel_e   fwd_a,
  output fwd_sel_e   fwd_b
);

  always_comb begin
    if (mem_reg_write && mem_rd != 5'd0 && mem_rd == ex_rs1)    fwd_a = FWD_EXMEM;
    else if (wb_reg_write && wb_rd != 5'd0 && wb_rd == ex_rs1)  fwd_a = FWD_MEMWB;
    else                                                        fwd_a = FWD_NONE;

    if (mem_reg_write && mem_rd != 5'd0 && mem_rd == ex_rs2)    fwd_b = FWD_EXMEM;
    else if (wb_reg_write && wb_rd != 5'd0 && wb_rd == ex_rs2)  fwd_b = FWD_MEMWB;
    else                                                        fwd_b = FWD_NONE;
  end

endmodule
