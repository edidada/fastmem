; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; fm_strlen          : SSE2 实现（x86-64 基线指令集，无需运行期检测）
; fm_strlen_scalar   : 原逐字节实现，保留为语义基准与 SIMD 不可用时的兜底
; 说明见 docs/simd-optimization.md

global fm_strlen
global fm_strlen_scalar

section .text
fm_strlen:
    mov     rax, rdi
    test    rdi, 15
    jz      .vec
.prologue:                      ; 标量推进到 16B 对齐，最多 15 字节
    cmp     byte [rax], 0
    je      .done
    inc     rax
    test    rax, 15
    jnz     .prologue
.vec:
    pxor    xmm0, xmm0
.loop:
    movdqa  xmm1, [rax]         ; 对齐读，永不跨页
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

fm_strlen_scalar:
    xor     rcx, rcx
.sloop:
    cmp     byte [rdi+rcx], 0
    je      .sdone
    inc     rcx
    jmp     .sloop
.sdone:
    mov     rax, rcx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
