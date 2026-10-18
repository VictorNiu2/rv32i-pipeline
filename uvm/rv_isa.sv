// RV32I decode / encode / disassembly helpers shared by the program generator,
// the reference model and coverage. Independent of the RTL decoder on purpose.

typedef enum int {
  I_LUI, I_AUIPC, I_JAL, I_JALR,
  I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU,
  I_LB, I_LH, I_LW, I_LBU, I_LHU,
  I_SB, I_SH, I_SW,
  I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI, I_SLLI, I_SRLI, I_SRAI,
  I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR, I_SRL, I_SRA, I_OR, I_AND,
  I_FENCE, I_ECALL, I_EBREAK,
  I_ILLEGAL
} rv_op_e;

function automatic bit rv_is_branch(rv_op_e op);  return op inside {[I_BEQ:I_BGEU]};  endfunction
function automatic bit rv_is_load(rv_op_e op);    return op inside {[I_LB:I_LHU]};    endfunction
function automatic bit rv_is_store(rv_op_e op);   return op inside {[I_SB:I_SW]};     endfunction
function automatic bit rv_is_alu_imm(rv_op_e op); return op inside {[I_ADDI:I_SRAI]}; endfunction
function automatic bit rv_is_alu_reg(rv_op_e op); return op inside {[I_ADD:I_AND]};   endfunction
function automatic bit rv_is_jump(rv_op_e op);    return op inside {I_JAL, I_JALR};   endfunction
function automatic bit rv_is_upper(rv_op_e op);   return op inside {I_LUI, I_AUIPC};  endfunction

function automatic bit rv_uses_rs1(rv_op_e op);
  return !(op inside {I_LUI, I_AUIPC, I_JAL, I_FENCE, I_ECALL, I_EBREAK, I_ILLEGAL});
endfunction

function automatic bit rv_uses_rs2(rv_op_e op);
  return rv_is_branch(op) || rv_is_store(op) || rv_is_alu_reg(op);
endfunction

function automatic bit rv_writes_rd(rv_op_e op);
  return !(rv_is_branch(op) || rv_is_store(op) || op inside {I_FENCE, I_ECALL, I_EBREAK, I_ILLEGAL});
endfunction

function automatic int unsigned rv_mem_size(rv_op_e op);
  case (op)
    I_LB, I_LBU, I_SB: return 1;
    I_LH, I_LHU, I_SH: return 2;
    default:           return 4;
  endcase
endfunction

function automatic bit [31:0] rv_size_mask(int unsigned size);
  case (size)
    1:       return 32'h0000_00ff;
    2:       return 32'h0000_ffff;
    default: return 32'hffff_ffff;
  endcase
endfunction

function automatic string rv_op_name(rv_op_e op);
  string s = op.name();
  return s.substr(2, s.len() - 1).tolower();
endfunction

function automatic bit [2:0] rv_funct3(rv_op_e op);
  case (op)
    I_BNE, I_LH, I_SH, I_SLLI, I_SLL:                 return 3'd1;
    I_LW, I_SW, I_SLTI, I_SLT:                        return 3'd2;
    I_SLTIU, I_SLTU:                                  return 3'd3;
    I_BLT, I_LBU, I_XORI, I_XOR:                      return 3'd4;
    I_BGE, I_LHU, I_SRLI, I_SRAI, I_SRL, I_SRA:       return 3'd5;
    I_BLTU, I_ORI, I_OR:                              return 3'd6;
    I_BGEU, I_ANDI, I_AND:                            return 3'd7;
    default:                                          return 3'd0;
  endcase
endfunction

