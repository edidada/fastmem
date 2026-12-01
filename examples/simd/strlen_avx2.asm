; fastmem SIMD 示例：strlen（AVX2，32 字节步进）
; 与 docs/simd-optimization.md 4.5 节一致

global fm_strlen_avx2

section .text
fm_strlen_avx2:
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
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .tail
    add     rax, 32
    jmp     .loop
.tail:
    bsf     ecx, ecx
    add     rax, rcx
    vzeroupper
.done:
    sub     rax, rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
