/* Standalone AArch64 Linux guest filesystem probe. No libc or dynamic loader. */
enum {
    NR_OPENAT = 56, NR_CLOSE = 57, NR_READ = 63, NR_WRITE = 64,
    NR_EXIT = 93, NR_SETRESUID = 147, NR_SETRESGID = 149, NR_SETGROUPS = 159,
    NR_PRCTL = 167, NR_GETUID = 174, NR_GETEUID = 175,
    PR_SET_NO_NEW_PRIVS = 38, AT_FDCWD = -100, NONROOT = 65534,
    O_WRONLY = 1, O_CREAT = 64, O_EXCL = 128, ENOENT = 2
};

static long sys(long nr, long a, long b, long c, long d, long e) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = e;
    register long x8 __asm__("x8") = nr;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x8) : "cc", "memory");
    return x0;
}

static __attribute__((noreturn)) void finish(int code) {
    sys(NR_EXIT, code, 0, 0, 0, 0);
    __builtin_unreachable();
}

static long open_file(const char *path, long flags, long mode) {
    return sys(NR_OPENAT, AT_FDCWD, (long)path, flags, mode, 0);
}

void _start(void) {
    static const char expected[] = "guest-only\n";
    static const char output[] = "guest-wrote\n";
    char input[sizeof expected];

    /* chroot setup needs root; the actual file checks run without root. */
    if (sys(NR_PRCTL, PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) ||
        sys(NR_SETGROUPS, 0, 0, 0, 0, 0) ||
        sys(NR_SETRESGID, NONROOT, NONROOT, NONROOT, 0, 0) ||
        sys(NR_SETRESUID, NONROOT, NONROOT, NONROOT, 0, 0) ||
        sys(NR_GETUID, 0, 0, 0, 0, 0) != NONROOT ||
        sys(NR_GETEUID, 0, 0, 0, 0, 0) != NONROOT)
        finish(10);

    long fd = open_file("/etc/guest-marker", 0, 0);
    if (fd < 0 || sys(NR_READ, fd, (long)input, sizeof input, 0, 0) != sizeof expected - 1)
        finish(11);
    if (sys(NR_CLOSE, fd, 0, 0, 0, 0)) finish(12);
    for (unsigned i = 0; i < sizeof expected - 1; ++i)
        if (input[i] != expected[i]) finish(13);

    if (open_file("/system/bin/sh", 0, 0) != -ENOENT) finish(14);

    fd = open_file("/tmp/guest-written", O_CREAT | O_WRONLY | O_EXCL, 0600);
    if (fd < 0 || sys(NR_WRITE, fd, (long)output, sizeof output - 1, 0, 0) != sizeof output - 1)
        finish(15);
    if (sys(NR_CLOSE, fd, 0, 0, 0, 0)) finish(16);
    finish(0);
}
