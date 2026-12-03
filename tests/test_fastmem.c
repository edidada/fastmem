/*
 * fastmem 单元测试
 *
 * 覆盖静态库 libfastmem.a 中一批行为与 libc 对齐的核心函数：
 * 字符串长度/比较/拷贝/拼接/查找、内存拷贝/填充/比较/清零/重叠移动、
 * 对齐运算与批量填充。任何一个断言失败都会让进程以非 0 退出码结束，
 * 从而让 CI 判定失败。
 */

#include <stdint.h>
#include <stdio.h>
#include <string.h>

#include "fastmem.h"

/* 内部诊断接口：返回运行期实际选中的 SIMD 档位（1=标量 2=SSE2 3=AVX2） */
extern int _fm_simd_level(void);
/* 内部诊断接口：ERMS（rep movsb 硬件加速）是否可用 */
extern int _fm_has_erms(void);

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

/* ------------------------------ 字符串 ------------------------------ */

static void test_strlen(void)
{
    CHECK(fm_strlen("") == 0);
    CHECK(fm_strlen("hello") == 5);
    CHECK(fm_strlen("a") == 1);
}

static void test_strnlen(void)
{
    CHECK(fm_strnlen("hello", 3) == 3);
    CHECK(fm_strnlen("hello", 10) == 5);
    CHECK(fm_strnlen("hello", 0) == 0);
}

static void test_strcmp(void)
{
    CHECK(fm_strcmp("abc", "abc") == 0);
    CHECK(fm_strcmp("", "") == 0);
    CHECK(fm_strcmp("abc", "abd") < 0);
    CHECK(fm_strcmp("abd", "abc") > 0);
    CHECK(fm_strcmp("abc", "ab") > 0);
}

static void test_strncmp(void)
{
    CHECK(fm_strncmp("abc", "abd", 2) == 0);
    CHECK(fm_strncmp("abc", "abd", 3) < 0);
    CHECK(fm_strncmp("abc", "abd", 0) == 0);
    CHECK(fm_strncmp("abc", "abc", 10) == 0);
}

static void test_strcpy(void)
{
    char buf[32];

    memset(buf, 0x5a, sizeof(buf));
    fm_strcpy(buf, "hello");
    CHECK(strcmp(buf, "hello") == 0);

    fm_strcpy(buf, "");
    CHECK(buf[0] == '\0');
}

static void test_strcat(void)
{
    char buf[32];

    strcpy(buf, "foo");
    CHECK(fm_strcat(buf, "bar") == buf);
    CHECK(strcmp(buf, "foobar") == 0);

    strcpy(buf, "");
    fm_strcat(buf, "tail");
    CHECK(strcmp(buf, "tail") == 0);
}

static void test_strchr_strrchr(void)
{
    const char *s = "hello";

    CHECK(fm_strchr(s, 'l') == s + 2);
    CHECK(fm_strchr(s, 'h') == s);
    CHECK(fm_strchr(s, 'z') == NULL);
    CHECK(fm_strchr(s, '\0') == s + 5);

    CHECK(fm_strrchr(s, 'l') == s + 3);
    CHECK(fm_strrchr(s, 'h') == s);
    CHECK(fm_strrchr(s, 'z') == NULL);
}

static void test_strstr(void)
{
    const char *hay = "hello world";

    CHECK(fm_strstr(hay, "world") == hay + 6);
    CHECK(fm_strstr(hay, "hello") == hay);
    CHECK(fm_strstr(hay, "xyz") == NULL);
    CHECK(fm_strstr(hay, "") == hay);
}

static void test_strrev(void)
{
    char odd[] = "abcde";
    char even[] = "abcd";
    char one[] = "a";
    char empty[] = "";

    CHECK(fm_strrev(odd) == odd);
    CHECK(strcmp(odd, "edcba") == 0);

    fm_strrev(even);
    CHECK(strcmp(even, "dcba") == 0);

    fm_strrev(one);
    CHECK(strcmp(one, "a") == 0);

    fm_strrev(empty);
    CHECK(strcmp(empty, "") == 0);
}

static void test_case_convert(void)
{
    char s[] = "Hello World 123";

    CHECK(fm_strtoupper(s) == s);
    CHECK(strcmp(s, "HELLO WORLD 123") == 0);

    fm_strtolower(s);
    CHECK(strcmp(s, "hello world 123") == 0);
}

/* -------------------------------- 内存 -------------------------------- */

static void test_memcpy(void)
{
    unsigned char src[8] = {1, 2, 3, 4, 5, 6, 7, 8};
    unsigned char dst[8] = {0};

    CHECK(fm_memcpy(dst, src, sizeof(src)) == dst);
    CHECK(memcmp(dst, src, sizeof(src)) == 0);

    /* n == 0 时不应改动目标 */
    dst[0] = 0xAA;
    fm_memcpy(dst, src, 0);
    CHECK(dst[0] == 0xAA);
}

