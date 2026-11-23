#!/usr/bin/env python3
"""Regression driver: assemble, run on RTL and on the reference ISS, compare.

Every test must (1) halt, (2) retire exactly the same instruction stream with
the same register writes and stores as the ISS. Directed tests in tests/ must
additionally report a0 == 0 (self-check PASS).

    python3 sw/regress.py                      # directed tests, icarus
    python3 sw/regress.py --sim verilator --random 200
    python3 sw/regress.py --gate build/syn/rv_core_ecp5.v --gate-lib <cells_sim.v>
"""
import argparse
import glob
import hashlib
import os
import re
import subprocess
import sys
import tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'sw'))
import gen_random  # noqa: E402
import rvasm       # noqa: E402
import rviss       # noqa: E402

RTL = ['rv_pkg.sv', 'rv_alu.sv', 'rv_regfile.sv', 'rv_decoder.sv', 'rv_forward_unit.sv',
       'rv_hazard_unit.sv', 'rv_branch_unit.sv', 'rv_core.sv', 'rv_imem.sv', 'rv_dmem.sv',
       'rv_soc.sv']
# Relative to ROOT: Verilator's generated makefiles cannot cope with spaces in paths
SOURCES = [os.path.join('rtl', f) for f in RTL] + [os.path.join('tb', 'tb_rv_soc.sv')]


def gate_sources(netlist, cell_lib):
    """rv_core replaced by a synthesized netlist; memories and SoC stay RTL."""
    soc = [os.path.join('rtl', f) for f in ('rv_imem.sv', 'rv_dmem.sv', 'rv_soc.sv')]
    return [cell_lib, netlist] + soc + [os.path.join('tb', 'tb_rv_soc.sv')]


def build(sim, bdir, sources=SOURCES, defines=(), incdirs=()):
    if sim == 'icarus':
        out = os.path.relpath(os.path.join(bdir, 'sim.vvp'), ROOT)
        cmd = (['iverilog', '-g2012', '-o', out] + [f'-D{d}' for d in defines] +
               [f'-I{d}' for d in incdirs] + sources)
        run_cmd = ['vvp', '-n', os.path.join(ROOT, out)]
    else:
        mdir = os.path.join(bdir, 'obj_dir')
        if ' ' in mdir:  # GNU make cannot build in a directory with spaces
            tag = hashlib.sha1(ROOT.encode()).hexdigest()[:8]
            mdir = os.path.join(tempfile.gettempdir(), f'rv5_obj_dir_{tag}')
        cmd = ['verilator', '--binary', '--timing', '-j', '0', '-Wno-fatal', '-Wno-lint',
               '-Wno-style', '-Wno-TIMESCALEMOD', '--top-module', 'tb_rv_soc',
               '-Mdir', mdir] + [f'-D{d}' for d in defines] + sources
        run_cmd = [os.path.join(mdir, 'Vtb_rv_soc')]
    r = subprocess.run(cmd, capture_output=True, text=True, cwd=ROOT)
    errs = [l for l in (r.stdout + r.stderr).splitlines()
            if 'error' in l.lower() and 'sorry' not in l.lower()]
    if r.returncode != 0 or errs:
        print(r.stdout + r.stderr)
        sys.exit(f'{sim} build failed')
    return run_cmd


