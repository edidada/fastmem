; A/B 对照：64 字节展开的"两个 pmovmskb 合并成 64 位掩码"版本
; （src/memcmp.asm 在 cef026d 处的实现，已被"vpor + vptest 单次判定"取代）
; 只编进 bench 可执行文件，不进静态库，符号带 _ab_ 前缀。

global _ab_memcmp_avx2_64mk

section .text
_ab_memcmp_avx2_64mk:
    mov     rcx, rdx
    shr     rcx, 6
    jz      .less64
.loop64:
    vmovdqu ymm0, [rdi]
    vmovdqu ymm1, [rdi+32]
    vmovdqu ymm2, [rsi]
    vmovdqu ymm3, [rsi+32]
    vpcmpeqb ymm0, ymm0, ymm2
    vpcmpeqb ymm1, ymm1, ymm3
    vpmovmskb r8d, ymm0
    vpmovmskb r9d, ymm1
    shl     r9, 32
    or      r8, r9
    cmp     r8, -1
    jne     .diff64
    add     rdi, 64
    add     rsi, 64
    dec     rcx
    jnz     .loop64
.less64:
    and     rdx, 63
    cmp     rdx, 32
    jb      .vzu_tail
    vmovdqu ymm0, [rdi]
    vmovdqu ymm1, [rsi]
    vpcmpeqb ymm0, ymm0, ymm1
    vpmovmskb r8d, ymm0
    cmp     r8d, -1
    jne     .diff32
    add     rdi, 32
    add     rsi, 32
    and     rdx, 31
.vzu_tail:
    vzeroupper
.tail:
    test    rdx, rdx
    jz      .equal
.tb:
    movzx   eax, byte [rdi]
    movzx   ecx, byte [rsi]
    cmp     eax, ecx
    jne     .sub
    inc     rdi
    inc     rsi
    dec     rdx
    jnz     .tb
.equal:
    xor     eax, eax
    ret
.sub:
    sub     eax, ecx
    ret
.diff64:
    vzeroupper
    not     r8
    bsf     r8, r8
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret
.diff32:
    vzeroupper
    not     r8d
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
