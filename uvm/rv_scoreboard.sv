// Lock-step comparison against one or more reference models.
//
// Every retired instruction steps each model once; PC, encoding, register
// write and store must match exactly. Independently, every retired load/store
// must match the oldest unclaimed data-bus access (address, byte enables,
// enabled write lanes), and no bus access may be left over at the end. That
// second check catches wrong-path stores that reach memory even when the
// commit stream looks right.
//
// Models: +REF=both (default when built with Spike), +REF=iss, +REF=spike.
// Report IDs carry the model: SCB_ISS / SCB_SPIKE for retirement mismatches,
// BUS_ISS / BUS_SPIKE for bus mismatches, SCB for DUT-side problems.
class rv_scoreboard extends uvm_scoreboard;

  `uvm_component_utils(rv_scoreboard)

  uvm_analysis_imp_commit #(rv_commit_item, rv_scoreboard) commit_imp;
  uvm_analysis_imp_dmem   #(rv_dmem_item,   rv_scoreboard) dmem_imp;

  rv_iss       iss;        // always built; compared unless +REF=spike
  rv_ref_model refs[$];    // the models compared against the DUT

  protected rv_dmem_item bus_q[$];
  int unsigned           num_retired;
  int unsigned           num_bus_checked;
  int unsigned           num_mismatches;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string sel;
    super.build_phase(phase);
    commit_imp = new("commit_imp", this);
    dmem_imp   = new("dmem_imp", this);
    iss        = rv_iss::type_id::create("iss");

`ifdef RV_SPIKE
    sel = "both";
`else
    sel = "iss";
`endif
    void'($value$plusargs("REF=%s", sel));
    if (sel == "iss" || sel == "both") refs.push_back(iss);
    if (sel == "spike" || sel == "both") begin
`ifdef RV_SPIKE
      rv_spike_ref spike = rv_spike_ref::type_id::create("spike");
      refs.push_back(spike);
`else
      `uvm_fatal("SCB", "+REF=spike needs a build with Spike (see SPIKE_HOME in the Makefile)")
`endif
    end
    if (refs.size() == 0) `uvm_fatal("SCB", {"unknown +REF=", sel, " (iss, spike or both)"})
  endfunction

  function void set_imem(rv_mem_model imem);
    foreach (refs[i]) refs[i].imem = imem;
    iss.imem = imem;
  endfunction

  // Architectural register value after the last retired instruction.
  function bit [31:0] get_reg(int unsigned r);
    return refs[0].get_reg(r);
  endfunction

  function string ref_names();
    string s = "";
    foreach (refs[i]) s = {s, i ? "+" : "", refs[i].tag()};
    return s;
  endfunction

  function void write_dmem(rv_dmem_item t);
    bus_q.push_back(t);
  endfunction

  function void write_commit(rv_commit_item t);
    rv_op_e      op  = rv_decode(t.instr);
    rv_dmem_item bus = null;

    num_retired++;
    if (rv_is_load(op) || rv_is_store(op)) begin
      if (bus_q.size() != 0) begin
        bus = bus_q.pop_front();
      end else begin
        num_mismatches++;
        `uvm_error("SCB", {"load/store retired without a data-memory access: ", t.convert2string()})
      end
    end

    foreach (refs[i]) check_against(refs[i], t, bus);
  endfunction

  protected function void check_against(rv_ref_model r, rv_commit_item t, rv_dmem_item bus);
    string         id = {"SCB_", r.tag()};
    rv_commit_item exp;
    bit [31:0]     lanes;

    if (r.halted) begin
      num_mismatches++;
      `uvm_error(id, {"retired after the reference model halted: ", t.convert2string()})
      return;
    end

    exp = r.step();
    if (r.error != "") `uvm_error(id, r.error)

    if (!same(t, exp)) begin
      num_mismatches++;
      `uvm_error(id, $sformatf("mismatch at retired instruction #%0d\n  expected: %s\n  actual  : %s",
                               num_retired - 1, exp.convert2string(), t.convert2string()))
    end else begin
      `uvm_info(id, t.convert2string(), UVM_HIGH)
    end

    if (!r.acc_valid || bus == null) return;
    for (int i = 0; i < 4; i++) lanes[8*i +: 8] = {8{r.acc_be[i]}};
    if (bus.we != r.acc_we || bus.addr != r.acc_addr ||
        (r.acc_we && (bus.be != r.acc_be || (bus.wdata & lanes) != (r.acc_wdata & lanes)))) begin
      num_mismatches++;
      `uvm_error({"BUS_", r.tag()},
                 $sformatf("bus access mismatch for %s\n  expected: %s addr=%08h be=%b wdata=%08h\n  actual  : %s",
                           t.convert2string(), r.acc_we ? "WR" : "RD", r.acc_addr, r.acc_be,
                           r.acc_wdata, bus.convert2string()))
    end else begin
      num_bus_checked++;
    end
  endfunction

  protected function bit same(rv_commit_item a, rv_commit_item e);
    if (a.pc != e.pc || a.instr != e.instr) return 0;
    if (a.rd_we != e.rd_we || a.mem_we != e.mem_we) return 0;
    if (a.rd_we && (a.rd != e.rd || a.rd_data != e.rd_data)) return 0;
    if (a.mem_we && (a.mem_addr != e.mem_addr || a.mem_size != e.mem_size ||
                     a.mem_data != e.mem_data)) return 0;
    return 1;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (num_retired == 0) `uvm_error("SCB", "no instructions retired")
    else
      foreach (refs[i])
        if (!refs[i].halted)
          `uvm_error({"SCB_", refs[i].tag()}, "reference model did not reach ECALL/EBREAK")
    foreach (bus_q[i])
      `uvm_error("SCB", {"data-memory access by an instruction that never retired: ",
                         bus_q[i].convert2string()})
  endfunction

  virtual function void report_phase(uvm_phase phase);
    `uvm_info("SCB", $sformatf("retired %0d instructions checked against %s, %0d bus checks, %0d mismatches",
                               num_retired, ref_names(), num_bus_checked, num_mismatches), UVM_NONE)
  endfunction

  virtual function void final_phase(uvm_phase phase);
    super.final_phase(phase);
    foreach (refs[i]) refs[i].finish();
  endfunction

endclass
