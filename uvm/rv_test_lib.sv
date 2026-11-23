// Select a test at run time with +UVM_TESTNAME=<name>.
//
//   rv_hex_test      run an assembled program: +HEX=<file> (self-check: a0 == 0)
//   rv_random_test   default constrained-random mix
//   rv_hazard_test   3-register pool, ALU/load heavy: dense forwarding and stalls
//   rv_branch_test   branch / jump heavy: flushes and redirects
//   rv_mem_test      load/store heavy on a 16-byte window: lane and aliasing
//
// Common plusargs: +MAX_CYCLES=<n>  +NUM_INSTR=<n> (random tests)
//                  +SHOW_PROGRAM (print the generated program)
//                  +REF=iss|spike|both  +SPIKE_LOG=<file>  (see rv_scoreboard)

class rv_base_test extends uvm_test;

  `uvm_component_utils(rv_base_test)

  rv_env               env;
  virtual rv_commit_if vif;
  int unsigned         max_cycles = 200000;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    env = rv_env::type_id::create("env", this);
    if (!uvm_config_db#(virtual rv_commit_if)::get(this, "", "commit_vif", vif))
      `uvm_fatal("NOVIF", "virtual rv_commit_if not set")
    void'($value$plusargs("MAX_CYCLES=%d", max_cycles));
  endfunction

  virtual function void start_of_simulation_phase(uvm_phase phase);
    super.start_of_simulation_phase(phase);
    // After a divergence every later instruction mismatches; stop early.
    uvm_report_server::get_server().set_max_quit_count(5);
  endfunction

  // Tests put their program into env.imem here (before reset is released).
  virtual function void load_program();
  endfunction

  // Tests add end-of-program checks here.
  virtual function void check_result();
  endfunction

  virtual task run_phase(uvm_phase phase);
    int unsigned cycles = 0;
    phase.raise_objection(this);

    load_program();
    while (vif.rst) @(posedge vif.clk);
    while (!vif.halted && cycles < max_cycles) begin
      @(posedge vif.clk);
      cycles++;
    end

    if (!vif.halted) begin
      `uvm_error("TIMEOUT", $sformatf("core did not halt within %0d cycles", max_cycles))
    end else begin
      `uvm_info("TEST", $sformatf("halted after %0d cycles, %0d instructions retired (CPI %0.3f)",
                cycles, env.scb.num_retired,
                env.scb.num_retired ? real'(cycles) / env.scb.num_retired : 0.0), UVM_LOW)
      if (vif.trap_illegal) `uvm_error("TEST", "core halted on an illegal instruction")
    end
    repeat (3) @(posedge vif.clk);  // let monitors publish the last retirement
    check_result();
    phase.drop_objection(this);
  endtask

  virtual function void report_phase(uvm_phase phase);
    uvm_report_server srv = uvm_report_server::get_server();
    int errors = srv.get_severity_count(UVM_ERROR) + srv.get_severity_count(UVM_FATAL);
    if (errors == 0) `uvm_info("RESULT", "** TEST PASSED **", UVM_NONE)
    else             `uvm_info("RESULT", $sformatf("** TEST FAILED ** (%0d errors)", errors), UVM_NONE)
  endfunction

endclass


class rv_hex_test extends rv_base_test;

  `uvm_component_utils(rv_hex_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void load_program();
    string path;
    if (!$value$plusargs("HEX=%s", path)) `uvm_fatal("HEX", "+HEX=<program.hex> is required")
    if (!env.imem.load_hex(path)) `uvm_fatal("HEX", {"cannot read ", path})
    `uvm_info("TEST", {"loaded ", path}, UVM_LOW)
  endfunction

  // Directed programs end with a0 = 0 on success, a0 = failing test number otherwise.
  virtual function void check_result();
    bit [31:0] a0 = env.scb.get_reg(10);
    if (!$test$plusargs("NO_SELFCHECK") && a0 != 0)
      `uvm_error("SELFCHECK", $sformatf("program reported failure of its test %0d (a0)", a0))
  endfunction

endclass


class rv_random_test extends rv_base_test;

  `uvm_component_utils(rv_random_test)

  rv_gen_cfg cfg;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    cfg = rv_gen_cfg::type_id::create("cfg");
    configure(cfg);
    void'($value$plusargs("NUM_INSTR=%d", cfg.num_instr));
  endfunction

  // Subclasses reshape the instruction mix here.
  virtual function void configure(rv_gen_cfg cfg);
  endfunction

  virtual function void load_program();
    rv_program_gen gen = rv_program_gen::type_id::create("gen");
    gen.cfg = cfg;
    gen.build();
    env.imem.load(gen.image);
    `uvm_info("GEN", $sformatf("%0d-word program, body run %0d times: %s", gen.image.size(),
              gen.iters, cfg.convert2string()), UVM_LOW)
    if ($test$plusargs("SHOW_PROGRAM")) `uvm_info("GEN", gen.listing(), UVM_NONE)
  endfunction

endclass


class rv_hazard_test extends rv_random_test;

  `uvm_component_utils(rv_hazard_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void configure(rv_gen_cfg cfg);
    cfg.pool      = '{5'd5, 5'd6, 5'd7};
    cfg.num_instr = 300;
    cfg.x0_pct    = 12;   // x0 as producer and consumer: forwarding must ignore it
    //            R   I  SH  LD  ST  BR   U JAL JALR FENCE
    cfg.weight = '{30, 15,  5, 25, 12,  4,  5,  2,  2,  0};
  endfunction

endclass


class rv_branch_test extends rv_random_test;

  `uvm_component_utils(rv_branch_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void configure(rv_gen_cfg cfg);
    cfg.pool = '{5'd1, 5'd5, 5'd6, 5'd7};
    //            R   I  SH  LD  ST  BR   U JAL JALR FENCE
    cfg.weight = '{15, 15,  3,  8,  5, 30,  4, 10, 10,  0};
  endfunction

endclass


class rv_mem_test extends rv_random_test;

  `uvm_component_utils(rv_mem_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void configure(rv_gen_cfg cfg);
    cfg.mem_window = 16;
    //            R   I  SH  LD  ST  BR   U JAL JALR FENCE
    cfg.weight = '{10, 10,  2, 35, 35,  4,  2,  1,  1,  0};
  endfunction

endclass
