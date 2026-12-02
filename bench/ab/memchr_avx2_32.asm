; 仅供 bench 做 A/B 对照：64B 展开之前的 AVX2 主循环（每轮 1×32B）

global _ab_memchr_avx2_32

section .text
_ab_memchr_avx2_32:
    test    rdx, rdx
    jz      .nf
    mov     rax, rdi
    vmovd   xmm0, esi
    vpbroadcastb ymm0, xmm0
.loop32:
    cmp     rdx, 32
    jb      .tail
    vmovdqu ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .hit
    add     rax, 32
    sub     rdx, 32
    jmp     .loop32
.hit:
    bsf     ecx, ecx
    add     rax, rcx
    vzeroupper
    ret
.tail:
    vzeroupper
    test    rdx, rdx
    jz      .nf
.tb:
    cmp     byte [rax], sil
    je      .done
    inc     rax
    dec     rdx
    jnz     .tb
.nf:
    xor     eax, eax
.done:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
