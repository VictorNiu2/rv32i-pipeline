// Agents: two reactive memory responders and one passive observer.
//
// The core reads both memories combinationally. Each responder drives rdata
// on the falling edge, half a cycle after the address settles, so the value
// is stable at the next rising edge where the core samples it. Stores are
// committed on the rising edge from clocking-block samples, so a load in the
// following cycle sees them.

// -----------------------------------------------------------------------------
// Instruction memory
// -----------------------------------------------------------------------------
class rv_imem_responder extends uvm_component;

  `uvm_component_utils(rv_imem_responder)

  virtual rv_imem_if vif;
  rv_mem_model       mem;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual rv_imem_if)::get(this, "", "imem_vif", vif))
      `uvm_fatal("NOVIF", "virtual rv_imem_if not set")
  endfunction

  virtual task run_phase(uvm_phase phase);
    vif.rdata = '0;
    forever begin
      @(negedge vif.clk);
      vif.rdata = mem.read(vif.addr);
    end
  endtask

endclass

class rv_imem_agent extends uvm_agent;

  `uvm_component_utils(rv_imem_agent)

  rv_imem_responder responder;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    responder = rv_imem_responder::type_id::create("responder", this);
  endfunction

endclass

// -----------------------------------------------------------------------------
// Data memory
// -----------------------------------------------------------------------------
class rv_dmem_responder extends uvm_component;

  `uvm_component_utils(rv_dmem_responder)

  virtual rv_dmem_if vif;
  rv_mem_model       mem;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual rv_dmem_if)::get(this, "", "dmem_vif", vif))
      `uvm_fatal("NOVIF", "virtual rv_dmem_if not set")
  endfunction

  virtual task run_phase(uvm_phase phase);
    vif.rdata = '0;
    fork
      forever begin
        @(negedge vif.clk);
        vif.rdata = mem.read(vif.addr);
      end
      forever begin
        @(vif.mon_cb);
        if (!vif.mon_cb.rst && vif.mon_cb.we)
          mem.write(vif.mon_cb.addr, vif.mon_cb.wdata, vif.mon_cb.be);
      end
    join
  endtask

endclass

class rv_dmem_monitor extends uvm_monitor;

  `uvm_component_utils(rv_dmem_monitor)

  virtual rv_dmem_if                vif;
  uvm_analysis_port #(rv_dmem_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual rv_dmem_if)::get(this, "", "dmem_vif", vif))
      `uvm_fatal("NOVIF", "virtual rv_dmem_if not set")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(vif.mon_cb);
      if (!vif.mon_cb.rst && (vif.mon_cb.re || vif.mon_cb.we)) begin
        rv_dmem_item t = rv_dmem_item::type_id::create("dmem");
        t.we    = vif.mon_cb.we;
        t.addr  = vif.mon_cb.addr;
        t.be    = vif.mon_cb.be;
        t.wdata = vif.mon_cb.wdata;
        t.rdata = vif.mon_cb.rdata;
        `uvm_info("DMEM", t.convert2string(), UVM_HIGH)
        ap.write(t);
      end
    end
  endtask

endclass

class rv_dmem_agent extends uvm_agent;

  `uvm_component_utils(rv_dmem_agent)

  rv_dmem_responder responder;
  rv_dmem_monitor   monitor;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    responder = rv_dmem_responder::type_id::create("responder", this);
    monitor   = rv_dmem_monitor::type_id::create("monitor", this);
  endfunction

endclass

// -----------------------------------------------------------------------------
// Retirement + pipeline observer (passive)
// -----------------------------------------------------------------------------
class rv_commit_monitor extends uvm_monitor;

  `uvm_component_utils(rv_commit_monitor)

  virtual rv_commit_if                vif;
  uvm_analysis_port #(rv_commit_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual rv_commit_if)::get(this, "", "commit_vif", vif))
      `uvm_fatal("NOVIF", "virtual rv_commit_if not set")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(vif.mon_cb);
      if (!vif.mon_cb.rst && vif.mon_cb.valid) begin
        rv_commit_item t = rv_commit_item::type_id::create("commit");
        t.pc       = vif.mon_cb.pc;
        t.instr    = vif.mon_cb.instr;
        t.rd_we    = vif.mon_cb.rd_we;
        t.rd       = vif.mon_cb.rd;
        t.rd_data  = vif.mon_cb.rd_data;
        t.mem_we   = vif.mon_cb.mem_we;
        t.mem_addr = vif.mon_cb.mem_addr;
        case (vif.mon_cb.mem_funct3[1:0])
          2'b00:   t.mem_size = 1;
          2'b01:   t.mem_size = 2;
          default: t.mem_size = 4;
        endcase
        t.mem_data = t.mem_we ? (vif.mon_cb.mem_data & rv_size_mask(t.mem_size)) : '0;
        if (!t.mem_we) t.mem_size = 0;
        `uvm_info("COMMIT", t.convert2string(), UVM_HIGH)
        ap.write(t);
      end
    end
  endtask

endclass

class rv_pipe_monitor extends uvm_monitor;

  `uvm_component_utils(rv_pipe_monitor)

  virtual rv_pipe_if                vif;
  uvm_analysis_port #(rv_pipe_item) ap;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    ap = new("ap", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db#(virtual rv_pipe_if)::get(this, "", "pipe_vif", vif))
      `uvm_fatal("NOVIF", "virtual rv_pipe_if not set")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(vif.mon_cb);
      if (!vif.mon_cb.rst) begin
        rv_pipe_item p = rv_pipe_item::type_id::create("pipe");
        p.id_valid  = vif.mon_cb.id_valid;
        p.id_instr  = vif.mon_cb.id_instr;
        p.ex_valid  = vif.mon_cb.ex_valid;
        p.ex_instr  = vif.mon_cb.ex_instr;
        p.mem_valid = vif.mon_cb.mem_valid;
        p.mem_instr = vif.mon_cb.mem_instr;
        p.load_use  = vif.mon_cb.load_use;
        p.redirect  = vif.mon_cb.redirect;
        p.fwd_a     = vif.mon_cb.fwd_a;
        p.fwd_b     = vif.mon_cb.fwd_b;
        p.rf_we     = vif.mon_cb.rf_we;
        p.rf_waddr  = vif.mon_cb.rf_waddr;
        ap.write(p);
      end
    end
  endtask

endclass

class rv_commit_agent extends uvm_agent;

  `uvm_component_utils(rv_commit_agent)

  rv_commit_monitor commit_mon;
  rv_pipe_monitor   pipe_mon;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    commit_mon = rv_commit_monitor::type_id::create("commit_mon", this);
    pipe_mon   = rv_pipe_monitor::type_id::create("pipe_mon", this);
  endfunction

endclass
