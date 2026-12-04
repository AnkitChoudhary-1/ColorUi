/* Disposable Android property protocol probe. The allowlist is intentionally tiny. */
typedef __SIZE_TYPE__ size_t;
typedef __UINT32_TYPE__ u32;
typedef __PTRDIFF_TYPE__ ssize_t;
struct prop_info;
extern void _exit(int) __attribute__((noreturn));
extern int socket(int, int, int);
extern int bind(int, const void *, unsigned int);
extern int listen(int, int);
extern int accept4(int, void *, void *, int);
extern int close(int);
extern ssize_t read(int, void *, size_t);
extern ssize_t write(int, const void *, size_t);
extern int strcmp(const char *, const char *);
extern size_t strlen(const char *);
extern unsigned int alarm(unsigned int);
extern int __system_property_area_init(void);
extern const struct prop_info *__system_property_find(const char *);
extern int __system_property_add(const char *, unsigned int, const char *, unsigned int);
extern int __system_property_update(struct prop_info *, const char *, unsigned int);

static void fail(const char *reason) {
    write(2, reason, strlen(reason));
    write(2, "\n", 1);
    _exit(1);
}

static int read_all(int fd, void *buffer, size_t len) {
    char *buf = buffer;
    while (len) {
        ssize_t got = read(fd, buf, len);
        if (got <= 0) return -1;
        buf += got;
        len -= got;
    }
    return 0;
}

static int read_string(int fd, char *buf, size_t cap) {
    u32 len;
    if (read_all(fd, &len, sizeof len) || len >= cap || read_all(fd, buf, len)) return -1;
    for (u32 i = 0; i < len; ++i) if (!buf[i]) return -1;
    buf[len] = 0;
    return 0;
}

static int put(const char *key, const char *value) {
    const struct prop_info *p = __system_property_find(key);
    if (p) return __system_property_update((struct prop_info *)p, value, strlen(value));
    return __system_property_add(key, strlen(key), value, strlen(value));
}

void property_main(void) {
    alarm(35);
    if (__system_property_area_init()) fail("Guest bionic property area initialization failed");
    if (put("ro.property_service.version", "2") || put("servicemanager.ready", "false") ||
        put("ro.product.cpu.abilist64", "x86_64") || put("ro.product.cpu.abilist", "x86_64") ||
        put("ro.build.version.sdk", "36") || put("ro.build.version.release", "16") ||
        put("ro.zygote", "zygote64"))
        fail("Could not seed the private property area");

    const struct { unsigned short family; char name[108]; } addr = { 1, "/dev/socket/property_service" };
    int socket_fd = socket(1, 1 | 02000000, 0);
    if (socket_fd < 0 || bind(socket_fd, &addr, sizeof addr) || listen(socket_fd, 8))
        fail("Could not listen on the private property socket");

    for (;;) {
        int fd = accept4(socket_fd, 0, 0, 02000000);
        if (fd < 0) fail("Guest property accept failed");
        char key[96], value[92];
        u32 command, status = 1;
        if (!read_all(fd, &command, sizeof command) && command == 0x00020001 &&
            !read_string(fd, key, sizeof key) && !read_string(fd, value, sizeof value)) {
            if (!strcmp(key, "debug.oneos.probe") ||
                (!strcmp(key, "servicemanager.ready") && !strcmp(value, "true"))) {
                if (!put(key, value)) status = 0;
            }
        }
        write(fd, &status, sizeof status);
        close(fd);
    }
}

__asm__(".text\n.globl _start\n.type _start,@function\n_start:\n"
        "andq $-16, %rsp\ncall property_main\nud2\n.size _start, .-_start\n");
