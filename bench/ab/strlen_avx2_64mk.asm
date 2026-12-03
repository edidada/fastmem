; A/B 对照：64 字节展开的"两个 pmovmskb 合并成 64 位掩码"版本
; （src/strlen.asm 在 cef026d 处的实现，已被"单次停止字节判定"取代）
; 只编进 bench 可执行文件，不进静态库，符号带 _ab_ 前缀。

global _ab_strlen_avx2_64mk

section .text
_ab_strlen_avx2_64mk:
    mov     rax, rdi
    test    rdi, 31
    jz      .vec
.prologue:
    cmp     byte [rax], 0
    je      .done
    inc     rax
    test    rax, 31
    jnz     .prologue
.vec:
    vpxor   ymm0, ymm0, ymm0
.loop:
    vmovdqa ymm1, [rax]
    vmovdqa ymm2, [rax+32]
    vpcmpeqb ymm1, ymm1, ymm0
    vpcmpeqb ymm2, ymm2, ymm0
    vpmovmskb ecx, ymm1
    vpmovmskb edx, ymm2
    shl     rdx, 32
    or      rcx, rdx
    test    rcx, rcx
    jnz     .tail
    add     rax, 64
    jmp     .loop
.tail:
    bsf     rcx, rcx
    add     rax, rcx
    vzeroupper
.done:
    sub     rax, rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
