/*
 * fastmem 的运行期 SIMD 分派层
 *
 * x86-64 基线指令集只有 SSE2，AVX2 必须运行期检测；这里用 GCC 的
 * __builtin_cpu_supports("avx2") 在构造函数里选一次实现，之后每个调用只多一次
 * 间接跳转，避免在热路径里反复读 CPUID。
 *
 * 公开符号仍是 fm_strlen / fm_memcpy / ... ，汇编实现改名为下划线开头的
 * _fm_*_sse2 / _fm_*_avx2，不进入公开 API（否则用户在非 AVX2 机器上调用会 SIGILL）。
 * 说明见 docs/simd-optimization.md 第 5 节。
 */

#include <stddef.h>
#include "fastmem.h"

#if defined(__x86_64__) || defined(__i386__)
#include <cpuid.h>          /* __get_cpuid / __cpuid_count，GCC 与 Clang 都提供 */
#endif

/* ERMS（rep movsb 硬件加速）之上再切 rep movsb 的尺寸门槛 */
#define FASTMEM_ERMS_THRESHOLD 4096

/* 内部汇编实现 */
extern size_t _fm_strlen_sse2(const char *s);
extern size_t _fm_strlen_avx2(const char *s);

extern void *_fm_memcpy_sse2(void *dst, const void *src, size_t n);
extern void *_fm_memcpy_avx2(void *dst, const void *src, size_t n);
extern void *_fm_memcpy_erms(void *dst, const void *src, size_t n);

extern void *_fm_memset_sse2(void *s, int c, size_t n);
extern void *_fm_memset_avx2(void *s, int c, size_t n);

extern void *_fm_memchr_sse2(const void *s, int c, size_t n);
extern void *_fm_memchr_avx2(const void *s, int c, size_t n);

extern int _fm_memcmp_sse2(const void *a, const void *b, size_t n);
extern int _fm_memcmp_avx2(const void *a, const void *b, size_t n);

extern int _fm_strcmp_sse2(const char *a, const char *b);
extern int _fm_strcmp_avx2(const char *a, const char *b);

typedef size_t (*strlen_fn)(const char *);
typedef void *(*memcpy_fn)(void *, const void *, size_t);
typedef void *(*memset_fn)(void *, int, size_t);
typedef void *(*memchr_fn)(const void *, int, size_t);
typedef int (*memcmp_fn)(const void *, const void *, size_t);
typedef int (*strcmp_fn)(const char *, const char *);

/* 默认实现 = SSE2（x86-64 必有），构造函数里再按 CPU 能力升级 */
static strlen_fn g_strlen = _fm_strlen_sse2;
static memcpy_fn g_memcpy = _fm_memcpy_sse2;
static memset_fn g_memset = _fm_memset_sse2;
static memchr_fn g_memchr = _fm_memchr_sse2;
static memcmp_fn g_memcmp = _fm_memcmp_sse2;
static strcmp_fn g_strcmp = _fm_strcmp_sse2;

/* 1 = 标量兜底（非 x86），2 = SSE2，3 = AVX2 */
static int g_level = 1;

/* ERMS：CPUID leaf 7 / EBX bit 9，表示 rep movsb 有硬件加速 */
static int g_erms = 0;

#if defined(__x86_64__) || defined(__i386__)
static int fm_cpu_has_erms(void)
{
    unsigned int eax, ebx, ecx, edx;

    if (__get_cpuid_max(0, NULL) < 7)
        return 0;
    __cpuid_count(7, 0, eax, ebx, ecx, edx);
    return (int)((ebx >> 9) & 1u);
}
#endif

__attribute__((constructor))
static void fm_dispatch_init(void)
{
#if defined(__x86_64__) || defined(__i386__)
    g_level = 2;
    __builtin_cpu_init();
    g_erms = fm_cpu_has_erms();
    if (__builtin_cpu_supports("avx2")) {
        g_strlen = _fm_strlen_avx2;
        g_memcpy = _fm_memcpy_avx2;
        g_memset = _fm_memset_avx2;
        g_memchr = _fm_memchr_avx2;
        g_memcmp = _fm_memcmp_avx2;
        g_strcmp = _fm_strcmp_avx2;
        g_level = 3;
    }
#else
    /* 非 x86 平台：改用标量实现，仍然保证语义正确 */
    g_strlen = fm_strlen_scalar;
    g_memcpy = fm_memcpy_scalar;
    g_memset = fm_memset_scalar;
    g_memchr = fm_memchr_scalar;
    g_memcmp = fm_memcmp_scalar;
    g_strcmp = fm_strcmp_scalar;
    g_level = 1;
#endif
}

/* 内部诊断用：测试里打印实际选中的实现 */
int _fm_simd_level(void)
{
    return g_level;
}

/* 内部诊断用：ERMS 是否可用（0/1） */
int _fm_has_erms(void)
{
    return g_erms;
}

size_t fm_strlen(const char *s)
{
    return g_strlen(s);
}

void *fm_memcpy(void *dst, const void *src, size_t n)
{
    /* 大块且 CPU 支持 ERMS 时交给 rep movsb，小块仍走向量循环 */
    if (g_erms && n >= FASTMEM_ERMS_THRESHOLD)
        return _fm_memcpy_erms(dst, src, n);
    return g_memcpy(dst, src, n);
}

void *fm_memset(void *s, int c, size_t n)
{
    g_memset(s, c, n);
    return s;
}

void *fm_memchr(const void *s, int c, size_t n)
{
    return g_memchr(s, c, n);
}

int fm_memcmp(const void *a, const void *b, size_t n)
{
    return g_memcmp(a, b, n);
}

int fm_strcmp(const char *a, const char *b)
{
    return g_strcmp(a, b);
}
