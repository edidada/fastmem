; 仅供 bench 做 A/B 对照：64B 展开之前的 AVX2 主循环（每轮 1×32B）

global _ab_memcmp_avx2_32

section .text
_ab_memcmp_avx2_32:
    mov     rcx, rdx
    shr     rcx, 5
    jz      .tail
.loop32:
    vmovdqu ymm0, [rdi]
    vmovdqu ymm1, [rsi]
    vpcmpeqb ymm0, ymm0, ymm1
    vpmovmskb r8d, ymm0
    cmp     r8d, -1
    jne     .diff
    add     rdi, 32
    add     rsi, 32
    dec     rcx
    jnz     .loop32
.tail:
    vzeroupper
    and     rdx, 31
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
.diff:
    vzeroupper
    not     r8d
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
