; fastmem SIMD 示例：memset（SSE2，16 字节步进）
; 与 docs/simd-optimization.md 4.3 节一致

global fm_memset_sse2

section .text
fm_memset_sse2:
    mov     rax, rdi
    movd    xmm0, esi
    punpcklbw xmm0, xmm0
    punpcklwd xmm0, xmm0
    pshufd  xmm0, xmm0, 0
    mov     rcx, rdx
    shr     rcx, 4
    jz      .tail
.loop16:
    movdqu  [rdi], xmm0
    add     rdi, 16
    dec     rcx
    jnz     .loop16
.tail:
    and     rdx, 15
    jz      .done
.tailb:
    mov     [rdi], sil
    inc     rdi
    dec     rdx
    jnz     .tailb
.done:
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
