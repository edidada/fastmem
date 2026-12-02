; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; _fm_memcpy_erms: 用 rep movsb 做大块拷贝（ERMS / FSRM 机器上由硬件优化）
;
; 只在大尺寸时由 src/dispatch.c 选用；小尺寸上 rep movsb 的启动开销明显，
; 仍然走 SSE2/AVX2 循环。DF 由 SysV ABI 保证为 0，这里不再 cld。
; 说明见 docs/simd-optimization.md 第 9 节第 5 步

global _fm_memcpy_erms

section .text
_fm_memcpy_erms:
    mov     rax, rdi            ; 返回 dst
    mov     rcx, rdx
    rep movsb
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
