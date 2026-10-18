# ALU instructions, register and immediate forms, plus LUI/AUIPC.
# Convention: gp = current test number, a0 = 0 on pass / failing test on fail.
    .text
    li gp, 1                 # add / sub / overflow wrap
    li t0, 0x7fffffff
    li t1, 1
    add t2, t0, t1
    li t3, 0x80000000
    bne t2, t3, fail
    sub t2, t1, t0
    li t3, 0x80000002
    bne t2, t3, fail

    li gp, 2                 # logic ops
    li t0, 0xf0f0f0f0
    li t1, 0x0ff00ff0
    and t2, t0, t1
    li t3, 0x00f000f0
    bne t2, t3, fail
    or t2, t0, t1
    li t3, 0xfff0fff0
    bne t2, t3, fail
    xor t2, t0, t1
    li t3, 0xff00ff00
    bne t2, t3, fail

    li gp, 3                 # shifts (register amount uses low 5 bits only)
    li t0, 0x80000001
    li t1, 33
    sll t2, t0, t1
    li t3, 0x00000002
    bne t2, t3, fail
    srl t2, t0, t1
    li t3, 0x40000000
    bne t2, t3, fail
    sra t2, t0, t1
    li t3, 0xc0000000
    bne t2, t3, fail

    li gp, 4                 # shift immediates
    li t0, 0x80000000
    srai t2, t0, 31
    li t3, -1
    bne t2, t3, fail
    srli t2, t0, 31
    li t3, 1
    bne t2, t3, fail
    slli t2, t3, 31
    bne t2, t0, fail

    li gp, 5                 # set-less-than signed vs unsigned
    li t0, -1
    li t1, 1
    slt t2, t0, t1
    li t3, 1
    bne t2, t3, fail
    sltu t2, t0, t1
    bne t2, x0, fail
    slti t2, t0, 0
    bne t2, t3, fail
    sltiu t2, t1, -1         # 1 < 0xffffffff unsigned
    bne t2, t3, fail

    li gp, 6                 # immediate logic ops sign-extend the immediate
    li t0, 0x12345678
    andi t2, t0, -16
    li t3, 0x12345670
    bne t2, t3, fail
    ori t2, x0, -2048
    li t3, 0xfffff800
    bne t2, t3, fail
    xori t2, t0, -1
    li t3, 0xedcba987
    bne t2, t3, fail

    li gp, 7                 # lui / auipc
    lui t2, 0xabcde
    li t3, 0xabcde000
    bne t2, t3, fail
here:
    auipc t2, 1              # t2 = here + 0x1000
    li t3, 0x1000            # (single lui)
    sub t2, t2, t3           # t2 = here
    jal t4, next             # t4 = here + 16 = next
next:
    addi t4, t4, -16         # t4 = here
    bne t2, t4, fail

    li gp, 8                 # writes to x0 are discarded
    li x0, 123
    addi x0, x0, 5
    bne x0, zero, fail

pass:
    li a0, 0
    ecall
fail:
    mv a0, gp
    ecall
