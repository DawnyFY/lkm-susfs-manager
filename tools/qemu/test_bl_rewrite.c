#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "../../source/upstream-lkm/kernel/bl_hide_rewrite.h"

static int tests;
static void expect(const char *in, const char *out, int lines)
{
    unsigned char data[2049];
    size_t n = strlen(in);
    memset(data, 0xa5, sizeof(data));
    memcpy(data, in, n);
    assert(bl_hide_rewrite((char *)data, &n, sizeof(data)-1, lines) >= 0);
    assert(n == strlen(out) && !memcmp(data, out, n));
    assert(data[2048] == 0xa5);
    assert(bl_hide_rewrite((char *)data, &n, sizeof(data)-1, lines) >= 0);
    assert(n == strlen(out) && !memcmp(data, out, n));
    tests++;
}

int main(void)
{
    expect("", "", 0);
    expect("console=ttyAMA0 foo=bar\n", "console=ttyAMA0 foo=bar\n", 0);
    expect("androidboot.verifiedbootstate=orange androidboot.flash.locked=0 androidboot.vbmeta.device_state=unlocked\n",
           "androidboot.verifiedbootstate=green androidboot.flash.locked=1 androidboot.vbmeta.device_state=locked\n", 0);
    expect("androidboot.verifiedbootstate=red androidboot.device_state=unlocked",
           "androidboot.verifiedbootstate=green androidboot.device_state=locked", 0);
    expect("androidboot.flash.locked=0 androidboot.flash.locked=0",
           "androidboot.flash.locked=1 androidboot.flash.locked=1", 0);
    expect("androidboot.vbmeta.device_state = \"unlocked\"\nkeep = \"hi there\"\n",
           "androidboot.vbmeta.device_state = \"locked\"\nkeep = \"hi there\"\n", 1);
    expect("\tandroidboot.verifiedbootstate\t=\t\"red\"  \n",
           "\tandroidboot.verifiedbootstate\t=\t\"green\"  \n", 1);
    expect("androidboot.flash.locked = \"0\"", "androidboot.flash.locked = \"1\"", 1);
    expect("androidboot.flash.locked_extra=0 xandroidboot.flash.locked=0",
           "androidboot.flash.locked_extra=0 xandroidboot.flash.locked=0", 0);
    expect("foo=\"androidboot.flash.locked=0\"", "foo=\"androidboot.flash.locked=0\"", 0);
    expect("androidboot.flash.locked=\"0\"", "androidboot.flash.locked=\"1\"", 0);
    expect("androidboot.flash.locked=\"broken", "androidboot.flash.locked=\"broken", 0);
    expect("androidboot.flash.locked = \"0\", \"1\"\n",
           "androidboot.flash.locked = \"0\", \"1\"\n", 1);
    expect("# androidboot.flash.locked=0\nother = \"androidboot.flash.locked=0\"\n",
           "# androidboot.flash.locked=0\nother = \"androidboot.flash.locked=0\"\n", 1);
    expect("androidboot.verifiedbootstate=", "androidboot.verifiedbootstate=green", 0);
    {
        char buf[] = "androidboot.verifiedbootstate=red";
        size_t n = strlen(buf), old = n;
        assert(bl_hide_rewrite(buf, &n, old, 0) == -1);
        assert(n == old && !strcmp(buf, "androidboot.verifiedbootstate=red"));
        tests++;
    }
    for (int i = 0; i < 10000; i++) {
        unsigned char buf[513];
        size_t cap = (unsigned)rand() % 513, n = cap ? (unsigned)rand() % (cap+1) : 0;
        memset(buf, 0xa5, sizeof(buf));
        for (size_t j = 0; j < n; j++) buf[j] = "ab =\n\t\"'\\0"[rand()%11];
        bl_hide_rewrite((char *)buf, &n, cap, i%2);
        assert(n <= cap && buf[cap] == 0xa5);
    }
    printf("PASS: %d BL field cases, idempotence, overflow, 10000 bounded fuzz cases\n", tests);
}
