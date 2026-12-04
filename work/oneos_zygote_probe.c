/* Launch or test stock Zygote in the disposable emulator guest only. */
#include <arpa/inet.h>
#include <grp.h>
#include <linux/magic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/un.h>
#include <unistd.h>

static void die(const char *s) { perror(s); exit(1); }
static void check(int yes, const char *s) { if (!yes) { fprintf(stderr, "%s\n", s); exit(1); } }

static int zsocket(const char *name, int server) {
    struct sockaddr_un addr = {.sun_family = AF_UNIX};
    int n = snprintf(addr.sun_path, sizeof addr.sun_path, "/dev/socket/%s", name);
    check(n > 0 && (size_t)n < sizeof addr.sun_path, "Bad socket name");
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) die("socket");
    if (server) {
        if (bind(fd, (struct sockaddr *)&addr, sizeof addr) || chown(addr.sun_path, 0, 1000) ||
            chmod(addr.sun_path, 0660) || listen(fd, 8))
            die("prepare guest Zygote socket");
        char env[64], value[16];
        snprintf(env, sizeof env, "ANDROID_SOCKET_%s", name);
        snprintf(value, sizeof value, "%d", fd);
        if (setenv(env, value, 1)) die("set socket environment");
    } else if (connect(fd, (struct sockaddr *)&addr, sizeof addr)) {
        die("connect guest Zygote socket");
    }
    return fd;
}

static void io_all(int fd, void *p, size_t n, int writing) {
    while (n) {
        ssize_t k = writing ? write(fd, p, n) : read(fd, p, n);
        if (k < 0) die("guest socket I/O");
        check(k != 0, "Guest Zygote closed its socket before replying");
        p = (char *)p + k;
        n -= k;
    }
}

static void logs(void) {
    struct sockaddr_un addr = {.sun_family = AF_UNIX, .sun_path = "/dev/socket/logdw"};
    int fd = socket(AF_UNIX, SOCK_DGRAM, 0);
    if (fd < 0 || bind(fd, (struct sockaddr *)&addr, sizeof addr) || chmod(addr.sun_path, 0666))
        die("prepare disposable Android log sink");
    setvbuf(stdout, NULL, _IOLBF, 0);
    for (;;) {
        char message[4097];
        ssize_t n = recv(fd, message, sizeof message - 1, 0);
        if (n < 0) die("receive Android log");
        if (n < 14 || message[0] == 2 || message[0] == 5 || message[0] == 6) continue;
        message[n] = 0;
        const char *tag = message + 12;
        const char *value = tag + strlen(tag) + 1;
        if (value < message + n) printf("%s: %s\n", tag, value);
    }
}

int main(int argc, char **argv) {
    static const char prefix[] = "/data/local/tmp/oneos-binder.";
    check(argc == 3 && !strncmp(argv[2], prefix, sizeof prefix - 1), "Requires a private guest root");
    const char *suffix = strchr(argv[2] + sizeof prefix - 1, '/');
    check(suffix && !strcmp(suffix, "/root"), "Unexpected guest root");
    struct statfs stat;
    if (chroot(argv[2]) || chdir("/") || statfs("/", &stat)) die("enter private Zygote root");
    check(stat.f_type == TMPFS_MAGIC && access("/data/oneos-zygote-marker", R_OK) == 0, "No disposable Zygote filesystem");
    if (!strcmp(argv[1], "logs")) { logs(); return 0; }
    if (!strcmp(argv[1], "launch")) {
        if (close_range(3, ~0U, 0)) die("close inherited launcher descriptors");
        zsocket("zygote", 1);
        zsocket("usap_pool_primary", 1);
        if (setgroups(0, NULL) || unsetenv("EMULATED_STORAGE_TARGET")) die("prepare guest Zygote environment");
        const char *boot = getenv("BOOTCLASSPATH");
        char *classpath = NULL;
        if (!boot || asprintf(&classpath, "%s:/data/guest-zygote.jar", boot) < 0 || setenv("BOOTCLASSPATH", classpath, 1))
            die("prepare guest boot classpath");
        free(classpath);
        execl("/system/bin/app_process", "app_process", "-Xzygote", "/system/bin",
              "--zygote", "--socket-name=zygote", "--enable-lazy-preload", (char *)NULL);
        die("exec stock app_process");
    }
    int query = !strcmp(argv[1], "query");
    check(query || !strcmp(argv[1], "fork-test"), "Unknown Zygote probe mode");
    if (setgroups(0, NULL) || setgid(1000) || setuid(1000)) die("drop client to Android system UID");
    int fd = zsocket("zygote", 0);
    char abi_request[] = "1\n--query-abi-list\n";
    char spawn_request[] = "7\n--runtime-args\n--setuid=2000\n--setgid=2000\n--target-sdk-version=36\n--nice-name=com.android.shell\n--seinfo=platform:targetSdkVersion=36:complete\noneos.ZygoteProbe\n";
    io_all(fd, query ? abi_request : spawn_request, query ? sizeof abi_request - 1 : sizeof spawn_request - 1, 1);
    uint32_t net;
    io_all(fd, &net, sizeof net, 0);
    int result = (int)ntohl(net);
    if (query) {
        check(result > 0 && result < 40, "Invalid ABI reply");
        char abi[40];
        io_all(fd, abi, result, 0);
        abi[result] = '\0';
        check(!strcmp(abi, "x86_64"), "Unexpected ABI reply");
        printf("Guest Zygote reported ABI %s.\n", abi);
    } else {
        unsigned char wrapped;
        check(result > 1, "Guest Zygote did not return a child PID");
        io_all(fd, &wrapped, 1, 0);
        check(!wrapped, "Unexpected child wrapper");
        printf("%d\n", result);
    }
    close(fd);
    return 0;
}