static void test_memset_bzero(void)
{
    unsigned char buf[16];
    size_t i;
    int all_set = 1;

    fm_memset(buf, 0xAB, sizeof(buf));
    for (i = 0; i < sizeof(buf); i++)
        if (buf[i] != 0xAB)
            all_set = 0;
    CHECK(all_set);

    memset(buf, 0x11, sizeof(buf));
    fm_bzero(buf, sizeof(buf));
    all_set = 1;
    for (i = 0; i < sizeof(buf); i++)
        if (buf[i] != 0)
            all_set = 0;
    CHECK(all_set);
}

static void test_memcmp(void)
{
    unsigned char a[6] = {1, 2, 3, 4, 5, 6};
    unsigned char b[6] = {1, 2, 3, 4, 5, 6};
    unsigned char c[6] = {1, 2, 3, 4, 5, 7};

    CHECK(fm_memcmp(a, b, sizeof(a)) == 0);
    CHECK(fm_memcmp(a, c, sizeof(a)) < 0);
    CHECK(fm_memcmp(c, a, sizeof(a)) > 0);
    CHECK(fm_memcmp(a, c, 5) == 0);
    CHECK(fm_memcmp(a, c, 0) == 0);
}

static void test_memchr(void)
{
    unsigned char buf[6] = {0x10, 0x20, 0x30, 0x20, 0x40, 0x50};

    CHECK(fm_memchr(buf, 0x20, sizeof(buf)) == buf + 1);
    CHECK(fm_memchr(buf, 0x50, sizeof(buf)) == buf + 5);
    CHECK(fm_memchr(buf, 0x50, 5) == NULL);
    CHECK(fm_memchr(buf, 0x99, sizeof(buf)) == NULL);
    CHECK(fm_memchr(buf, 0x99, 0) == NULL);
}

static void test_memmove_overlap(void)
{
    char right[16];
    char left[16];

    /* 目标位于源之后：需要从后向前拷贝 */
    memset(right, 0, sizeof(right));
    memcpy(right, "abcdefghij", 10);
    CHECK(fm_memmove(right + 2, right, 10) == right + 2);
    CHECK(memcmp(right, "ababcdefghij", 12) == 0);

    /* 目标位于源之前：需要从前向后拷贝 */
    memset(left, 0, sizeof(left));
    memcpy(left, "0123456789", 10);
    CHECK(fm_memmove(left, left + 4, 6) == left);
    CHECK(memcmp(left, "4567896789", 10) == 0);
}

static void test_memswap(void)
{
    uint32_t a = 0xDEADBEEF, b = 0x01234567;
    unsigned char x[4] = {1, 2, 3, 4};
    unsigned char y[4] = {9, 8, 7, 6};

    fm_memswap(&a, &b, sizeof(a));
    CHECK(a == 0x01234567 && b == 0xDEADBEEF);

    fm_memswap(x, y, sizeof(x));
    CHECK(x[0] == 9 && x[3] == 6 && y[0] == 1 && y[3] == 4);
}

static void test_memset16(void)
{
    uint16_t buf[4] = {0, 0, 0, 0};
    size_t i;
    int ok = 1;

    fm_memset16(buf, 0xBEEF, 4);
    for (i = 0; i < 4; i++)
        if (buf[i] != 0xBEEF)
            ok = 0;
    CHECK(ok);
}

/* ------------------------------ 工具函数 ------------------------------ */

static void test_align_up(void)
{
    CHECK(fm_align_up(5, 8) == 8);
    CHECK(fm_align_up(8, 8) == 8);
    CHECK(fm_align_up(17, 16) == 32);
    CHECK(fm_align_up(0, 8) == 0);
    CHECK(fm_align_up(1, 1) == 1);
}

/* ------------------- SIMD 实现与标量参考实现的一致性 ------------------- */

