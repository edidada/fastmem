; 仅供 bench 做 A/B 对照：64B 展开之前的 AVX2 主循环（每轮 1×32B）

global _ab_strcmp_avx2_32

section .text
_ab_strcmp_avx2_32:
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
    vmovdqu ymm2, [rsi]
    vpcmpeqb ymm3, ymm1, ymm2
    vpmovmskb r8d, ymm3
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .has_zero
    cmp     r8d, -1
    jne     .neq_all
    add     rdi, 32
    add     rsi, 32
    jmp     .loop
.neq_all:
    not     r8d
    bsf     eax, r8d
    jmp     .diff_at
.has_zero:
    bsf     edx, ecx
    mov     eax, -1
    mov     ecx, edx
    shl     eax, cl
    not     eax
    not     r8d
    and     eax, r8d
    jz      .equal
    bsf     eax, eax
.diff_at:
    movzx   edx, byte [rdi+rax]
    movzx   ecx, byte [rsi+rax]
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
