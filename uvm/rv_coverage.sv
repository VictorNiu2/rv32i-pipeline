// Functional coverage of retired instructions and pipeline behaviour.
//
// Covergroups are parsed but not collected by Verilator 5.052, so every bin
// is also counted by hand (the covergroups mirror the instr / branch / mem /
// raw groups for commercial simulators). Each run can dump its hit counts
// with +COV_FILE=<path>; scripts/cov_merge.py merges a regression.
//
// Model (127 bins):
//   instr      every RV32I instruction incl. FENCE/ECALL/EBREAK         40
//   branch     each branch x {taken, not_taken} (decided in EX)          12
//   branch_eq  each branch with both operands the same register           6
//   jump       {jal, jalr} x {rd0, link}                                  4
//   mem        each load/store x every naturally aligned byte offset     20
//              (misaligned offsets are illegal)
//   load_sign  {lb, lh} x {neg, pos} loaded value                         4
//   raw        producer {alu, load, link, upper} x {rs1, rs2} x          24
//              distance {1, 2, 3} retired instructions
//   x0         writes to x0 by {alu, load, link, upper}, and x0 read       6
//              1 or 2 retired instructions after such a write
//   pipe       forwarding EX/MEM and MEM/WB per operand, load-use        11
//              stall per operand, register-file bypass per operand,
//              redirect by {branch, jal, jalr}
//              illegal: forwarding the address of a load in MEM, a
//              load-use stall in the same cycle as a redirect
class rv_coverage extends uvm_component;

  `uvm_component_utils(rv_coverage)

  uvm_analysis_imp_commit #(rv_commit_item, rv_coverage) commit_imp;
  uvm_analysis_imp_pipe   #(rv_pipe_item,   rv_coverage) pipe_imp;

  // ---------------------------------------------------------------------------
  // Portable covergroups
  // ---------------------------------------------------------------------------
  protected rv_op_e      s_op;
  protected bit          s_taken;
  protected int unsigned s_off;
  protected int unsigned s_prod;
  protected bit          s_rs2;
  protected int unsigned s_dist;

  covergroup cg_instr;
    cp_op: coverpoint s_op { ignore_bins illegal = {I_ILLEGAL}; }
  endgroup

  covergroup cg_branch;
    cp_op:    coverpoint s_op { bins br[] = {I_BEQ, I_BNE, I_BLT, I_BGE, I_BLTU, I_BGEU}; }
    cp_taken: coverpoint s_taken;
    x_dir:    cross cp_op, cp_taken;
  endgroup

  covergroup cg_mem;
    cp_op:  coverpoint s_op { bins ls[] = {I_LB, I_LH, I_LW, I_LBU, I_LHU, I_SB, I_SH, I_SW}; }
    cp_off: coverpoint s_off { bins off[] = {[0:3]}; }
    x_off:  cross cp_op, cp_off {
      illegal_bins half_odd = binsof(cp_op) intersect {I_LH, I_LHU, I_SH} &&
                              binsof(cp_off) intersect {1, 3};
      illegal_bins word_off = binsof(cp_op) intersect {I_LW, I_SW} &&
                              binsof(cp_off) intersect {[1:3]};
    }
  endgroup

  covergroup cg_raw;
    cp_prod:    coverpoint s_prod { bins alu = {0}; bins load = {1}; bins link = {2}; bins upper = {3}; }
    cp_operand: coverpoint s_rs2  { bins rs1 = {0}; bins rs2 = {1}; }
    cp_dist:    coverpoint s_dist { bins d[] = {[1:3]}; }
    x_raw:      cross cp_prod, cp_operand, cp_dist;
  endgroup

  // ---------------------------------------------------------------------------
  // Hand-counted mirror. A bin name is "<group>:<value>".
  // ---------------------------------------------------------------------------
  protected string       bin_names[$];
  protected bit          is_bin[string];
  protected int unsigned hits[string];
  protected int unsigned illegal_hits[string];

  // RAW tracking over the retired stream
  protected int unsigned n_retired;
  protected int unsigned last_writer_idx[32];
  protected int unsigned last_writer_cls[32];
  protected bit          has_writer[32];
  protected int unsigned last_x0_write;   // 0 = none yet

  localparam string PROD[4] = '{"alu", "load", "link", "upper"};

  function new(string name, uvm_component parent);
    super.new(name, parent);
    cg_instr  = new();
    cg_branch = new();
    cg_mem    = new();
    cg_raw    = new();
    define_bins();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    commit_imp = new("commit_imp", this);
    pipe_imp   = new("pipe_imp", this);
  endfunction

  protected function void define_bins();
    string ops_b[6] = '{"beq", "bne", "blt", "bge", "bltu", "bgeu"};
    string pipe[11] = '{"fwd_rs1_exmem", "fwd_rs1_memwb", "fwd_rs2_exmem", "fwd_rs2_memwb",
                        "load_use_rs1", "load_use_rs2", "rf_bypass_rs1", "rf_bypass_rs2",
                        "redirect_branch", "redirect_jal", "redirect_jalr"};

    for (int op = I_LUI; op < I_ILLEGAL; op++) add_bin({"instr:", rv_op_name(rv_op_e'(op))});
    foreach (ops_b[i]) begin
      add_bin({"branch:", ops_b[i], ".taken"});
      add_bin({"branch:", ops_b[i], ".not_taken"});
    end
    foreach (ops_b[i]) add_bin({"branch_eq:", ops_b[i]});
    add_bin("jump:jal.rd0");  add_bin("jump:jal.link");
    add_bin("jump:jalr.rd0"); add_bin("jump:jalr.link");
    for (int op = I_LB; op <= I_SW; op++) begin
      int unsigned size = rv_mem_size(rv_op_e'(op));
      for (int off = 0; off < 4; off += size)
        add_bin($sformatf("mem:%s.off%0d", rv_op_name(rv_op_e'(op)), off));
    end
    add_bin("load_sign:lb.neg"); add_bin("load_sign:lb.pos");
    add_bin("load_sign:lh.neg"); add_bin("load_sign:lh.pos");
    foreach (PROD[p])
      for (int rs = 1; rs <= 2; rs++)
        for (int d = 1; d <= 3; d++)
          add_bin($sformatf("raw:%s.rs%0d.d%0d", PROD[p], rs, d));
    foreach (PROD[p]) add_bin({"x0:", PROD[p]});
    add_bin("x0:raw.d1"); add_bin("x0:raw.d2");
    foreach (pipe[i]) add_bin({"pipe:", pipe[i]});
  endfunction

  protected function void add_bin(string name);
    bin_names.push_back(name);
    is_bin[name] = 1;
  endfunction

  protected function void hit(string name, string ctx);
    if (is_bin.exists(name)) begin
      hits[name]++;
    end else begin
      illegal_hits[name]++;
      `uvm_error("COV_ILLEGAL", $sformatf("illegal bin %s hit by %s", name, ctx))
    end
  endfunction

  protected function int unsigned producer_class(rv_op_e op);
    if (rv_is_load(op))  return 1;
    if (rv_is_jump(op))  return 2;
    if (rv_is_upper(op)) return 3;
    return 0;
  endfunction

  // ---------------------------------------------------------------------------
  // Retired instructions
  // ---------------------------------------------------------------------------
  function void write_commit(rv_commit_item t);
    rv_op_e   op  = rv_decode(t.instr);
    bit [4:0] rd  = t.instr[11:7];
    bit [4:0] rs[2];
    bit       uses[2];
    string    ctx = t.convert2string();

    rs[0]   = t.instr[19:15];
    rs[1]   = t.instr[24:20];
    uses[0] = rv_uses_rs1(op);
    uses[1] = rv_uses_rs2(op);
    n_retired++;

    hit({"instr:", rv_op_name(op)}, ctx);
    s_op = op;
    cg_instr.sample();

    if (rv_is_load(op) || rv_is_store(op)) begin
      s_off = t.mem_addr[1:0];
      hit($sformatf("mem:%s.off%0d", rv_op_name(op), s_off), ctx);
      cg_mem.sample();
    end

    if ((op == I_LB || op == I_LH) && t.rd_we)
      hit({"load_sign:", rv_op_name(op), t.rd_data[31] ? ".neg" : ".pos"}, ctx);

    if (rv_is_jump(op))
      hit({"jump:", rv_op_name(op), rd == 0 ? ".rd0" : ".link"}, ctx);

    if (rv_is_branch(op) && rs[0] == rs[1])
      hit({"branch_eq:", rv_op_name(op)}, ctx);

    // x0 read shortly after an (ignored) x0 write
    for (int i = 0; i < 2; i++)
      if (uses[i] && rs[i] == 0 && last_x0_write != 0 && n_retired - last_x0_write <= 2) begin
        hit($sformatf("x0:raw.d%0d", n_retired - last_x0_write), ctx);
        break;
      end
    if (rv_writes_rd(op) && rd == 0) begin
      hit({"x0:", PROD[producer_class(op)]}, ctx);
      last_x0_write = n_retired;
    end

    for (int i = 0; i < 2; i++) begin
      if (uses[i] && rs[i] != 0 && has_writer[rs[i]]) begin
        int unsigned d = n_retired - last_writer_idx[rs[i]];
        if (d <= 3) begin
          hit($sformatf("raw:%s.rs%0d.d%0d", PROD[last_writer_cls[rs[i]]], i + 1, d), ctx);
          s_prod = last_writer_cls[rs[i]];
          s_rs2  = (i == 1);
          s_dist = d;
          cg_raw.sample();
        end
      end
    end

    if (t.rd_we) begin
      has_writer[rd]      = 1'b1;
      last_writer_idx[rd] = n_retired;
      last_writer_cls[rd] = producer_class(op);
    end
  endfunction

  // ---------------------------------------------------------------------------
  // Pipeline events (one sample per cycle)
  // ---------------------------------------------------------------------------
  function void write_pipe(rv_pipe_item p);
    rv_op_e   id_op  = rv_decode(p.id_instr);
    rv_op_e   ex_op  = rv_decode(p.ex_instr);
    rv_op_e   mem_op = rv_decode(p.mem_instr);
    bit [4:0] ex_rd  = p.ex_instr[11:7];
    bit [4:0] id_rs1 = p.id_instr[19:15];
    bit [4:0] id_rs2 = p.id_instr[24:20];
    string    ctx    = $sformatf("EX %s / MEM %s", rv_disasm(p.ex_instr), rv_disasm(p.mem_instr));

    if (p.ex_valid) begin
      if (rv_is_branch(ex_op)) begin
        hit({"branch:", rv_op_name(ex_op), p.redirect ? ".taken" : ".not_taken"}, ctx);
        s_op    = ex_op;
        s_taken = p.redirect;
        cg_branch.sample();
      end
      if (p.redirect)
        hit(rv_is_branch(ex_op) ? "pipe:redirect_branch" : {"pipe:redirect_", rv_op_name(ex_op)}, ctx);

      if (rv_uses_rs1(ex_op) && p.fwd_a != 0)
        hit(fwd_bin(1, p.fwd_a, p.mem_valid && rv_is_load(mem_op)), ctx);
      if (rv_uses_rs2(ex_op) && p.fwd_b != 0)
        hit(fwd_bin(2, p.fwd_b, p.mem_valid && rv_is_load(mem_op)), ctx);
    end

    if (p.load_use) begin
      if (p.redirect) hit("pipe:stall_and_redirect", ctx);
      if (rv_uses_rs1(id_op) && id_rs1 == ex_rd) hit("pipe:load_use_rs1", ctx);
      if (rv_uses_rs2(id_op) && id_rs2 == ex_rd) hit("pipe:load_use_rs2", ctx);
    end

    if (p.id_valid && !p.redirect && p.rf_we && p.rf_waddr != 0) begin
      if (rv_uses_rs1(id_op) && id_rs1 == p.rf_waddr) hit("pipe:rf_bypass_rs1", ctx);
      if (rv_uses_rs2(id_op) && id_rs2 == p.rf_waddr) hit("pipe:rf_bypass_rs2", ctx);
    end
  endfunction

  // fwd: 1 = EX/MEM, 2 = MEM/WB (rv_pkg::fwd_sel_e)
  protected function string fwd_bin(int rs, bit [1:0] fwd, bit mem_is_load);
    if (fwd == 2'd1 && mem_is_load) return "pipe:fwd_from_load_in_mem";
    return $sformatf("pipe:fwd_rs%0d_%s", rs, fwd == 2'd1 ? "exmem" : "memwb");
  endfunction

  // ---------------------------------------------------------------------------
  // Report
  // ---------------------------------------------------------------------------
  protected function int unsigned count(string name);
    return hits.exists(name) ? hits[name] : 0;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    int    covered = 0;
    string missing = "";
    string fname;

    foreach (bin_names[i]) begin
      if (count(bin_names[i]) > 0) covered++;
      else missing = {missing, " ", bin_names[i]};
    end
    `uvm_info("COV", $sformatf("functional coverage: %0d/%0d bins (%0.1f%%)", covered,
              bin_names.size(), 100.0 * covered / bin_names.size()), UVM_NONE)
    if (missing != "")
      `uvm_info("COV", {"uncovered bins:", missing}, UVM_MEDIUM)
`ifndef VERILATOR
    `uvm_info("COV", $sformatf("covergroups: instr %0.1f%% branch %0.1f%% mem %0.1f%% raw %0.1f%%",
              cg_instr.get_coverage(), cg_branch.get_coverage(), cg_mem.get_coverage(),
              cg_raw.get_coverage()), UVM_NONE)
`endif

    if ($value$plusargs("COV_FILE=%s", fname)) begin
      int fd = $fopen(fname, "w");
      if (fd == 0) begin
        `uvm_error("COV", {"cannot open coverage file ", fname})
        return;
      end
      foreach (bin_names[i]) $fdisplay(fd, "bin %s %0d", bin_names[i], count(bin_names[i]));
      foreach (illegal_hits[n]) $fdisplay(fd, "illegal %s %0d", n, illegal_hits[n]);
      $fclose(fd);
    end
  endfunction

endclass
