// -----------------------------------------------------------------------------
// rv_pkg.sv - shared types and constants for the 5-stage RV32I pipeline
// -----------------------------------------------------------------------------
package rv_pkg;

  // ---------------------------------------------------------------------------
  // Base opcodes (instr[6:0])
  // ---------------------------------------------------------------------------
  localparam logic [6:0] OPC_LUI    = 7'b0110111;
  localparam logic [6:0] OPC_AUIPC  = 7'b0010111;
  localparam logic [6:0] OPC_JAL    = 7'b1101111;
  localparam logic [6:0] OPC_JALR   = 7'b1100111;
  localparam logic [6:0] OPC_BRANCH = 7'b1100011;
  localparam logic [6:0] OPC_LOAD   = 7'b0000011;
  localparam logic [6:0] OPC_STORE  = 7'b0100011;
  localparam logic [6:0] OPC_IMM    = 7'b0010011;
  localparam logic [6:0] OPC_REG    = 7'b0110011;
  localparam logic [6:0] OPC_FENCE  = 7'b0001111;
  localparam logic [6:0] OPC_SYSTEM = 7'b1110011;

  localparam logic [31:0] INSTR_NOP    = 32'h0000_0013;  // addi x0, x0, 0
  localparam logic [31:0] INSTR_ECALL  = 32'h0000_0073;
  localparam logic [31:0] INSTR_EBREAK = 32'h0010_0073;

  // Load/store funct3 encodings
  localparam logic [2:0] F3_B  = 3'b000;
  localparam logic [2:0] F3_H  = 3'b001;
  localparam logic [2:0] F3_W  = 3'b010;
  localparam logic [2:0] F3_BU = 3'b100;
  localparam logic [2:0] F3_HU = 3'b101;

  // Branch funct3 encodings
  localparam logic [2:0] F3_BEQ  = 3'b000;
  localparam logic [2:0] F3_BNE  = 3'b001;
  localparam logic [2:0] F3_BLT  = 3'b100;
  localparam logic [2:0] F3_BGE  = 3'b101;
  localparam logic [2:0] F3_BLTU = 3'b110;
  localparam logic [2:0] F3_BGEU = 3'b111;

  // ---------------------------------------------------------------------------
  // Datapath control encodings
  // ---------------------------------------------------------------------------
  typedef enum logic [3:0] {
    ALU_ADD,
    ALU_SUB,
    ALU_SLL,
    ALU_SLT,
    ALU_SLTU,
    ALU_XOR,
    ALU_SRL,
    ALU_SRA,
    ALU_OR,
    ALU_AND
  } alu_op_e;

  typedef enum logic [1:0] {
    OPA_RS1,
    OPA_PC,
    OPA_ZERO
  } opa_sel_e;

  typedef enum logic {
    OPB_RS2,
    OPB_IMM
  } opb_sel_e;

  typedef enum logic [1:0] {
    FWD_NONE,   // use value read from the register file in ID
    FWD_EXMEM,  // forward result of the instruction now in MEM
    FWD_MEMWB   // forward result of the instruction now in WB
  } fwd_sel_e;

  // Control word produced by the decoder and carried down the pipeline.
  // An all-zero ctrl_t is a bubble: it writes nothing and redirects nothing.
  typedef struct packed {
    logic     reg_write;
    logic     mem_read;
    logic     mem_write;
    logic     branch;
    logic     jal;
    logic     jalr;
    logic     halt;      // ECALL / EBREAK: stop the core when it retires
    logic     illegal;   // unsupported encoding: also stops the core
    alu_op_e  alu_op;
    opa_sel_e opa_sel;
    opb_sel_e opb_sel;
  } ctrl_t;

  // ---------------------------------------------------------------------------
  // Pipeline registers
  // ---------------------------------------------------------------------------
  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] instr;
  } if_id_t;

  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] instr;
    ctrl_t       ctrl;
    logic [2:0]  funct3;
    logic [4:0]  rs1;
    logic [4:0]  rs2;
    logic [4:0]  rd;
    logic [31:0] rs1_data;
    logic [31:0] rs2_data;
    logic [31:0] imm;
  } id_ex_t;

  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] instr;
    ctrl_t       ctrl;
    logic [2:0]  funct3;
    logic [4:0]  rd;
    logic [31:0] result;      // ALU result, PC+4 for jumps, address for ld/st
    logic [31:0] store_data;  // forwarded rs2
  } ex_mem_t;

  typedef struct packed {
    logic        valid;
    logic [31:0] pc;
    logic [31:0] instr;
    ctrl_t       ctrl;
    logic [2:0]  funct3;
    logic [4:0]  rd;
    logic [31:0] result;
    logic [31:0] load_data;   // already aligned and sign/zero extended
    logic [31:0] store_data;  // kept only for the retirement trace
  } mem_wb_t;

endpackage
