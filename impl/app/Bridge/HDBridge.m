#import "HDBridge.h"
#import <Foundation/Foundation.h>
#include <spawn.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <limits.h>
#include <dlfcn.h>
#include <uuid/uuid.h>
extern char **environ;
extern const char *jbroot(const char *path) __attribute__((weak_import));

static bool HDHostView(void) {
    static bool result; static dispatch_once_t once;
    dispatch_once(&once, ^{
        struct stat a, b, c;
        result = stat("/", &a) == 0 && stat("/rootfs", &b) == 0 &&
            (a.st_dev != b.st_dev || a.st_ino != b.st_ino) && stat("/rootfs/private/var/mobile", &c) == 0;
    });
    return result;
}
char *hd_copy_host_path(const char *path) {
    if (!path) return NULL;
    if (!HDHostView() || path[0] != '/' || strcmp(path, "/rootfs") == 0 || strncmp(path, "/rootfs/", 8) == 0) return strdup(path);
    char *p = NULL; if (asprintf(&p, "/rootfs%s", path) < 0) return NULL; return p;
}
char *hd_copy_real_path(const char *path) {
    if (!path) return NULL;
    int fd = open(path, O_RDONLY | O_CLOEXEC);
    char buffer[PATH_MAX] = {0};
    long rc = fd < 0 ? -1 : syscall(SYS_fcntl, fd, F_GETPATH, buffer);
    if (fd >= 0) close(fd);
    const char *real = rc == 0 && buffer[0] == '/' ? buffer : path;
    if (HDHostView() && strncmp(real, "/rootfs/", 8) == 0) real += 7;
    return strdup(real);
}
char *hd_copy_tool_path(void) {
    const char *resolved = jbroot ? jbroot("/usr/bin/hdump") : NULL;
    if (resolved && resolved[0] == '/') {
        if (access(resolved, X_OK) == 0) return strdup(resolved);
        char *host = hd_copy_host_path(resolved);
        if (host && access(host, X_OK) == 0) return host;
        free(host);
    }
    const char *fallback = "/var/jb/usr/bin/hdump";
    if (access(fallback, X_OK) == 0) return strdup(fallback);
    char *host = hd_copy_host_path(fallback);
    if (host && access(host, X_OK) == 0) return host;
    free(host);
    return strdup(resolved && resolved[0] == '/' ? resolved : fallback);
}

// Read-only dyld inventory. This does not load images or inspect ObjC classes.
// ABI from Apple's dyld_priv.h; dlsym keeps the private symbol optional.
struct HDCacheTextInfo {
    uint64_t version, loadAddressUnslid, textSegmentSize;
    uuid_t dylibUuid;
    const char *path;
    uint64_t textSegmentOffset;
};
char *hd_copy_cache_paths_json(void) {
    @autoreleasepool {
        typedef bool (*UUIDFn)(uuid_t);
        typedef int (*IterateFn)(const uuid_t, void (^)(const struct HDCacheTextInfo *));
        UUIDFn getUUID = (UUIDFn)dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_uuid");
        IterateFn iterate = (IterateFn)dlsym(RTLD_DEFAULT, "dyld_shared_cache_iterate_text");
        NSMutableArray<NSString *> *paths = [NSMutableArray array];
        uuid_t uuid;
        if (getUUID && iterate && getUUID(uuid)) {
            int result = iterate(uuid, ^(const struct HDCacheTextInfo *info) {
                if (info && info->version >= 1 && info->path && info->path[0] == '/') {
                    NSString *path = [NSString stringWithUTF8String:info->path];
                    if (path) [paths addObject:path];
                }
            });
            if (result != 0) [paths removeAllObjects];
        }
        NSData *data = [NSJSONSerialization dataWithJSONObject:paths options:0 error:nil];
        NSString *json = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : @"[]";
        return strdup(json.UTF8String);
    }
}

static void HDClose(int *fd) { if (*fd >= 0) { close(*fd); *fd = -1; } }
int hd_spawn(const char *path, char *const argv[], HDChild *child) {
    child->pid = -1; child->stdout_fd = -1; child->stderr_fd = -1;
    int out[2] = {-1,-1}, err[2] = {-1,-1};
    if (pipe(out) != 0) return errno;
    if (pipe(err) != 0) { int code = errno; HDClose(&out[0]); HDClose(&out[1]); return code; }
    // Keep all pipe descriptors above stdio, even if UIKit inherited closed stdio.
    for (int i = 0; i < 4; i++) {
        int *fd = i < 2 ? &out[i] : &err[i - 2];
        if (*fd < 3) {
            int high = fcntl(*fd, F_DUPFD_CLOEXEC, 3);
            if (high < 0) {
                int failure = errno;
                HDClose(&out[0]); HDClose(&out[1]); HDClose(&err[0]); HDClose(&err[1]);
                return failure;
            }
            close(*fd); *fd = high;
        }
        if (fcntl(*fd, F_SETFD, FD_CLOEXEC) < 0) {
            int failure = errno;
            HDClose(&out[0]); HDClose(&out[1]); HDClose(&err[0]); HDClose(&err[1]);
            return failure;
        }
    }
    posix_spawn_file_actions_t actions;
    int code = posix_spawn_file_actions_init(&actions);
    bool initialized = code == 0;
    if (!code) code = posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0);
    if (!code) code = posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO);
    if (!code) code = posix_spawn_file_actions_adddup2(&actions, err[1], STDERR_FILENO);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, out[0]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, err[0]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, out[1]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, err[1]);
    if (!code) code = posix_spawn(&child->pid, path, &actions, NULL, argv, environ);
    if (initialized) posix_spawn_file_actions_destroy(&actions);
    HDClose(&out[1]); HDClose(&err[1]);
    if (code) { HDClose(&out[0]); HDClose(&err[0]); return code; }
    child->stdout_fd = out[0]; child->stderr_fd = err[0]; return 0;
}
int hd_wait(pid_t pid) {
    int status = 0;
    while (waitpid(pid, &status, 0) < 0) { if (errno != EINTR) return 127; }
    if (WIFEXITED(status)) return WEXITSTATUS(status);
    if (WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    return 127;
}
