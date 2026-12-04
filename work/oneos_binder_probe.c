/* One ordinary request/reply on a Binder device created solely for this probe. */
#define _GNU_SOURCE
#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/types.h>
#include <linux/android/binder.h>
#include <linux/android/binderfs.h>
#include <linux/magic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <sys/statfs.h>
#include <sys/statvfs.h>
#include <sys/sysmacros.h>
#include <sys/wait.h>
#include <unistd.h>

enum { MAP_BYTES = 128 * 1024, REQUEST = 0x12345abc, TX_CODE = 0x4f4e4553 };
static const char scratch_prefix[] = "/data/local/tmp/oneos-binder.";

struct endpoint { int fd; void *mem; };

static void fail(const char *msg) { fprintf(stderr, "%s\n", msg); exit(1); }
static void sysfail(const char *msg) { perror(msg); exit(1); }

static void exchange(int fd, const void *out, size_t len, void *in, size_t cap, size_t *got) {
    struct binder_write_read io = {
        .write_size = len, .write_buffer = (uintptr_t)out,
        .read_size = cap, .read_buffer = (uintptr_t)in,
    };
    if (ioctl(fd, BINDER_WRITE_READ, &io) < 0) sysfail("BINDER_WRITE_READ");
    if (io.write_consumed != len || io.read_consumed > cap) fail("Unexpected Binder I/O size");
    if (got) *got = io.read_consumed;
}

static void send_cmd(int fd, uint32_t cmd, const void *payload, size_t len) {
    uint8_t out[sizeof cmd + sizeof(struct binder_transaction_data)];
    if (len > sizeof out - sizeof cmd) fail("Probe command too large");
    memcpy(out, &cmd, sizeof cmd);
    if (len) memcpy(out + sizeof cmd, payload, len);
    exchange(fd, out, sizeof cmd + len, NULL, 0, NULL);
}

static struct binder_transaction_data receive(int fd, uint32_t desired) {
    uint8_t buf[256];
    for (;;) {
        size_t got;
        exchange(fd, NULL, 0, buf, sizeof buf, &got);
        for (size_t i = 0; i < got;) {
            uint32_t cmd;
            if (got - i < sizeof cmd) fail("Incomplete Binder return command");
            memcpy(&cmd, buf + i, sizeof cmd);
            i += sizeof cmd;
            size_t n = _IOC_SIZE(cmd);
            if (n > got - i) fail("Incomplete Binder return data");
            if (cmd == desired) {
                struct binder_transaction_data tr;
                if (n != sizeof tr) fail("Unexpected Binder transaction length");
                memcpy(&tr, buf + i, sizeof tr);
                return tr;
            }
            switch (cmd) {
            case BR_INCREFS: case BR_ACQUIRE:
                send_cmd(fd, cmd == BR_INCREFS ? BC_INCREFS_DONE : BC_ACQUIRE_DONE, buf + i, n);
                break;
            case BR_NOOP: case BR_OK: case BR_TRANSACTION_COMPLETE:
            case BR_SPAWN_LOOPER: case BR_DECREFS: case BR_RELEASE:
                break;
            default:
                fprintf(stderr, "Unexpected Binder return command %#x\n", cmd);
                exit(1);
            }
            i += n;
        }
    }
}

static struct endpoint open_endpoint(const char *path) {
    int fd = open(path, O_RDWR | O_CLOEXEC | O_NOFOLLOW);
    if (fd < 0) sysfail("open disposable Binder device");
    struct binder_version ver = {0};
    if (ioctl(fd, BINDER_VERSION, &ver) < 0) sysfail("BINDER_VERSION");
    if (ver.protocol_version != BINDER_CURRENT_PROTOCOL_VERSION) fail("Binder protocol mismatch");
    void *mem = mmap(NULL, MAP_BYTES, PROT_READ, MAP_PRIVATE, fd, 0);
    if (mem == MAP_FAILED) sysfail("mmap disposable Binder device");
    return (struct endpoint){fd, mem};
}

static uint32_t get_word(struct endpoint p, const struct binder_transaction_data *tr) {
    uintptr_t start = (uintptr_t)p.mem, addr = tr->data.ptr.buffer;
    if (tr->data_size != sizeof(uint32_t) || tr->offsets_size || addr < start ||
        addr - start > MAP_BYTES - sizeof(uint32_t)) fail("Unexpected Binder payload");
    uint32_t value;
    memcpy(&value, (const void *)addr, sizeof value);
    return value;
}