static void test_simd_vs_scalar(void)
{
    unsigned char src[256];
    unsigned char a[256];
    unsigned char b[256];
    size_t n, i;

    for (i = 0; i < sizeof(src); i++)
        src[i] = (unsigned char)(1u + ((i * 37u + 11u) & 0x7fu));   /* 1..128，不含 0 */

    for (n = 0; n <= 160; n++) {
        char s1[192], s2[192];

        /* strlen：SSE2 版必须和标量版给出同一个长度 */
        memcpy(s1, src, n);
        s1[n] = '\0';
        memcpy(s2, s1, n + 1);
        CHECK(fm_strlen(s1) == n);
        CHECK(fm_strlen_scalar(s2) == n);
        CHECK(fm_strlen(s1) == fm_strlen_scalar(s2));

        /* memcpy：SSE2 版和标量版写出的内容必须逐字节相同 */
        memset(a, 0xa5, sizeof(a));
        memset(b, 0xa5, sizeof(b));
        CHECK(fm_memcpy(a, src, n) == a);
        CHECK(fm_memcpy_scalar(b, src, n) == b);
        CHECK(memcmp(a, b, sizeof(a)) == 0);
        CHECK(memcmp(a, src, n) == 0);

        /* memset：同上，且不能写越界 */
        memset(a, 0xa5, sizeof(a));
        memset(b, 0xa5, sizeof(b));
        CHECK(fm_memset(a, 0x3c, n) == a);
        CHECK(fm_memset_scalar(b, 0x3c, n) == b);
        CHECK(memcmp(a, b, sizeof(a)) == 0);
        if (n < sizeof(a))
            CHECK(a[n] == 0xa5);
    }

    /* 大块 memcpy：n >= 4096 且 CPU 支持 ERMS 时会走 rep movsb 路径，
       结果仍必须与标量版逐字节一致，且不能越过 n 字节写入 */
    {
        static unsigned char big_src[20032];
        static unsigned char big_a[20032];
        static unsigned char big_b[20032];
        size_t big_n, off;

        for (i = 0; i < sizeof(big_src); i++)
            big_src[i] = (unsigned char)(1u + (i % 251u));

        for (off = 0; off < 4; off++) {
            for (big_n = 4096; big_n <= 16384; big_n += 4096) {
                memset(big_a, 0xee, sizeof(big_a));
                memset(big_b, 0xee, sizeof(big_b));
                CHECK(fm_memcpy(big_a + off, big_src, big_n) == big_a + off);
                CHECK(fm_memcpy_scalar(big_b + off, big_src, big_n) == big_b + off);
                CHECK(memcmp(big_a, big_b, sizeof(big_a)) == 0);
                if (off + big_n < sizeof(big_a))
                    CHECK(big_a[off + big_n] == 0xee);
            }
        }
    }

    /* 长串 / 长比较：让 64B 主循环真正转多轮，而不是只走尾部 */
    {
        static char long_s[5000];
        static char long_t[5000];
        size_t l;

        for (l = 0; l < 4096; l++) {
            long_s[l] = 'y';
            long_t[l] = 'y';
        }

        for (l = 0; l < 4096; l += 137) {
            long_s[l] = '\0';
            CHECK(fm_strlen(long_s) == l);
            CHECK(fm_strlen_scalar(long_s) == l);
            CHECK(fm_memchr(long_s, 'z', l) == NULL);
            CHECK(fm_memchr_scalar(long_s, 'z', l) == NULL);
            long_s[l] = 'y';
        }

        CHECK(fm_strlen(long_s) == 4096);
        CHECK(fm_strlen_scalar(long_t) == 4096);

        CHECK(fm_memcmp(long_s, long_t, 4096) == 0);
        CHECK(fm_memcmp_scalar(long_s, long_t, 4096) == 0);
        CHECK(fm_strcmp(long_s, long_t) == 0);
        CHECK(fm_strcmp_scalar(long_s, long_t) == 0);

        long_t[3000] = 'z';
        CHECK(fm_memcmp(long_s, long_t, 4096) < 0);
        CHECK(fm_memcmp_scalar(long_s, long_t, 4096) < 0);
        CHECK(fm_strcmp(long_s, long_t) < 0);
        CHECK(fm_strcmp_scalar(long_s, long_t) < 0);
        long_t[3000] = 'y';

        CHECK(fm_memcmp(long_s, long_t, 4096) == 0);
        CHECK(fm_strcmp(long_s, long_t) == 0);
    }

    /* 停止字节落在 64B 轮次的第二块（偏移 32..63）：合并判定之后必须精确重算，
       否则 NUL / 差异会定位到错误的半块。同时覆盖首块尾部与跨块边界。 */
    {
        char p[200], q[200];

        for (i = 0; i < sizeof(p); i++)
            p[i] = 'k';
        memcpy(q, p, sizeof(q));

        for (n = 31; n <= 70; n++) {
            p[n] = '\0';
            CHECK(fm_strlen(p) == n);
            CHECK(fm_strlen_scalar(p) == n);
            CHECK(fm_memchr(p, 'z', n + 1) == NULL);
            CHECK(fm_memchr_scalar(p, 'z', n + 1) == NULL);
            CHECK(fm_strcmp(p, q) < 0);
            CHECK(fm_strcmp_scalar(p, q) < 0);
            p[n] = 'k';
        }

        for (n = 32; n < 96; n++) {
            q[n] = 'm';                     /* 'k' < 'm'，恒为负 */
            CHECK(fm_memcmp(p, q, 128) < 0);
            CHECK(fm_memcmp_scalar(p, q, 128) < 0);
            CHECK(fm_strcmp(p, q) < 0);
            CHECK(fm_strcmp_scalar(p, q) < 0);
            q[n] = 'k';
        }

        /* 非对齐起点：AVX2 路径靠前导标量推进到 32B 对齐 */
        p[sizeof(p) - 1] = '\0';
        q[sizeof(q) - 1] = '\0';
        for (n = 1; n <= 7; n++) {
            CHECK(fm_strlen(p + n) == (size_t)(sizeof(p) - 1 - n));
            CHECK(fm_strlen_scalar(p + n) == (size_t)(sizeof(p) - 1 - n));
            CHECK(fm_strcmp(p + n, q + n) == 0);
            CHECK(fm_strcmp_scalar(p + n, q + n) == 0);
            CHECK(fm_memcmp(p + n, q + n, sizeof(p) - n) == 0);
        }
    }
}

