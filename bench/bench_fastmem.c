/*
 * fastmem 吞吐基准
 *
 * 输出 CSV 行，便于机器比对：
 *   BENCH,<func>,<impl>,<size>,<MiB/s>
 *
 * impl 取值：
 *   dispatch  libfastmem 的公开入口（运行期分派后的实际实现）
 *   scalar    *_scalar 参考实现
 *   libc      glibc 同名函数
 *   avx2 / sse2 / erms  直接调内部实现，用于验证分派策略是否选对
 *
 * 目标是"看数量级"，不是精确 benchmark：每个数据点固定搬运约 48 MiB，
 * 小尺寸靠多次调用累计，因此结果对 CPU 频率和调度抖动不敏感。
 */

#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <time.h>

#include "fastmem.h"

/* 内部实现与诊断接口（不在公开头文件里） */
extern size_t _fm_strlen_sse2(const char *s);
extern size_t _fm_strlen_avx2(const char *s);
extern void *_fm_memcpy_sse2(void *dst, const void *src, size_t n);
extern void *_fm_memcpy_avx2(void *dst, const void *src, size_t n);
extern void *_fm_memcpy_erms(void *dst, const void *src, size_t n);
extern void *_fm_memchr_avx2(const void *s, int c, size_t n);
extern int _fm_memcmp_avx2(const void *a, const void *b, size_t n);
extern int _fm_strcmp_avx2(const char *a, const char *b);
extern int _fm_simd_level(void);

/* A/B 对照，都只进 bench 可执行文件、不进静态库：
 *   avx2_32B  64B 展开之前的 32B 主循环
 *   avx2_64mk 64B 展开的"两个 pmovmskb 合并成 64 位掩码"版本
 */
extern size_t _ab_strlen_avx2_32(const char *s);
extern void *_ab_memchr_avx2_32(const void *s, int c, size_t n);
extern int _ab_memcmp_avx2_32(const void *a, const void *b, size_t n);
extern int _ab_strcmp_avx2_32(const char *a, const char *b);
extern size_t _ab_strlen_avx2_64mk(const char *s);
extern void *_ab_memchr_avx2_64mk(const void *s, int c, size_t n);
extern int _ab_memcmp_avx2_64mk(const void *a, const void *b, size_t n);
extern int _ab_strcmp_avx2_64mk(const char *a, const char *b);

#define BUFSZ (65536 + 128)

static unsigned char g_src[BUFSZ];
static unsigned char g_dst[BUFSZ];
static char g_a[BUFSZ];
static char g_b[BUFSZ];

static volatile long long g_sink;

static long long now_ns(void)
{
    struct timespec ts;

    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (long long)ts.tv_sec * 1000000000LL + (long long)ts.tv_nsec;
}

static double mib_per_s(size_t bytes, long long reps, long long el_ns)
{
    double mib = (double)bytes * (double)reps / 1048576.0;

    if (el_ns <= 0)
        el_ns = 1;
    return mib / ((double)el_ns / 1e9);
}

/* 先跑一轮热身，再计时一轮；reps 由"每个点搬 48 MiB"推出 */
#define MEASURE(FUNC, IMPL, NBYTES, CALL)                                      \
    do {                                                                       \
        long long reps = (long long)((48u * 1024u * 1024u) / (unsigned)(NBYTES)) + 1; \
        long long i, t0, el;                                                   \
        if (reps > 20000000LL)                                                 \
            reps = 20000000LL;                                                 \
        for (i = 0; i < reps; i++) {                                           \
            CALL;                                                              \
        }                                                                      \
        t0 = now_ns();                                                         \
        for (i = 0; i < reps; i++) {                                           \
            CALL;                                                              \
        }                                                                      \
        el = now_ns() - t0;                                                    \
        printf("BENCH,%s,%s,%zu,%.1f\n", FUNC, IMPL, (size_t)(NBYTES),         \
               mib_per_s((size_t)(NBYTES), reps, el));                         \
    } while (0)