static void transact(int fd, uint32_t cmd, uint32_t code, uint32_t word) {
    struct binder_transaction_data tr = {
        .target.handle = 0, .code = code, .data_size = sizeof word,
        .data.ptr.buffer = (uintptr_t)&word,
    };
    send_cmd(fd, cmd, &tr, sizeof tr);
}

static int client(const char *device, int ready, const char *guest) {
    alarm(guest ? 25 : 6);
    char go;
    if (read(ready, &go, 1) != 1 || go != 'Y') fail("Service not ready");
    close(ready);
    if (guest) {
        if (setenv("CLASSPATH", "/data/guest-art.jar", 1) || setenv("ANDROID_DATA", "/data", 1))
            sysfail("ART environment");
        execl("/system/bin/chroot", "chroot", guest, "/system/bin/app_process", "/system/bin",
              "oneos.ArtProbe", (char *)NULL);
        sysfail("chroot Android runtime");
    }
    struct endpoint p = open_endpoint(device);
    transact(p.fd, BC_TRANSACTION, TX_CODE, REQUEST);
    struct binder_transaction_data tr = receive(p.fd, BR_REPLY);
    if (get_word(p, &tr) != (REQUEST ^ 0x5a5a5a5aU)) fail("Unexpected Binder answer");
    send_cmd(p.fd, BC_FREE_BUFFER, &tr.data.ptr.buffer, sizeof tr.data.ptr.buffer);
    printf("Client PID %ld received the expected reply.\n", (long)getpid());
    return 0;
}

static void set_mount_ro(const char *target, int recursive, int readonly) {
    struct mount_attr attr = {0};
    if (readonly) attr.attr_set = MOUNT_ATTR_RDONLY;
    else attr.attr_clr = MOUNT_ATTR_RDONLY;
    if (mount_setattr(AT_FDCWD, target, recursive ? AT_RECURSIVE : 0, &attr, sizeof attr)) sysfail(target);
}

static void bind_runtime_path(const char *root, const char *src, int directory) {
    char target[256];
    if ((size_t)snprintf(target, sizeof target, "%s%s", root, src) >= sizeof target)
        fail("Runtime mount path too long");
    if (mount(src, target, NULL, MS_BIND | (directory ? MS_REC : 0), NULL)) sysfail(src);
    if (mount(NULL, target, NULL, MS_PRIVATE | (directory ? MS_REC : 0), NULL)) sysfail(target);
    if (directory) set_mount_ro(target, 1, 1);
}

static void mount_guest_selinux(const char *root, int zygote) {
    const char *source = "/sys/fs/selinux";
    bind_runtime_path(root, source, 1);
    DIR *dir = opendir(source);
    if (!dir) sysfail(source);
    for (;;) {
        errno = 0;
        struct dirent *ent = readdir(dir);
        if (!ent) { if (errno) sysfail("Read SELinux filesystem"); break; }
        if (!strcmp(ent->d_name, ".") || !strcmp(ent->d_name, "..") || !strcmp(ent->d_name, "access") ||
            (zygote && !strcmp(ent->d_name, "context"))) continue;
        char src[256], dst[256];
        if ((size_t)snprintf(src, sizeof src, "%s/%s", source, ent->d_name) >= sizeof src ||
            (size_t)snprintf(dst, sizeof dst, "%s%s", root, src) >= sizeof dst) fail("SELinux path too long");
        struct stat st;
        if (lstat(src, &st) || S_ISLNK(st.st_mode)) fail("Unexpected SELinux node");
        bind_runtime_path(root, src, S_ISDIR(st.st_mode));
        if (!S_ISDIR(st.st_mode)) set_mount_ro(dst, 0, 1);
    }
    closedir(dir);
    /* libselinux rejects a read-only common mount; every child remains read-only
       except the non-mutating access decision query endpoint. */
    char target[256];
    if ((size_t)snprintf(target, sizeof target, "%s%s", root, source) >= sizeof target) fail("SELinux path too long");
    set_mount_ro(target, 0, 0);
    const char *nodes[] = { "enforce", "load", "disable", "access" };
    for (size_t i = 0; i < sizeof nodes / sizeof *nodes; ++i) {
        struct statvfs st;
        char path[256];
        if ((size_t)snprintf(path, sizeof path, "%s/%s", target, nodes[i]) >= sizeof path || statvfs(path, &st))
            fail("Cannot verify guest SELinux control mount");
        if (!!(st.f_flag & ST_RDONLY) != (i != 3)) fail("Unexpected SELinux control mount permissions");
    }
}

