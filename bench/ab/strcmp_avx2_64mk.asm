; A/B 对照：64 字节展开的"两个 pmovmskb 合并成 64 位掩码"版本
; （src/strcmp.asm 在 cef026d 处的实现，已被"vpminub 单次停止字节判定"取代）
; 只编进 bench 可执行文件，不进静态库，符号带 _ab_ 前缀。

global _ab_strcmp_avx2_64mk

section .text
_ab_strcmp_avx2_64mk:
    test    rdi, 31
    jz      .vec
.prologue:
    movzx   eax, byte [rdi]
    movzx   edx, byte [rsi]
    cmp     eax, edx
    jne     .sub
    test    eax, eax
    jz      .equal
    inc     rdi
    inc     rsi
    test    rdi, 31
    jnz     .prologue
.vec:
    vpxor   ymm0, ymm0, ymm0
.loop:
    vmovdqa ymm1, [rdi]
    vmovdqa ymm2, [rdi+32]
    vmovdqu ymm3, [rsi]
    vmovdqu ymm4, [rsi+32]
    vpcmpeqb ymm5, ymm1, ymm3
    vpcmpeqb ymm6, ymm2, ymm4
    vpmovmskb r8d, ymm5
    vpmovmskb r9d, ymm6
    shl     r9, 32
    or      r8, r9
    vpcmpeqb ymm1, ymm1, ymm0
    vpcmpeqb ymm2, ymm2, ymm0
    vpmovmskb ecx, ymm1
    vpmovmskb edx, ymm2
    shl     rdx, 32
    or      rcx, rdx
    test    rcx, rcx
    jnz     .has_zero
    cmp     r8, -1
    jne     .neq_all
    add     rdi, 64
    add     rsi, 64
    jmp     .loop
.neq_all:
    not     r8
    bsf     r9, r8
    jmp     .diff_at
.has_zero:
    bsf     rdx, rcx
    mov     r9, -1
    mov     rcx, rdx
    shl     r9, cl
    not     r9
    not     r8
    and     r9, r8
    jz      .equal
    bsf     r9, r9
.diff_at:
    movzx   edx, byte [rdi+r9]
    movzx   ecx, byte [rsi+r9]
    mov     eax, edx
    sub     eax, ecx
    vzeroupper
    ret
.sub:
    sub     eax, edx
    ret
.equal:
    vzeroupper
    xor     eax, eax
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
