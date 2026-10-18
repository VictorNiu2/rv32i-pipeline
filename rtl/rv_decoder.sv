// -----------------------------------------------------------------------------
// rv_decoder.sv - RV32I instruction decoder and immediate generator (ID stage)
// -----------------------------------------------------------------------------
module rv_decoder
  import rv_pkg::*;
(
  input  logic [31:0] instr,
  output ctrl_t       ctrl,
  output logic [31:0] imm,
  output logic [4:0]  rs1,
  output logic [4:0]  rs2,
  output logic [4:0]  rd,
  output logic [2:0]  funct3,
  output logic        uses_rs1,   // used by the hazard unit to avoid
  output logic        uses_rs2    // stalling on fields that are not registers
);

  logic [6:0] opcode;
  logic [6:0] funct7;

  assign opcode = instr[6:0];
  assign funct3 = instr[14:12];
  assign funct7 = instr[31:25];
  assign rd     = instr[11:7];
  assign rs1    = instr[19:15];
  assign rs2    = instr[24:20];

  // Immediate formats
  logic [31:0] imm_i, imm_s, imm_b, imm_u, imm_j;
  assign imm_i = {{20{instr[31]}}, instr[31:20]};
  assign imm_s = {{20{instr[31]}}, instr[31:25], instr[11:7]};
  assign imm_b = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};
  assign imm_u = {instr[31:12], 12'b0};
  assign imm_j = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

  function automatic alu_op_e alu_from_funct3(input logic [2:0] f3, input logic alt);
    case ({alt, f3})
      4'b0_000: return ALU_ADD;
      4'b1_000: return ALU_SUB;
      4'b0_101: return ALU_SRL;
      4'b1_101: return ALU_SRA;
      default: begin
        case (f3)
          3'b001:  return ALU_SLL;
          3'b010:  return ALU_SLT;
          3'b011:  return ALU_SLTU;
          3'b100:  return ALU_XOR;
          3'b110:  return ALU_OR;
          default: return ALU_AND;
        endcase
      end
    endcase
  endfunction

  always_comb begin
    ctrl     = '0;          // ALU_ADD, OPA_RS1, OPB_RS2, no side effects
    imm      = '0;
    uses_rs1 = 1'b0;
    uses_rs2 = 1'b0;

    case (opcode)
      OPC_LUI: begin
        ctrl.reg_write = 1'b1;
        ctrl.opa_sel   = OPA_ZERO;
        ctrl.opb_sel   = OPB_IMM;
        imm            = imm_u;
      end

      OPC_AUIPC: begin
        ctrl.reg_write = 1'b1;
        ctrl.opa_sel   = OPA_PC;
        ctrl.opb_sel   = OPB_IMM;
        imm            = imm_u;
      end

      OPC_JAL: begin
        ctrl.reg_write = 1'b1;
        ctrl.jal       = 1'b1;
        imm            = imm_j;
      end

      OPC_JALR: begin
        ctrl.reg_write = 1'b1;
        ctrl.jalr      = 1'b1;
        imm            = imm_i;
        uses_rs1       = 1'b1;
        ctrl.illegal   = (funct3 != 3'b000);
      end

      OPC_BRANCH: begin
        ctrl.branch  = 1'b1;
        imm          = imm_b;
        uses_rs1     = 1'b1;
        uses_rs2     = 1'b1;
        ctrl.illegal = (funct3 == 3'b010) || (funct3 == 3'b011);
      end

      OPC_LOAD: begin
        ctrl.reg_write = 1'b1;
        ctrl.mem_read  = 1'b1;
        ctrl.opb_sel   = OPB_IMM;
        imm            = imm_i;
        uses_rs1       = 1'b1;
        ctrl.illegal   = (funct3 == 3'b011) || (funct3 == 3'b110) || (funct3 == 3'b111);
      end

      OPC_STORE: begin
        ctrl.mem_write = 1'b1;
        ctrl.opb_sel   = OPB_IMM;
        imm            = imm_s;
        uses_rs1       = 1'b1;
        uses_rs2       = 1'b1;
        ctrl.illegal   = (funct3 != F3_B) && (funct3 != F3_H) && (funct3 != F3_W);
      end

      OPC_IMM: begin
        ctrl.reg_write = 1'b1;
        ctrl.opb_sel   = OPB_IMM;
        ctrl.alu_op    = alu_from_funct3(funct3, (funct3 == 3'b101) && instr[30]);
        imm            = imm_i;
        uses_rs1       = 1'b1;
        // Shift-immediates reuse the upper immediate bits as funct7
        if (funct3 == 3'b001)
          ctrl.illegal = (funct7 != 7'b0000000);
        else if (funct3 == 3'b101)
          ctrl.illegal = (funct7 != 7'b0000000) && (funct7 != 7'b0100000);
      end

      OPC_REG: begin
        ctrl.reg_write = 1'b1;
        ctrl.alu_op    = alu_from_funct3(funct3, instr[30]);
        uses_rs1       = 1'b1;
        uses_rs2       = 1'b1;
        ctrl.illegal   = !((funct7 == 7'b0000000) ||
                           (funct7 == 7'b0100000 && (funct3 == 3'b000 || funct3 == 3'b101)));
      end

      OPC_FENCE: begin
        // Single in-order hart with no caches: FENCE is a no-op
      end

      OPC_SYSTEM: begin
        if (instr == INSTR_ECALL || instr == INSTR_EBREAK) ctrl.halt = 1'b1;
        else                                                ctrl.illegal = 1'b1;  // no CSRs
      end

      default: ctrl.illegal = 1'b1;
    endcase

    if (instr[1:0] != 2'b11) ctrl.illegal = 1'b1;  // compressed not supported

    // An illegal instruction must have no architectural side effects
    if (ctrl.illegal) begin
      ctrl         = '0;
      ctrl.illegal = 1'b1;
      uses_rs1     = 1'b0;
      uses_rs2     = 1'b0;
    end
  end

endmodule