static void bind_guest_device(const char *dev, const char *dest, unsigned maj, unsigned min) {
    struct stat st;
    if (lstat(dev, &st) || !S_ISCHR(st.st_mode) || major(st.st_rdev) != maj || minor(st.st_rdev) != min)
        fail("Source Binder device identity mismatch");
    dev_t expected = st.st_rdev;
    if (lstat(dest, &st) || !S_ISREG(st.st_mode)) fail("Missing guest Binder mount target");
    if (mount(dev, dest, NULL, MS_BIND, NULL)) sysfail("Bind disposable Binder into guest");
    if (stat(dest, &st) || !S_ISCHR(st.st_mode) || st.st_rdev != expected)
        fail("Guest Binder device identity mismatch");
}

static struct binderfs_device guest_device(int ctl, const char *path, const char *name, int allow_existing) {
    struct stat st;
    struct binderfs_device dev = {0};
    if (strlen(name) >= sizeof dev.name) fail("Unexpected Binder device name");
    strcpy(dev.name, name);
    if (!lstat(path, &st)) {
        if (!allow_existing || !S_ISCHR(st.st_mode)) fail("Unexpected existing guest Binder device");
        dev.major = major(st.st_rdev);
        dev.minor = minor(st.st_rdev);
        return dev;
    }
    if (errno != ENOENT) sysfail("Check guest Binder device");
    if (ioctl(ctl, BINDER_CTL_ADD, &dev) < 0) sysfail("Allocate disposable Binder device");
    if (lstat(path, &st) < 0) sysfail("Stat disposable Binder device");
    if (!S_ISCHR(st.st_mode) || major(st.st_rdev) != dev.major || minor(st.st_rdev) != dev.minor)
        fail("Unexpected Binder device identity");
    return dev;
}