def run_test(name, src, run_cmd, bdir, selfcheck):
    hexf = os.path.join(bdir, f'{name}.hex')
    words, _ = rvasm.assemble(src, name)
    with open(hexf, 'w') as f:
        f.writelines(f'{w:08x}\n' for w in words)

    try:
        _, iss_trace = rviss.run(words)
    except rviss.ISSError as e:
        return False, f'ISS error: {e}', None

    rtl_tf = os.path.join(bdir, f'{name}.rtl.trace')
    with open(os.path.join(bdir, f'{name}.iss.trace'), 'w') as f:
        f.write('\n'.join(iss_trace) + '\n')
    r = subprocess.run(run_cmd + [f'+HEX={hexf}', f'+TRACE={rtl_tf}'],
                       capture_output=True, text=True, cwd=bdir)
    out = r.stdout
    stats = {k: v for k, v in re.findall(r'^(cycles|instret|CPI)\s*:\s*(\S+)', out, re.M)}
    if 'HALT' not in out:
        return False, 'did not halt\n' + out, stats

    with open(rtl_tf) as f:
        rtl_trace = f.read().splitlines()
    for i, (a, b) in enumerate(zip(iss_trace, rtl_trace)):
        if a != b:
            ctx = '\n'.join(f'    {l}' for l in iss_trace[max(0, i - 3):i])
            return False, (f'trace mismatch at retired instruction #{i}\n{ctx}\n'
                           f'  ISS: {a}\n  RTL: {b}'), stats
    if len(iss_trace) != len(rtl_trace):
        return False, f'trace length ISS={len(iss_trace)} RTL={len(rtl_trace)}', stats
    if selfcheck and 'TEST PASSED' not in out:
        return False, 'self-check failed: ' + (re.findall(r'TEST FAILED.*', out) or ['?'])[0], stats
    return True, '', stats


def main():
    ap = argparse.ArgumentParser(description='RV32I pipeline regression')
    ap.add_argument('--sim', choices=['icarus', 'verilator'], default='icarus')
    ap.add_argument('--random', type=int, default=20, help='number of random tests')
    ap.add_argument('--seed', type=int, default=1, help='first random seed')
    ap.add_argument('--length', type=int, default=200, help='random body length')
    ap.add_argument('--only', help='run only tests whose name contains this')
    ap.add_argument('--gate', metavar='NETLIST',
                    help='simulate this synthesized rv_core netlist instead of the RTL (icarus)')
    ap.add_argument('--gate-lib', metavar='CELLS_SIM',
                    help="simulation models of the netlist's cells (e.g. Yosys ecp5/cells_sim.v)")
    args = ap.parse_args()

    if args.gate and (args.sim != 'icarus' or not args.gate_lib):
        sys.exit('--gate needs --sim icarus and --gate-lib')
    bdir = os.path.join(ROOT, 'build', args.sim + ('-gate' if args.gate else ''))
    os.makedirs(bdir, exist_ok=True)
    print(f'building with {args.sim} ...')
    if args.gate:
        print(f'gate-level: {os.path.relpath(args.gate, ROOT)}')
        lib = os.path.abspath(args.gate_lib)
        run_cmd = build(args.sim, bdir, gate_sources(os.path.abspath(args.gate), lib),
                        ['GATE_SIM'], [os.path.dirname(lib)])  # cell models `include helpers
    else:
        run_cmd = build(args.sim, bdir)

    tests = []
    for path in sorted(glob.glob(os.path.join(ROOT, 'tests', '*.S'))):
        with open(path) as f:
            tests.append((os.path.splitext(os.path.basename(path))[0], f.read(), True))
    for seed in range(args.seed, args.seed + args.random):
        g = gen_random.Gen(gen_random.random.Random(seed))
        iters = g.rng.randint(1, 3)
        tests.append((f'rand_{seed}', g.program(args.length, iters), False))
    if args.only:
        tests = [t for t in tests if args.only in t[0]]

    fails = 0
    print(f'{"test":<14} {"result":<6} {"instret":>8} {"cycles":>8} {"CPI":>6}')
    for name, src, selfcheck in tests:
        ok, msg, st = run_test(name, src, run_cmd, bdir, selfcheck)
        st = st or {}
        print(f'{name:<14} {"PASS" if ok else "FAIL":<6} {st.get("instret", "-"):>8} '
              f'{st.get("cycles", "-"):>8} {st.get("CPI", "-"):>6}')
        if not ok:
            fails += 1
            print('  ' + msg.replace('\n', '\n  '))
    print(f'\n{len(tests) - fails}/{len(tests)} passed')
    sys.exit(1 if fails else 0)


if __name__ == '__main__':
    main()