/* ------------- memchr / memcmp / strcmp：分派实现 vs 标量参考 ------------- */

static void test_search_compare_vs_scalar(void)
{
    unsigned char buf[600];
    unsigned char dup[600];
    char s1[600], s2[600];
    size_t n, i;

    for (i = 0; i < sizeof(buf); i++) {
        buf[i] = (unsigned char)(1u + ((i * 13u + 7u) % 200u));   /* 1..200，不含 0 */
        dup[i] = buf[i];
    }

    for (n = 0; n <= 512; n++) {
        /* memchr：命中（0x7f 在数据里）与未命中（0xff 不在）都要与标量一致 */
        CHECK(fm_memchr(buf, 0x7f, n) == fm_memchr_scalar(buf, 0x7f, n));
        CHECK(fm_memchr(buf, 0xff, n) == fm_memchr_scalar(buf, 0xff, n));

        /* memcmp：全等 / 前 n 字节内出现差异时符号一致 */
        CHECK(fm_memcmp(buf, dup, n) == 0);
        CHECK(fm_memcmp_scalar(buf, dup, n) == 0);
        if (n > 0) {
            dup[n - 1] ^= 0x01;
            CHECK((fm_memcmp(buf, dup, n) < 0) == (fm_memcmp_scalar(buf, dup, n) < 0));
            CHECK((fm_memcmp(buf, dup, n) > 0) == (fm_memcmp_scalar(buf, dup, n) > 0));
            dup[n - 1] ^= 0x01;
        }

        /* strcmp：等长两串、以及末字节改一位后的符号 */
        memcpy(s1, buf, n);
        s1[n] = '\0';
        memcpy(s2, s1, n + 1);
        CHECK(fm_strcmp(s1, s2) == 0);
        CHECK(fm_strcmp_scalar(s1, s2) == 0);
        if (n > 0) {
            s2[n - 1] ^= 0x01;
            CHECK((fm_strcmp(s1, s2) < 0) == (fm_strcmp_scalar(s1, s2) < 0));
            CHECK((fm_strcmp(s1, s2) > 0) == (fm_strcmp_scalar(s1, s2) > 0));
            s2[n - 1] ^= 0x01;
        }
    }

    /* 前缀关系与空串 */
    CHECK(fm_strcmp("abc", "abcd") < 0);
    CHECK(fm_strcmp("abcd", "abc") > 0);
    CHECK(fm_strcmp("", "") == 0);
    CHECK(fm_strcmp("", "a") < 0);

    /* 分派层确实选了 SIMD 实现（CI 跑在 x86-64 上） */
    CHECK(_fm_simd_level() >= 2);
}

/* -------------------------------- 主流程 -------------------------------- */

int main(void)
{
    printf("== fastmem 单元测试 ==\n");
    printf("SIMD level: %d (1=scalar 2=sse2 3=avx2), ERMS: %d\n",
           _fm_simd_level(), _fm_has_erms());

    test_strlen();
    test_strnlen();
    test_strcmp();
    test_strncmp();
    test_strcpy();
    test_strcat();
    test_strchr_strrchr();
    test_strstr();
    test_strrev();
    test_case_convert();

    test_memcpy();
    test_memset_bzero();
    test_memcmp();
    test_memchr();
    test_memmove_overlap();
    test_memswap();
    test_memset16();

    test_align_up();

    test_simd_vs_scalar();
    test_search_compare_vs_scalar();

    printf("checks=%d failed=%d\n", g_checks, g_failed);
    if (g_failed == 0)
        printf("RESULT: PASS\n");
    else
        printf("RESULT: FAIL\n");

    return g_failed == 0 ? 0 : 1;
}
