; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_memcmp_sse2 : SSE2，16 字节比较，首个不等字节处返回差值
;   _fm_memcmp_avx2 : AVX2，32 字节比较
;   fm_memcmp_scalar: 原逐字节实现，语义基准与兜底
; 说明见 docs/simd-optimization.md

global _fm_memcmp_sse2
global _fm_memcmp_avx2
global fm_memcmp_scalar

section .text
_fm_memcmp_sse2:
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
    or      r8d, 0xFFFF0000     ; 只保留低 16 位
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

_fm_memcmp_avx2:
    mov     rcx, rdx
    shr     rcx, 6
    jz      .less64
.loop64:                        ; 每轮 64 字节，vptest 一次判"整块是否全等"
    vmovdqu ymm0, [rdi]
    vmovdqu ymm1, [rdi+32]
    vmovdqu ymm2, [rsi]
    vmovdqu ymm3, [rsi+32]
    vpxor   ymm0, ymm0, ymm2    ; 差异字节在此非零
    vpxor   ymm1, ymm1, ymm3
    vpor    ymm0, ymm0, ymm1    ; 两块合成一份"有差异"位图
    vptest  ymm0, ymm0
    jnz     .diff64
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
.diff64:                        ; 差异只出现一次，这里按 32B 精确定位
    vmovdqu ymm0, [rdi]
    vmovdqu ymm1, [rsi]
    vpcmpeqb ymm0, ymm0, ymm1
    vpmovmskb r8d, ymm0
    cmp     r8d, -1
    jne     .diff32
    add     rdi, 32
    add     rsi, 32
    vmovdqu ymm0, [rdi]
    vmovdqu ymm1, [rsi]
    vpcmpeqb ymm0, ymm0, ymm1
    vpmovmskb r8d, ymm0         ; 前 32B 全等，则差异必在这一块
.diff32:
    vzeroupper
    not     r8d
    bsf     r8d, r8d
    movzx   eax, byte [rdi+r8]
    movzx   ecx, byte [rsi+r8]
    sub     eax, ecx
    ret

fm_memcmp_scalar:
    test    rdx, rdx
    jz      .seq
.sloop:
    movzx   eax, byte [rdi]
    movzx   ecx, byte [rsi]
    cmp     eax, ecx
    jne     .sdiff
    inc     rdi
    inc     rsi
    dec     rdx
    jnz     .sloop
.seq:
    xor     eax, eax
    ret
.sdiff:
    sub     eax, ecx
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
