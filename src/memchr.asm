; Developer: Sreeraj
; GitHub: https://github.com/s-r-e-e-r-a-j
;
; 内部实现（由 src/dispatch.c 运行期分派）：
;   _fm_memchr_sse2 : SSE2，16 字节比较 + 标量尾
;   _fm_memchr_avx2 : AVX2，32 字节比较 + 标量尾
;   fm_memchr_scalar: 原逐字节实现，语义基准与兜底
; 说明见 docs/simd-optimization.md

global _fm_memchr_sse2
global _fm_memchr_avx2
global fm_memchr_scalar

section .text
_fm_memchr_sse2:
    test    rdx, rdx
    jz      .nf
    mov     rax, rdi
    movd    xmm0, esi
    punpcklbw xmm0, xmm0
    punpcklwd xmm0, xmm0
    pshufd  xmm0, xmm0, 0       ; 待查找字节广播到 16 字节
.loop16:
    cmp     rdx, 16
    jb      .tail
    movdqu  xmm1, [rax]
    pcmpeqb xmm1, xmm0
    pmovmskb ecx, xmm1
    test    ecx, ecx
    jnz     .hit
    add     rax, 16
    sub     rdx, 16
    jmp     .loop16
.hit:
    bsf     ecx, ecx
    add     rax, rcx
    ret
.tail:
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

_fm_memchr_avx2:
    test    rdx, rdx
    jz      .nf
    mov     rax, rdi
    vmovd   xmm0, esi
    vpbroadcastb ymm0, xmm0     ; 32 字节一份
.loop64:                        ; 每轮 64 字节，vptest 一次判两块是否都没有命中
    cmp     rdx, 64
    jb      .loop32
    vmovdqu ymm1, [rax]
    vmovdqu ymm2, [rax+32]
    vpcmpeqb ymm1, ymm1, ymm0
    vpcmpeqb ymm2, ymm2, ymm0
    vpor    ymm1, ymm1, ymm2    ; 0xFF 字节取或，任一命中都会留下非零位
    vptest  ymm1, ymm1
    jnz     .hit64
    add     rax, 64
    sub     rdx, 64
    jmp     .loop64
.hit64:                         ; 命中只出现一次，这里按 32B 精确定位
    vmovdqu ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .hit32
    add     rax, 32
    vmovdqu ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1         ; 前 32B 未命中，则命中必在这一块
    bsf     ecx, ecx
    add     rax, rcx
    vzeroupper
    ret
.loop32:
    cmp     rdx, 32
    jb      .tail
    vmovdqu ymm1, [rax]
    vpcmpeqb ymm1, ymm1, ymm0
    vpmovmskb ecx, ymm1
    test    ecx, ecx
    jnz     .hit32
    add     rax, 32
    sub     rdx, 32
    jmp     .loop32
.hit32:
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

fm_memchr_scalar:
    test    rdx, rdx
    jz      .snf
.sloop:
    cmp     byte [rdi], sil
    je      .sfound
    inc     rdi
    dec     rdx
    jnz     .sloop
.snf:
    xor     eax, eax
    ret
.sfound:
    mov     rax, rdi
    ret

section .note.GNU-stack noalloc noexec nowrite progbits
