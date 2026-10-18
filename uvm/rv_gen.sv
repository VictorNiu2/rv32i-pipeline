// Constrained-random program generation (the stimulus for a CPU is its program).
//
//   rv_gen_cfg      knobs: body length, register pool, instruction-kind weights
//   rv_instr        one randomized instruction (op, registers, immediate, ...)
//   rv_program_gen  lays instructions out into a runnable image
//
// Program shape:
//   prologue  s0 = data base, pool registers = random values, data window seeded
//   loop:     <num_instr random instructions>      (repeated 1..max_iters times)
//             addi t6, t6, -1 ; bnez t6, loop
//             ecall | ebreak
// Branches and jumps only go forward and stay inside the loop body, so every
// program terminates. Small register pools make back-to-back dependencies
// (forwarding, load-use) very frequent.

typedef enum int {
  K_ALU_R, K_ALU_I, K_SHIFT, K_LOAD, K_STORE, K_BRANCH, K_UPPER, K_JAL, K_JALR, K_FENCE
} rv_kind_e;

localparam int RV_NUM_KINDS = 10;
localparam bit [4:0] REG_BASE = 5'd8;    // s0: data pointer, never randomized
localparam bit [4:0] REG_LOOP = 5'd31;   // t6: loop counter, never randomized

class rv_gen_cfg extends uvm_object;

  `uvm_object_utils(rv_gen_cfg)

  int unsigned num_instr  = 200;  // instructions in the loop body
  int unsigned max_iters  = 3;
  int unsigned mem_window = 64;   // bytes of data memory the program touches
  int unsigned x0_pct     = 4;    // chance a register operand is x0
  int unsigned corner_pct = 15;   // chance an ALU immediate is a corner value
  int unsigned ebreak_pct = 20;   // chance the program ends with EBREAK
  int unsigned same_pct   = 25;   // chance a branch compares a register with itself
  bit [4:0]    pool[$];
  int unsigned weight[RV_NUM_KINDS];

  function new(string name = "rv_gen_cfg");
    super.new(name);
    pool = '{5'd1, 5'd5, 5'd6, 5'd7, 5'd10, 5'd11, 5'd12, 5'd13};
    //         R   I  SH  LD  ST  BR   U JAL JALR FENCE
    weight = '{22, 16,  8, 16, 12, 12,  5,  5,  4,  1};
  endfunction

  virtual function string convert2string();
    string s = $sformatf("num_instr=%0d max_iters=%0d window=%0dB pool={", num_instr,
                         max_iters, mem_window);
    foreach (pool[i]) s = {s, $sformatf("%sx%0d", i ? "," : "", pool[i])};
    s = {s, "} weights="};
    foreach (weight[k]) s = {s, $sformatf("%s:%0d ", rv_kind_e'(k), weight[k])};
    return s;
  endfunction

endclass


class rv_instr extends uvm_object;

  `uvm_object_utils(rv_instr)

  // State set by the generator before randomize()
  rv_kind_e    kind;
  int unsigned pool_n;
  int unsigned window;
  int unsigned corner_pct;

  rand rv_op_e      op;
  rand int unsigned rd_sel;
  rand int unsigned rs1_sel;
  rand int unsigned rs2_sel;
  rand int          imm;
  rand int unsigned skip;      // branch/jump distance in instructions (0 = next)
  rand int unsigned mem_off;   // byte offset from s0

  constraint c_regs { rd_sel < pool_n; rs1_sel < pool_n; rs2_sel < pool_n; }
  constraint c_skip { skip <= 3; }
  constraint c_mem  { mem_off < window; }

  // Written as constraint if/else: Verilator 5.052 mis-solves the
  // equivalent chain of `kind == K -> ...` implications.
  constraint c_op {
    if (kind == K_ALU_R)       op inside {I_ADD, I_SUB, I_SLL, I_SLT, I_SLTU, I_XOR, I_SRL, I_SRA, I_OR, I_AND};
    else if (kind == K_ALU_I)  op inside {I_ADDI, I_SLTI, I_SLTIU, I_XORI, I_ORI, I_ANDI};
    else if (kind == K_SHIFT)  op inside {I_SLLI, I_SRLI, I_SRAI};
    else if (kind == K_LOAD)   op inside {I_LB, I_LH, I_LW, I_LBU, I_LHU};
    else if (kind == K_STORE)  op inside {I_SB, I_SH, I_SW};
    else if (kind == K_BRANCH) op inside {I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU};
    else if (kind == K_UPPER)  op inside {I_LUI, I_AUIPC};
    else if (kind == K_JAL)    op == I_JAL;
    else if (kind == K_JALR)   op == I_JALR;
    else                       op == I_FENCE;
  }

  constraint c_imm {
    if (kind == K_ALU_I)      imm inside {[-2048:2047]};
    else if (kind == K_SHIFT) imm inside {[0:31]};
    else if (kind == K_UPPER) imm inside {[0:1048575]};
    else                      imm == 0;
  }

  function new(string name = "rv_instr");
    super.new(name);
  endfunction

  // Alignment and corner immediates are applied here rather than with
  // dist/modulo constraints, which Verilator 5.052 solves unreliably.
  function void post_randomize();
    int unsigned size = rv_mem_size(op);
    int          corners[5] = '{-2048, -1, 0, 1, 2047};
    mem_off = mem_off & ~(size - 1);
    if (kind == K_ALU_I && $urandom_range(99) < corner_pct) imm = corners[$urandom_range(4)];
  endfunction

endclass


