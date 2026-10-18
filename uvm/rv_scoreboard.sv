// Lock-step comparison against the reference model.
//
// Every retired instruction steps the ISS once; PC, encoding, register write
// and store must match exactly. Independently, every retired load/store must
// match the oldest unclaimed data-bus access (address, byte enables, enabled
// write lanes), and no bus access may be left over at the end. That second
// check catches wrong-path stores that reach memory even when the commit
// stream looks right.
class rv_scoreboard extends uvm_scoreboard;

  `uvm_component_utils(rv_scoreboard)

  uvm_analysis_imp_commit #(rv_commit_item, rv_scoreboard) commit_imp;
  uvm_analysis_imp_dmem   #(rv_dmem_item,   rv_scoreboard) dmem_imp;

  rv_iss iss;

  protected rv_dmem_item bus_q[$];
  int unsigned           num_retired;
  int unsigned           num_bus_checked;
  int unsigned           num_mismatches;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    commit_imp = new("commit_imp", this);
    dmem_imp   = new("dmem_imp", this);
    iss        = rv_iss::type_id::create("iss");
  endfunction

  function void write_dmem(rv_dmem_item t);
    bus_q.push_back(t);
  endfunction

  function void write_commit(rv_commit_item t);
    rv_commit_item exp;

    if (iss.halted) begin
      `uvm_error("SCB", {"retired after the program halted: ", t.convert2string()})
      return;
    end

    exp = iss.step();
    num_retired++;
    if (iss.error != "") `uvm_error("ISS", iss.error)

    if (!same(t, exp)) begin
      num_mismatches++;
      `uvm_error("SCB", $sformatf("mismatch at retired instruction #%0d\n  expected: %s\n  actual  : %s",
                                  num_retired - 1, exp.convert2string(), t.convert2string()))
    end else begin
      `uvm_info("SCB", t.convert2string(), UVM_HIGH)
    end

    check_bus(t);
  endfunction

  protected function bit same(rv_commit_item a, rv_commit_item e);
    if (a.pc != e.pc || a.instr != e.instr) return 0;
    if (a.rd_we != e.rd_we || a.mem_we != e.mem_we) return 0;
    if (a.rd_we && (a.rd != e.rd || a.rd_data != e.rd_data)) return 0;
    if (a.mem_we && (a.mem_addr != e.mem_addr || a.mem_size != e.mem_size ||
                     a.mem_data != e.mem_data)) return 0;
    return 1;
  endfunction

  protected function void check_bus(rv_commit_item t);
    rv_dmem_item b;
    bit [31:0]   lanes;

    if (!iss.acc_valid) return;
    if (bus_q.size() == 0) begin
      num_mismatches++;
      `uvm_error("SCB_BUS", {"load/store retired without a data-memory access: ", t.convert2string()})
      return;
    end

    b = bus_q.pop_front();
    for (int i = 0; i < 4; i++) lanes[8*i +: 8] = {8{iss.acc_be[i]}};

    if (b.we != iss.acc_we || b.addr != iss.acc_addr ||
        (iss.acc_we && (b.be != iss.acc_be || (b.wdata & lanes) != (iss.acc_wdata & lanes)))) begin
      num_mismatches++;
      `uvm_error("SCB_BUS", $sformatf("bus access mismatch for %s\n  expected: %s addr=%08h be=%b wdata=%08h\n  actual  : %s",
                 t.convert2string(), iss.acc_we ? "WR" : "RD", iss.acc_addr, iss.acc_be,
                 iss.acc_wdata, b.convert2string()))
    end else begin
      num_bus_checked++;
    end
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (num_retired == 0)
      `uvm_error("SCB", "no instructions retired")
    else if (!iss.halted)
      `uvm_error("SCB", $sformatf("reference model did not reach ECALL/EBREAK (next pc %08h)", iss.pc))
    foreach (bus_q[i])
      `uvm_error("SCB_BUS", {"data-memory access by an instruction that never retired: ",
                             bus_q[i].convert2string()})
  endfunction

  virtual function void report_phase(uvm_phase phase);
    `uvm_info("SCB", $sformatf("retired %0d instructions, %0d bus accesses checked, %0d mismatches",
                               num_retired, num_bus_checked, num_mismatches), UVM_NONE)
  endfunction

endclass
