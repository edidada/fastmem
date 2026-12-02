/*
 * examples/simd 的对比测试：
 * 1) 语义等价：SSE2 / AVX2 版本必须和标量版、libc 结果一致（随机长度 + 随机对齐）；
 * 2) 页边界：strlen 在字符串贴近页尾时不能越页读崩；
 * 3) 吞吐基准：64 KiB 大块拷贝的 MB/s，仅打印参考值，不做门禁。
 */

#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#if defined(__linux__)
#include <sys/mman.h>
#endif

#include "fastmem.h"

/* examples/simd/*.asm 导出的符号 */
size_t fm_strlen_sse2(const char *s);
size_t fm_strlen_avx2(const char *s);
void  *fm_memcpy_sse2(void *dst, const void *src, size_t n);
void  *fm_memcpy_avx2(void *dst, const void *src, size_t n);
void  *fm_memset_sse2(void *s, int c, size_t n);
int    fm_memcmp_sse2(const void *a, const void *b, size_t n);

static int g_checks = 0;
static int g_failed = 0;

#define CHECK(cond)                                                       \
    do {                                                                  \
        g_checks++;                                                       \
        if (!(cond)) {                                                    \
            g_failed++;                                                   \
            printf("FAIL  line %d: %s\n", __LINE__, #cond);               \
        }                                                                 \
    } while (0)

static int has_avx2(void)
{
#if defined(__GNUC__) && (defined(__x86_64__) || defined(__i386__))
    return __builtin_cpu_supports("avx2") ? 1 : 0;
#else
    return 0;
#endif
}

/* ----------------------------- strlen ----------------------------- */

static void test_strlen(char *buf, size_t bufsz, int avx2)
{
    size_t len, off;

    for (len = 0; len <= 300; len += 1) {
        for (off = 0; off < 16; off += 5) {
            char *s = buf + off;

            if (off + len + 1 >= bufsz)
                continue;

            memset(buf, 'a', bufsz);
            s[len] = '\0';

            CHECK(fm_strlen_sse2(s) == len);
            if (avx2)
                CHECK(fm_strlen_avx2(s) == len);
        }
    }
}

static void test_strlen_page_tail(int avx2)
{
#if defined(__linux__)
    unsigned char *base;
    size_t off;

    base = (unsigned char *)mmap(NULL, 8192, PROT_READ | PROT_WRITE,
                                 MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (base == MAP_FAILED) {
        printf("skip 页边界测试（mmap 失败）\n");
        return;
    }
    /* 第二页设为不可访问，任何越页读都会立刻 SIGSEGV */
    if (mprotect(base + 4096, 4096, PROT_NONE) != 0) {
        printf("skip 页边界测试（mprotect 失败）\n");
        munmap(base, 8192);
        return;
    }

    for (off = 1; off <= 121; off += 8) {
        size_t len = 4096 - off;
        unsigned char *s = base + len;

        memset(base, 'x', 4096);
        s[0] = '\0';                   /* 字符串正好结束在页边界前 1 字节 */

        CHECK(fm_strlen_sse2(s) == 0);
        if (avx2)
            CHECK(fm_strlen_avx2(s) == 0);
    }
    munmap(base, 8192);
#else
    (void)avx2;
#endif
}

/* ----------------------------- memcpy ----------------------------- */

static void test_memcpy(char *dst, const char *src, size_t sz, int avx2)
{
    size_t n, doff, soff;

    for (n = 0; n <= 300; n += 1) {
        for (doff = 0; doff < 16; doff += 7) {
            for (soff = 0; soff < 16; soff += 9) {
                if (doff + n >= sz || soff + n >= sz)
                    continue;

                memset(dst, 0x5a, sz);
                CHECK(fm_memcpy_sse2(dst + doff, src + soff, n) == dst + doff);
                CHECK(memcmp(dst + doff, src + soff, n) == 0);
                CHECK(fm_memcpy_scalar(dst + doff, src + soff, n) == dst + doff);

                if (avx2) {
                    memset(dst, 0x5a, sz);
                    CHECK(fm_memcpy_avx2(dst + doff, src + soff, n) == dst + doff);
                    CHECK(memcmp(dst + doff, src + soff, n) == 0);
                }
            }
        }
    }
}

/* ----------------------------- memset ----------------------------- */

static void test_memset(char *buf, size_t sz)
{
    size_t n, off;
    static const int values[] = {0x00, 0x7f, 0xff, 0x41};

    for (n = 0; n <= 300; n += 1) {
        for (off = 0; off < 16; off += 5) {
            size_t vi;

            if (off + n >= sz)
                continue;

            for (vi = 0; vi < sizeof(values) / sizeof(values[0]); vi++) {
                unsigned char *p = (unsigned char *)buf + off;
                unsigned char expect[320];
                size_t i;
                int ok = 1;

                if (n > sizeof(expect))
                    continue;

                memset(expect, values[vi], n);
                memset(buf, 0x5a, sz);
                CHECK(fm_memset_sse2(p, values[vi], n) == (void *)p);

                for (i = 0; i < n; i++)
                    if (p[i] != expect[i])
                        ok = 0;
                CHECK(ok);
                if (n < sz - off)
                    CHECK(p[n] == 0x5a);   /* 不能写越界 */
            }
        }
    }
}

/* ----------------------------- memcmp ----------------------------- */

static void test_memcmp(char *a, char *b, size_t sz)
{
    size_t n, pos;

    for (n = 0; n <= 300; n += 3) {
        if (n >= sz)
            continue;

        memset(a, 'k', sz);
        memset(b, 'k', sz);

        CHECK(fm_memcmp_sse2(a, b, n) == 0);

        for (pos = 0; pos < n; pos += 11) {
            int libc_sign, simd_sign;

            b[pos] = 'm';                       /* a < b */
            libc_sign = memcmp(a, b, n);
            simd_sign = fm_memcmp_sse2(a, b, n);
            CHECK((libc_sign < 0) == (simd_sign < 0));
            CHECK((libc_sign == 0) == (simd_sign == 0));

            b[pos] = 'i';                       /* a > b */
            libc_sign = memcmp(a, b, n);
            simd_sign = fm_memcmp_sse2(a, b, n);
            CHECK((libc_sign > 0) == (simd_sign > 0));

            b[pos] = 'k';
        }
    }
}

/* ----------------------------- 基准 ----------------------------- */

static double now_sec(void)
{
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + (double)ts.tv_nsec / 1e9;
}

typedef void *(*cpy_fn)(void *, const void *, size_t);

static double bench(cpy_fn fn, const void *src, void *dst, size_t n, int rounds)
{
    double t0, t1;
    int i;
    static volatile unsigned char g_sink;

    t0 = now_sec();
    for (i = 0; i < rounds; i++) {
        fn(dst, src, n);
        g_sink ^= ((unsigned char *)dst)[i & 63];
    }
    t1 = now_sec();
    return (t1 - t0 > 0) ? ((double)n * rounds) / (t1 - t0) / (1024.0 * 1024.0) : 0.0;
}

static void run_bench(int avx2)
{
    const size_t n = 64 * 1024;
    const int rounds = 400;
    unsigned char *src = malloc(n);
    unsigned char *dst = malloc(n);

    if (!src || !dst) {
        printf("skip 基准测试（内存不足）\n");
        free(src);
        free(dst);
        return;
    }
    memset(src, 0x33, n);

    printf("BENCH memcpy 64KiB (MiB/s, 仅供参考):\n");
    printf("  scalar = %8.1f\n", bench(fm_memcpy_scalar, src, dst, n, rounds));
    printf("  sse2   = %8.1f\n", bench(fm_memcpy_sse2, src, dst, n, rounds));
    if (avx2)
        printf("  avx2   = %8.1f\n", bench(fm_memcpy_avx2, src, dst, n, rounds));
    printf("  libc   = %8.1f\n", bench(memcpy, src, dst, n, rounds));

    free(src);
    free(dst);
}

int main(void)
{
    int avx2 = has_avx2();
    char *buf_a = malloc(1024);
    char *buf_b = malloc(1024);

    if (!buf_a || !buf_b) {
        printf("内存分配失败\n");
        return 1;
    }

    printf("== fastmem SIMD 示例测试（AVX2: %s）==\n", avx2 ? "可用" : "不可用/跳过");

    test_strlen(buf_a, 512, avx2);
    test_strlen_page_tail(avx2);
    test_memcpy(buf_a, buf_b, 512, avx2);
    test_memset(buf_a, 512);
    test_memcmp(buf_a, buf_b, 512);

    run_bench(avx2);

    printf("checks=%d failed=%d\n", g_checks, g_failed);
    printf("RESULT: %s\n", g_failed == 0 ? "PASS" : "FAIL");

    free(buf_a);
    free(buf_b);
    return g_failed == 0 ? 0 : 1;
}