class rv_program_gen extends uvm_object;

  `uvm_object_utils(rv_program_gen)

  typedef struct {
    rv_op_e      op;
    bit [4:0]    rd;
    bit [4:0]    rs1;
    bit [4:0]    rs2;
    int          imm;
    int unsigned skip;        // for branches / JAL
    bit          pair_jalr;   // second half of an auipc/jalr pair: never a target
  } slot_t;

  rv_gen_cfg   cfg;
  bit [31:0]   image[$];
  int unsigned iters;

  protected slot_t body[$];

  function new(string name = "rv_program_gen");
    super.new(name);
  endfunction

  function void build();
    int unsigned loop_top, n;

    image.delete();
    body.delete();
    iters = $urandom_range(cfg.max_iters, 1);

    // Prologue
    emit_li(REG_BASE, DMEM_BASE);
    foreach (cfg.pool[i]) emit_li(cfg.pool[i], $urandom());
    for (int off = 0; off < cfg.mem_window; off += 4)
      image.push_back(rv_encode(I_SW, 0, REG_BASE, pick_reg(), off));
    emit_li(REG_LOOP, iters);

    // Body
    loop_top = image.size();
    for (int k = 0; k < cfg.num_instr; k++) add_random();

    // Layout: resolve forward targets, never landing between auipc and jalr
    n = body.size();
    foreach (body[i]) begin
      slot_t s = body[i];
      if (rv_is_branch(s.op) || s.op == I_JAL) begin
        int unsigned tgt = i + 1 + s.skip;
        while (tgt < n && body[tgt].pair_jalr) tgt++;
        if (tgt > n) tgt = n;       // n = the loop-counter decrement
        s.imm = 4 * (tgt - i);
      end
      image.push_back(rv_encode(s.op, s.rd, s.rs1, s.rs2, s.imm));
    end

    // Loop tail and halt
    image.push_back(rv_encode(I_ADDI, REG_LOOP, REG_LOOP, 0, -1));
    image.push_back(rv_encode(I_BNE, 0, REG_LOOP, 0, 4 * (int'(loop_top) - int'(image.size()))));
    image.push_back(rv_encode(($urandom_range(99) < cfg.ebreak_pct) ? I_EBREAK : I_ECALL));
  endfunction

  protected function void add_random();
    rv_instr  r = rv_instr::type_id::create("r");
    rv_kind_e k = pick_kind();
    slot_t    s;

    r.kind   = k;
    r.pool_n = cfg.pool.size();
    r.window = cfg.mem_window;
    r.corner_pct = cfg.corner_pct;
    if (!r.randomize()) `uvm_fatal("GEN", $sformatf("randomize failed for kind %s", k.name()))

    s = '{op: r.op, rd: reg_of(r.rd_sel), rs1: reg_of(r.rs1_sel), rs2: reg_of(r.rs2_sel),
          imm: r.imm, skip: r.skip, pair_jalr: 1'b0};

    case (k)
      K_LOAD: begin
        s.rs1 = REG_BASE;
        s.imm = r.mem_off;
      end
      K_STORE: begin
        s.rs1 = REG_BASE;
        s.imm = r.mem_off;
      end
      K_JALR: begin
        // auipc t, 0 ; jalr rd, (8 + 4*skip)(t) ; <skip never-executed fillers>
        bit [4:0]    t    = cfg.pool[$urandom_range(cfg.pool.size() - 1)];
        int unsigned fill = r.skip % 3;
        body.push_back('{op: I_AUIPC, rd: t, rs1: 0, rs2: 0, imm: 0, skip: 0, pair_jalr: 1'b0});
        body.push_back('{op: I_JALR, rd: s.rd, rs1: t, rs2: 0, imm: 8 + 4 * fill, skip: 0,
                         pair_jalr: 1'b1});
        repeat (fill)
          body.push_back('{op: I_ADD, rd: pick_reg(), rs1: pick_reg(), rs2: pick_reg(), imm: 0,
                           skip: 0, pair_jalr: 1'b0});
        return;
      end
      K_BRANCH: begin
        // Equal operands are the boundary case for every condition
        // (BGE vs BGT, BLTU vs BLEU, ...); random values almost never hit it.
        if ($urandom_range(99) < cfg.same_pct) s.rs2 = s.rs1;
      end
      default: ;
    endcase
    body.push_back(s);
  endfunction

  protected function rv_kind_e pick_kind();
    int unsigned total = 0;
    int unsigned r;
    foreach (cfg.weight[k]) total += cfg.weight[k];
    r = $urandom_range(total - 1);
    foreach (cfg.weight[k]) begin
      if (r < cfg.weight[k]) return rv_kind_e'(k);
      r -= cfg.weight[k];
    end
    return K_ALU_R;
  endfunction

  protected function bit [4:0] reg_of(int unsigned sel);
    if ($urandom_range(99) < cfg.x0_pct) return 5'd0;
    return cfg.pool[sel];
  endfunction

  protected function bit [4:0] pick_reg();
    return reg_of($urandom_range(cfg.pool.size() - 1));
  endfunction

  // li rd, value  ->  lui + addi (or just one of them)
  protected function void emit_li(bit [4:0] rd, bit [31:0] value);
    bit [31:0] lo = {{20{value[11]}}, value[11:0]};
    bit [31:0] hi = (value - lo) >> 12;
    if (hi != 0) image.push_back(rv_encode(I_LUI, rd, 0, 0, hi));
    if (hi == 0 || lo != 0) image.push_back(rv_encode(I_ADDI, rd, hi != 0 ? rd : 5'd0, 0, lo));
  endfunction

  function string listing();
    string s = "";
    foreach (image[i]) s = {s, $sformatf("\n  %08h: %08h  %s", 4 * i, image[i], rv_disasm(image[i]))};
    return s;
  endfunction

endclass