int main(int argc, char **argv) {
    int zygote = argc == 3 && !strcmp(argv[1], "--stage-zygote");
    int private_properties = zygote || (argc == 3 && !strcmp(argv[1], "--stage-private-properties"));
    int stage_sm = private_properties || (argc == 3 && !strcmp(argv[1], "--stage-service-manager"));
    if (argc == 3 && (stage_sm || !strcmp(argv[1], "--stage-runtime"))) {
        const char *root = argv[2];
        if (strncmp(root, scratch_prefix, sizeof scratch_prefix - 1)) fail("Invalid runtime mount root");
        const char *suffix = strchr(root + sizeof scratch_prefix - 1, '/');
        if (!suffix || strcmp(suffix, "/root")) fail("Invalid runtime mount path");
        static const char *trees[] = { "/system", "/apex", "/linkerconfig" };
        static const char *nodes[] = { "/dev/null", "/dev/zero", "/dev/random", "/dev/urandom" };
        for (size_t i = 0; i < sizeof trees / sizeof *trees; ++i) bind_runtime_path(root, trees[i], 1);
        if (!private_properties) bind_runtime_path(root, "/dev/__properties__", 1);
        if (access("/system_ext", F_OK) == 0) bind_runtime_path(root, "/system_ext", 1);
        for (size_t i = 0; i < sizeof nodes / sizeof *nodes; ++i) bind_runtime_path(root, nodes[i], 0);
        if (stage_sm) mount_guest_selinux(root, zygote);
        if (zygote) {
            if (access("/vendor/etc/selinux", F_OK) == 0) bind_runtime_path(root, "/vendor/etc/selinux", 1);
            if (access("/product/etc/selinux", F_OK) == 0) bind_runtime_path(root, "/product/etc/selinux", 1);
        }
        return 0;
    }
    int stock_names = argc == 4 && !strcmp(argv[3], "--allocate-stock-devices");
    int allocate_only = stock_names || (argc == 4 && !strcmp(argv[3], "--allocate-only"));
    const char *device_name = stock_names ? "binder" : "oneos-probe";
    const char *hw_name = stock_names ? "hwbinder" : "oneos-hwprobe";
    if ((argc != 2 && argc != 3 && !allocate_only) || strncmp(argv[1], scratch_prefix, sizeof scratch_prefix - 1))
        fail("Requires the probe's own scratch binderfs directory");
    const char *subdir = strchr(argv[1] + sizeof scratch_prefix - 1, '/');
    if (!subdir || strcmp(subdir, "/binderfs")) fail("Unexpected binderfs mount path");
    const char *guest = argc >= 3 ? argv[2] : NULL;
    setvbuf(stdout, NULL, _IONBF, 0);
    alarm(guest ? 30 : 10);
    struct statfs fs;
    if (statfs(argv[1], &fs) < 0) sysfail("statfs");
    if (fs.f_type != BINDERFS_SUPER_MAGIC) fail("Not a binderfs mount");

    char control[256], device[256];
    if ((size_t)snprintf(control, sizeof control, "%s/binder-control", argv[1]) >= sizeof control ||
        (size_t)snprintf(device, sizeof device, "%s/%s", argv[1], device_name) >= sizeof device)
        fail("Scratch path too long");
    int ctl = open(control, O_RDWR | O_CLOEXEC | O_NOFOLLOW);
    if (ctl < 0) sysfail("open disposable binder-control");
    struct binderfs_device add = guest_device(ctl, device, device_name, stock_names);
    printf("New Binder device: %u:%u.\n", add.major, add.minor);

    if (guest) {
        char expected[256], guest_binder[256], guest_hwbinder[256], hwdevice[256];
        if ((size_t)snprintf(expected, sizeof expected, "%.*s/root", (int)(subdir - argv[1]), argv[1]) >= sizeof expected ||
            strcmp(guest, expected) ||
            (size_t)snprintf(guest_binder, sizeof guest_binder, "%s/dev/binder", guest) >= sizeof guest_binder ||
            (size_t)snprintf(guest_hwbinder, sizeof guest_hwbinder, "%s/dev/hwbinder", guest) >= sizeof guest_hwbinder ||
            (size_t)snprintf(hwdevice, sizeof hwdevice, "%s/%s", argv[1], hw_name) >= sizeof hwdevice)
            fail("Unexpected ART guest path");
        struct binderfs_device hw = guest_device(ctl, hwdevice, hw_name, stock_names);
        if (hw.major == add.major && hw.minor == add.minor) fail("Expected two separate Binder devices");
        bind_guest_device(device, guest_binder, add.major, add.minor);
        bind_guest_device(hwdevice, guest_hwbinder, hw.major, hw.minor);
        printf("New hardware Binder device: %u:%u.\n", hw.major, hw.minor);
    }
    close(ctl);
    if (allocate_only) return 0;

    int ready[2];
    if (pipe(ready) < 0) sysfail("pipe");
    pid_t child = fork();
    if (child < 0) sysfail("fork");
    if (!child) { close(ready[1]); return client(device, ready[0], guest); }
    close(ready[0]);
    struct endpoint p = open_endpoint(device);
    int manager = 0;
    if (ioctl(p.fd, BINDER_SET_CONTEXT_MGR, &manager) < 0) sysfail("Set disposable Binder manager");
    send_cmd(p.fd, BC_ENTER_LOOPER, NULL, 0);
    if (write(ready[1], "Y", 1) != 1) sysfail("Signal client readiness");
    close(ready[1]);

    struct binder_transaction_data tr = receive(p.fd, BR_TRANSACTION);
    /* Android checks handle 0 with a standard _PNG before using the proxy. */
    if (guest && tr.code == 0x5f504e47U && tr.sender_pid == child && !tr.data_size && !tr.offsets_size) {
        struct binder_transaction_data reply = {0};
        send_cmd(p.fd, BC_REPLY, &reply, sizeof reply);
        send_cmd(p.fd, BC_FREE_BUFFER, &tr.data.ptr.buffer, sizeof tr.data.ptr.buffer);
        tr = receive(p.fd, BR_TRANSACTION);
    }
    uint32_t word = get_word(p, &tr);
    if (tr.code != (guest ? 1U : TX_CODE) || tr.sender_pid != child || word != REQUEST)
        fail("Unexpected Binder request");
    printf("Service PID %ld received the request from test client PID %ld.\n", (long)getpid(), (long)child);
    transact(p.fd, BC_REPLY, 0, word ^ 0x5a5a5a5aU);
    send_cmd(p.fd, BC_FREE_BUFFER, &tr.data.ptr.buffer, sizeof tr.data.ptr.buffer);
    int status;
    if (waitpid(child, &status, 0) < 0) sysfail("waitpid");
    if (!WIFEXITED(status) || WEXITSTATUS(status)) fail("Client failed");
    return 0;
}
