// -----------------------------------------------------------------------------
// rv_branch_unit.sv - branch condition and jump/branch target (EX stage)
// -----------------------------------------------------------------------------
module rv_branch_unit
  import rv_pkg::*;
(
  input  logic        valid,
  input  ctrl_t       ctrl,
  input  logic [2:0]  funct3,
  input  logic [31:0] pc,
  input  logic [31:0] imm,
  input  logic [31:0] rs1,     // forwarded operands
  input  logic [31:0] rs2,
  output logic        redirect,
  output logic [31:0] target
);

  logic cond;

  always_comb begin
    case (funct3)
      F3_BEQ:  cond = (rs1 == rs2);
      F3_BNE:  cond = (rs1 != rs2);
      F3_BLT:  cond = ($signed(rs1) <  $signed(rs2));
      F3_BGE:  cond = ($signed(rs1) >= $signed(rs2));
      F3_BLTU: cond = (rs1 <  rs2);
      F3_BGEU: cond = (rs1 >= rs2);
      default: cond = 1'b0;
    endcase
  end

  assign redirect = valid && (ctrl.jal || ctrl.jalr || (ctrl.branch && cond));
  assign target   = ctrl.jalr ? ((rs1 + imm) & ~32'd1) : (pc + imm);

endmodule
