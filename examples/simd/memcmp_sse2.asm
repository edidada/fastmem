; fastmem SIMD 示例：memcmp（SSE2，16 字节步进）
; 与 docs/simd-optimization.md 4.4 节一致

global fm_memcmp_sse2

section .text
fm_memcmp_sse2:
    mov     rcx, rdx
    shr     rcx, 4
    jz      .tail
.loop16:
    movdqu  xmm0, [rdi]
    movdqu  xmm1, [rsi]
    pcmpeqb xmm0, xmm1
    pmovmskb r8d, xmm0
    cmp     r8d, 0xFFFF
    jne     .diff
    add     rdi, 16
    add     rsi, 16
    dec     rcx
    jnz     .loop16
.tail:
    and     rdx, 15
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
    not     r8d
    or      r8d, 0xFFFF0000
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
