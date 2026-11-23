// SystemVerilog instruction-set reference model. Written alongside the RTL,
// so it shares the RTL author's reading of the spec; rv_spike_ref is the
// independent check. Keeps its own copy of data memory.
class rv_iss extends rv_ref_model;

  `uvm_object_utils(rv_iss)

  bit [31:0]   x[32];
  bit [31:0]   pc;
  rv_mem_model dmem;       // private copy of data memory

  function new(string name = "rv_iss");
    super.new(name);
    dmem = rv_mem_model::type_id::create("iss_dmem");
    dmem.configure(DMEM_WORDS);
    reset();
  endfunction

  function void reset();
    foreach (x[i]) x[i] = '0;
    pc     = RESET_PC;
    halted = 1'b0;
    dmem.clear();
  endfunction

  protected function bit data_ok(bit [31:0] addr, int unsigned size);
    if (addr % size != 0) begin
      error = $sformatf("misaligned %0d-byte access to %08h at pc %08h", size, addr, pc);
      return 0;
    end
    if (addr < DMEM_BASE || addr + size > DMEM_BASE + 4 * DMEM_WORDS) begin
      error = $sformatf("data access to %08h outside RAM at pc %08h", addr, pc);
      return 0;
    end
    return 1;
  endfunction

  virtual function string tag();
    return "ISS";
  endfunction

  virtual function bit [31:0] get_reg(int unsigned r);
    return x[r];
  endfunction

  virtual function rv_commit_item step();
    rv_commit_item t   = rv_commit_item::type_id::create("expected");
    bit [31:0]     w   = imem.read(pc);
    rv_op_e        op  = rv_decode(w);
    bit [4:0]      rd  = w[11:7];
    bit [31:0]     a   = x[w[19:15]];
    bit [31:0]     b   = x[w[24:20]];
    bit [31:0]     imm = rv_imm(op, w);
    bit [31:0]     npc = pc + 32'd4;
    bit [31:0]     res = '0;
    bit [31:0]     addr;
    int unsigned   size;

    error     = "";
    acc_valid = 1'b0;
    t.pc      = pc;
    t.instr   = w;

    if (rv_is_branch(op)) begin
      if (rv_branch_taken(op, a, b)) npc = pc + imm;
    end else if (op == I_LUI) begin
      res = imm;
    end else if (op == I_AUIPC) begin
      res = pc + imm;
    end else if (op == I_JAL) begin
      res = pc + 32'd4;
      npc = pc + imm;
    end else if (op == I_JALR) begin
      res = pc + 32'd4;
      npc = (a + imm) & ~32'd1;
    end else if (rv_is_load(op)) begin
      size = rv_mem_size(op);
      addr = a + imm;
      t.mem_addr = addr;
      if (data_ok(addr, size)) begin
        bit [31:0] word = dmem.read(addr) >> (8 * addr[1:0]);
        case (op)
          I_LB:    res = {{24{word[7]}}, word[7:0]};
          I_LBU:   res = {24'b0, word[7:0]};
          I_LH:    res = {{16{word[15]}}, word[15:0]};
          I_LHU:   res = {16'b0, word[15:0]};
          default: res = word;
        endcase
        set_load_access(addr);
      end
    end else if (rv_is_store(op)) begin
      size = rv_mem_size(op);
      addr = a + imm;
      if (data_ok(addr, size)) begin
        set_store_access(addr, size, b);
        dmem.write(addr, acc_wdata, acc_be);
      end
      t.mem_we   = 1'b1;
      t.mem_addr = addr;
      t.mem_size = size;
      t.mem_data = b & rv_size_mask(size);
    end else if (op == I_ECALL || op == I_EBREAK) begin
      halted = 1'b1;
    end else if (op == I_ILLEGAL) begin
      error  = $sformatf("illegal instruction %08h at pc %08h", w, pc);
      halted = 1'b1;
    end else if (op != I_FENCE) begin
      res = rv_alu(op, a, rv_is_alu_imm(op) ? imm : b);
    end

    if (rv_writes_rd(op) && rd != 5'd0) begin
      t.rd_we   = 1'b1;
      t.rd      = rd;
      t.rd_data = res;
      x[rd]     = res;
    end
    pc = npc;
    return t;
  endfunction

endclass
