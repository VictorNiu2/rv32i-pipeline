// Environment: memory responders, observers, scoreboard, coverage.
//
//            ┌──────────────┐   imem_if   ┌──────────────────┐
//            │ imem_agent   │◀───────────▶│                  │
//            │  responder ◀─┼── imem ───┐ │                  │
//            └──────────────┘           │ │                  │
//            ┌──────────────┐   dmem_if │ │     rv_core      │
//            │ dmem_agent   │◀──────────┼▶│      (DUT)       │
//            │  responder ◀─┼── dmem    │ │                  │
//            │  monitor ────┼──┐        │ │                  │
//            └──────────────┘  │        │ └──────┬─────┬─────┘
//            ┌──────────────┐  │        │ commit │     │ pipe probe
//            │ commit_agent │◀─┼────────┼────────┘     │
//            │  commit_mon ─┼──┼──┐     │              │
//            │  pipe_mon ◀──┼──┼──┼─────┼──────────────┘
//            └──────────────┘  │  │     │
//          ┌───────────────────▼──▼──┐  │      ┌──────────┐
//          │ scoreboard: rv_iss,  ◀──┼──┘      │ coverage │◀── commit, pipe
//          │   Spike (DPI-C)         │         └──────────┘
//          └─────────────────────────┘
class rv_env extends uvm_env;

  `uvm_component_utils(rv_env)

  rv_mem_model    imem;
  rv_mem_model    dmem;

  rv_imem_agent   imem_agt;
  rv_dmem_agent   dmem_agt;
  rv_commit_agent commit_agt;
  rv_scoreboard   scb;
  rv_coverage     cov;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    imem = rv_mem_model::type_id::create("imem");
    dmem = rv_mem_model::type_id::create("dmem");
    imem.configure(IMEM_WORDS);
    dmem.configure(DMEM_WORDS);

    imem_agt   = rv_imem_agent::type_id::create("imem_agt", this);
    dmem_agt   = rv_dmem_agent::type_id::create("dmem_agt", this);
    commit_agt = rv_commit_agent::type_id::create("commit_agt", this);
    scb        = rv_scoreboard::type_id::create("scb", this);
    cov        = rv_coverage::type_id::create("cov", this);
  endfunction

  virtual function void connect_phase(uvm_phase phase);
    super.connect_phase(phase);
    imem_agt.responder.mem = imem;
    dmem_agt.responder.mem = dmem;
    scb.set_imem(imem);

    commit_agt.commit_mon.ap.connect(scb.commit_imp);
    commit_agt.commit_mon.ap.connect(cov.commit_imp);
    commit_agt.pipe_mon.ap.connect(cov.pipe_imp);
    dmem_agt.monitor.ap.connect(scb.dmem_imp);
  endfunction

endclass