function automatic rv_op_e rv_decode(bit [31:0] w);
  bit [2:0] f3 = w[14:12];
  bit [6:0] f7 = w[31:25];
  if (w[1:0] != 2'b11) return I_ILLEGAL;
  case (w[6:0])
    7'b0110111: return I_LUI;
    7'b0010111: return I_AUIPC;
    7'b1101111: return I_JAL;
    7'b1100111: if (f3 == 3'd0) return I_JALR;
    7'b1100011:
      case (f3)
        3'd0: return I_BEQ;
        3'd1: return I_BNE;
        3'd4: return I_BLT;
        3'd5: return I_BGE;
        3'd6: return I_BLTU;
        3'd7: return I_BGEU;
        default: ;
      endcase
    7'b0000011:
      case (f3)
        3'd0: return I_LB;
        3'd1: return I_LH;
        3'd2: return I_LW;
        3'd4: return I_LBU;
        3'd5: return I_LHU;
        default: ;
      endcase
    7'b0100011:
      case (f3)
        3'd0: return I_SB;
        3'd1: return I_SH;
        3'd2: return I_SW;
        default: ;
      endcase
    7'b0010011:
      case (f3)
        3'd0: return I_ADDI;
        3'd2: return I_SLTI;
        3'd3: return I_SLTIU;
        3'd4: return I_XORI;
        3'd6: return I_ORI;
        3'd7: return I_ANDI;
        3'd1: if (f7 == 7'h00) return I_SLLI;
        3'd5: begin
          if (f7 == 7'h00) return I_SRLI;
          if (f7 == 7'h20) return I_SRAI;
        end
        default: ;
      endcase
    7'b0110011:
      case ({f7, f3})
        {7'h00, 3'd0}: return I_ADD;
        {7'h20, 3'd0}: return I_SUB;
        {7'h00, 3'd1}: return I_SLL;
        {7'h00, 3'd2}: return I_SLT;
        {7'h00, 3'd3}: return I_SLTU;
        {7'h00, 3'd4}: return I_XOR;
        {7'h00, 3'd5}: return I_SRL;
        {7'h20, 3'd5}: return I_SRA;
        {7'h00, 3'd6}: return I_OR;
        {7'h00, 3'd7}: return I_AND;
        default: ;
      endcase
    7'b0001111: return I_FENCE;
    7'b1110011: begin
      if (w == 32'h0000_0073) return I_ECALL;
      if (w == 32'h0010_0073) return I_EBREAK;
    end
    default: ;
  endcase
  return I_ILLEGAL;
endfunction

// Sign-extended immediate (U-type: the full upper value; shifts: shamt).
function automatic bit [31:0] rv_imm(rv_op_e op, bit [31:0] w);
  if (rv_is_upper(op))  return {w[31:12], 12'b0};
  if (op == I_JAL)      return {{12{w[31]}}, w[19:12], w[20], w[30:21], 1'b0};
  if (rv_is_branch(op)) return {{20{w[31]}}, w[7], w[30:25], w[11:8], 1'b0};
  if (rv_is_store(op))  return {{21{w[31]}}, w[30:25], w[11:7]};
  if (op inside {I_SLLI, I_SRLI, I_SRAI}) return {27'b0, w[24:20]};
  return {{21{w[31]}}, w[30:20]};
endfunction

// Encode one instruction. imm is the byte offset for branches/jumps and the
// 20-bit upper value for LUI/AUIPC.
function automatic bit [31:0] rv_encode(rv_op_e op, bit [4:0] rd = 0, bit [4:0] rs1 = 0,
                                        bit [4:0] rs2 = 0, int imm = 0);
  bit [31:0] i  = imm;
  bit [2:0]  f3 = rv_funct3(op);
  if (op == I_LUI)      return {i[19:0], rd, 7'b0110111};
  if (op == I_AUIPC)    return {i[19:0], rd, 7'b0010111};
  if (op == I_JAL)      return {i[20], i[10:1], i[11], i[19:12], rd, 7'b1101111};
  if (op == I_JALR)     return {i[11:0], rs1, 3'b000, rd, 7'b1100111};
  if (rv_is_branch(op)) return {i[12], i[10:5], rs2, rs1, f3, i[4:1], i[11], 7'b1100011};
  if (rv_is_load(op))   return {i[11:0], rs1, f3, rd, 7'b0000011};
  if (rv_is_store(op))  return {i[11:5], rs2, rs1, f3, i[4:0], 7'b0100011};
  if (op inside {I_SLLI, I_SRLI, I_SRAI})
    return {(op == I_SRAI) ? 7'b0100000 : 7'b0000000, i[4:0], rs1, f3, rd, 7'b0010011};
  if (rv_is_alu_imm(op)) return {i[11:0], rs1, f3, rd, 7'b0010011};
  if (rv_is_alu_reg(op))
    return {(op inside {I_SUB, I_SRA}) ? 7'b0100000 : 7'b0000000, rs2, rs1, f3, rd, 7'b0110011};
  if (op == I_FENCE)    return 32'h0ff0_000f;
  if (op == I_ECALL)    return 32'h0000_0073;
  if (op == I_EBREAK)   return 32'h0010_0073;
  return 32'h0;
endfunction

function automatic bit [31:0] rv_alu(rv_op_e op, bit [31:0] a, bit [31:0] b);
  case (op)
    I_ADD,  I_ADDI:  return a + b;
    I_SUB:           return a - b;
    I_SLL,  I_SLLI:  return a << b[4:0];
    I_SLT,  I_SLTI:  return {31'b0, $signed(a) < $signed(b)};
    I_SLTU, I_SLTIU: return {31'b0, a < b};
    I_XOR,  I_XORI:  return a ^ b;
    I_SRL,  I_SRLI:  return a >> b[4:0];
    I_SRA,  I_SRAI:  return $unsigned($signed(a) >>> b[4:0]);
    I_OR,   I_ORI:   return a | b;
    I_AND,  I_ANDI:  return a & b;
    default:         return '0;
  endcase
endfunction

function automatic bit rv_branch_taken(rv_op_e op, bit [31:0] a, bit [31:0] b);
  case (op)
    I_BEQ:   return a == b;
    I_BNE:   return a != b;
    I_BLT:   return $signed(a) <  $signed(b);
    I_BGE:   return $signed(a) >= $signed(b);
    I_BLTU:  return a <  b;
    I_BGEU:  return a >= b;
    default: return 1'b0;
  endcase
endfunction

function automatic string rv_disasm(bit [31:0] w);
  rv_op_e    op  = rv_decode(w);
  string     n   = rv_op_name(op);
  bit [31:0] imm = rv_imm(op, w);
  int        rd  = w[11:7];
  int        rs1 = w[19:15];
  int        rs2 = w[24:20];
  if (op == I_ILLEGAL)       return $sformatf("illegal(%08h)", w);
  if (rv_is_upper(op))       return $sformatf("%s x%0d, 0x%0h", n, rd, imm[31:12]);
  if (op == I_JAL)           return $sformatf("%s x%0d, %0d", n, rd, $signed(imm));
  if (op == I_JALR || rv_is_load(op))
                             return $sformatf("%s x%0d, %0d(x%0d)", n, rd, $signed(imm), rs1);
  if (rv_is_store(op))       return $sformatf("%s x%0d, %0d(x%0d)", n, rs2, $signed(imm), rs1);
  if (rv_is_branch(op))      return $sformatf("%s x%0d, x%0d, %0d", n, rs1, rs2, $signed(imm));
  if (rv_is_alu_imm(op))     return $sformatf("%s x%0d, x%0d, %0d", n, rd, rs1, $signed(imm));
  if (rv_is_alu_reg(op))     return $sformatf("%s x%0d, x%0d, x%0d", n, rd, rs1, rs2);
  return n;
endfunction
