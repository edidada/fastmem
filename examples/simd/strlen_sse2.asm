; fastmem SIMD 示例：strlen（SSE2，16 字节步进）
; 与 docs/simd-optimization.md 4.1 节一致

global fm_strlen_sse2

section .text
fm_strlen_sse2:
    mov     rax, rdi
    test    rdi, 15
    jz      .vec
.prologue:
    cmp     byte [rax], 0
    je      .done
    inc     rax
    test    rax, 15
    jnz     .prologue
.vec:
    pxor    xmm0, xmm0
.loop:
    movdqa  xmm1, [rax]
    pcmpeqb xmm1, xmm0
    pmovmskb ecx, xmm1
    test    ecx, ecx
    jnz     .tail
    add     rax, 16
    jmp     .loop
.tail:
    bsf     ecx, ecx
    add     rax, rcx
.done:
    sub     rax, rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
