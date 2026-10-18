# Branches (taken and not taken, signed vs unsigned), JAL/JALR link values,
# and squashing of wrong-path instructions.
    .text
    li gp, 1                 # each branch type, taken
    li t0, -1
    li t1, 1
    beq t0, t0, b1
    j fail
b1:
    bne t0, t1, b2
    j fail
b2: blt t0, t1, b3           # -1 < 1 signed
    j fail
b3: bge t1, t0, b4
    j fail
b4: bltu t1, t0, b5          # 1 < 0xffffffff unsigned
    j fail
b5: bgeu t0, t1, b6
    j fail
b6:
    li gp, 2                 # each branch type, not taken
    beq t0, t1, fail
    bne t0, t0, fail
    blt t1, t0, fail
    bge t0, t1, fail
    bltu t0, t1, fail
    bgeu t1, t0, fail

    li gp, 3                 # wrong-path instructions after a taken branch are squashed
    li t2, 0
    beq x0, x0, b7
    addi t2, t2, 1           # must not execute
    addi t2, t2, 2           # must not execute
b7: bne t2, x0, fail

    li gp, 4                 # squash also applies to a stalled load-use pair
    li s0, 0x10000
    li t3, 5
    sw t3, 0(s0)
    li t2, 0
    j b8
    lw t4, 0(s0)             # wrong path
    addi t2, t4, 1           # wrong path, would load-use stall
b8: bne t2, x0, fail

    li gp, 5                 # wrong-path stores must not reach memory
    li t3, 0x77
    sw x0, 4(s0)
    beq x0, x0, b9
    sw t3, 4(s0)             # wrong path
b9: lw t4, 4(s0)
    bne t4, x0, fail

    li gp, 6                 # function call / return through jalr
    li a1, 6
    call times3
    li t3, 18
    bne a0, t3, fail

    li gp, 7                 # jalr clears bit 0 of the target and links pc+4
    auipc t0, 0              # A
    addi t0, t0, 17          # A+4:  t0 = A+17
    jalr t1, 0(t0)           # A+8:  jump to (A+17) & ~1 = A+16, t1 = A+12
    j fail                   # A+12: must be skipped
    addi t0, t0, -5          # A+16: t0 = A+12
    bne t0, t1, fail

    li gp, 8                 # backward loop: sum 1..10
    li t0, 10
    li t1, 0
loop:
    add t1, t1, t0
    addi t0, t0, -1
    bnez t0, loop
    li t3, 55
    bne t1, t3, fail

    li gp, 9                 # branch target depends on forwarded value (jalr after addi)
    auipc t0, 0
    addi t0, t0, 16
    jalr x0, 0(t0)           # -> auipc + 16
    j fail
    li gp, 10                # landed here (auipc + 16)

pass:
    li a0, 0
    ecall
fail:
    mv a0, gp
    ecall

times3:                      # a0 = a1 * 3
    add a0, a1, a1
    add a0, a0, a1
    ret