int main(void)
{
    static const size_t sizes[] = { 16, 64, 256, 1024, 4096, 65536 };
    size_t si, i;

    printf("# SIMD level: %d (1=scalar 2=sse2 3=avx2)\n", _fm_simd_level());
    printf("# func,impl,size,miB_s\n");

    for (i = 0; i < BUFSZ; i++) {
        g_src[i] = (unsigned char)('a' + (i % 26));
        g_dst[i] = 0x5a;
    }

    for (si = 0; si < sizeof(sizes) / sizeof(sizes[0]); si++) {
        size_t s = sizes[si];
        size_t clen = s - 1;   /* 字符串有效长度，最后 1 字节留给 NUL */

        for (i = 0; i < clen; i++) {
            g_a[i] = 'x';
            g_b[i] = 'x';
        }
        g_a[clen] = '\0';
        g_b[clen] = '\0';

        /* strlen：长度 clen 的串 */
        MEASURE("strlen", "dispatch", clen, (g_sink ^= (long long)fm_strlen(g_a)));
        MEASURE("strlen", "scalar", clen, (g_sink ^= (long long)fm_strlen_scalar(g_a)));
        MEASURE("strlen", "libc", clen, (g_sink ^= (long long)strlen(g_a)));
        MEASURE("strlen", "avx2", clen, (g_sink ^= (long long)_fm_strlen_avx2(g_a)));
        MEASURE("strlen", "avx2_64mk", clen, (g_sink ^= (long long)_ab_strlen_avx2_64mk(g_a)));
        MEASURE("strlen", "avx2_32B", clen, (g_sink ^= (long long)_ab_strlen_avx2_32(g_a)));

        /* memchr：找不存在的 0xff，走满扫最坏路径 */
        MEASURE("memchr", "dispatch", s, (g_sink ^= (long long)(fm_memchr(g_a, 0xff, s) != NULL)));
        MEASURE("memchr", "scalar", s, (g_sink ^= (long long)(fm_memchr_scalar(g_a, 0xff, s) != NULL)));
        MEASURE("memchr", "libc", s, (g_sink ^= (long long)(memchr(g_a, 0xff, s) != NULL)));
        MEASURE("memchr", "avx2", s, (g_sink ^= (long long)(_fm_memchr_avx2(g_a, 0xff, s) != NULL)));
        MEASURE("memchr", "avx2_64mk", s, (g_sink ^= (long long)(_ab_memchr_avx2_64mk(g_a, 0xff, s) != NULL)));
        MEASURE("memchr", "avx2_32B", s, (g_sink ^= (long long)(_ab_memchr_avx2_32(g_a, 0xff, s) != NULL)));

        /* memcmp：两段完全相同，走满比 */
        MEASURE("memcmp", "dispatch", s, (g_sink ^= (long long)fm_memcmp(g_a, g_b, s)));
        MEASURE("memcmp", "scalar", s, (g_sink ^= (long long)fm_memcmp_scalar(g_a, g_b, s)));
        MEASURE("memcmp", "libc", s, (g_sink ^= (long long)memcmp(g_a, g_b, s)));
        MEASURE("memcmp", "avx2", s, (g_sink ^= (long long)_fm_memcmp_avx2(g_a, g_b, s)));
        MEASURE("memcmp", "avx2_64mk", s, (g_sink ^= (long long)_ab_memcmp_avx2_64mk(g_a, g_b, s)));
        MEASURE("memcmp", "avx2_32B", s, (g_sink ^= (long long)_ab_memcmp_avx2_32(g_a, g_b, s)));

        /* strcmp：两个相同串 */
        MEASURE("strcmp", "dispatch", s, (g_sink ^= (long long)fm_strcmp(g_a, g_b)));
        MEASURE("strcmp", "scalar", s, (g_sink ^= (long long)fm_strcmp_scalar(g_a, g_b)));
        MEASURE("strcmp", "libc", s, (g_sink ^= (long long)strcmp(g_a, g_b)));
        MEASURE("strcmp", "avx2", s, (g_sink ^= (long long)_fm_strcmp_avx2(g_a, g_b)));
        MEASURE("strcmp", "avx2_64mk", s, (g_sink ^= (long long)_ab_strcmp_avx2_64mk(g_a, g_b)));
        MEASURE("strcmp", "avx2_32B", s, (g_sink ^= (long long)_ab_strcmp_avx2_32(g_a, g_b)));

        /* memcpy */
        MEASURE("memcpy", "dispatch", s, (g_sink ^= (long long)fm_memcpy(g_dst, g_src, s)));
        MEASURE("memcpy", "scalar", s, (g_sink ^= (long long)fm_memcpy_scalar(g_dst, g_src, s)));
        MEASURE("memcpy", "sse2", s, (g_sink ^= (long long)_fm_memcpy_sse2(g_dst, g_src, s)));
        MEASURE("memcpy", "avx2", s, (g_sink ^= (long long)_fm_memcpy_avx2(g_dst, g_src, s)));
        MEASURE("memcpy", "erms", s, (g_sink ^= (long long)_fm_memcpy_erms(g_dst, g_src, s)));
        MEASURE("memcpy", "libc", s, (g_sink ^= (long long)memcpy(g_dst, g_src, s)));

        /* memset */
        MEASURE("memset", "dispatch", s, (g_sink ^= (long long)fm_memset(g_dst, 0x77, s)));
        MEASURE("memset", "scalar", s, (g_sink ^= (long long)fm_memset_scalar(g_dst, 0x77, s)));
        MEASURE("memset", "libc", s, (g_sink ^= (long long)memset(g_dst, 0x77, s)));
    }

    /* 防止整段被优化掉 */
    if (g_sink == 0x12345678LL)
        printf("# sink %lld\n", g_sink);

    return 0;
}
