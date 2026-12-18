#import "HDBridge.h"
#import <Foundation/Foundation.h>
#import <objc/message.h>
#include <spawn.h>
#include <sys/wait.h>
#include <sys/stat.h>
#include <sys/socket.h>
#include <sys/syscall.h>
#include <fcntl.h>
#include <unistd.h>
#include <errno.h>
#include <limits.h>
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
    int fd = open(path, O_RDONLY | O_CLOEXEC | O_NONBLOCK);
    char buffer[PATH_MAX] = {0};
    long rc = fd < 0 ? -1 : syscall(SYS_fcntl, fd, F_GETPATH, buffer);
    if (fd >= 0) close(fd);
    const char *real = rc == 0 && buffer[0] == '/' ? buffer : path;
    if (HDHostView() && strncmp(real, "/rootfs/", 8) == 0) real += 7;
    return strdup(real);
}
UIImage *hd_application_icon(const char *bundle_id, double scale) {
    if(!bundle_id || scale<=0)return nil;
    @autoreleasepool {
        NSString *identifier=[NSString stringWithUTF8String:bundle_id];
        if(!identifier.length)return nil;
        // SpringBoard/LaunchServices resolves asset-catalog icons. This private API
        // is optional: PNG discovery remains available on unsupported versions.
        Class cls=UIImage.class;SEL selector=sel_registerName("_applicationIconImageForBundleIdentifier:format:scale:");
        if(![cls respondsToSelector:selector])return nil;
        @try{return ((UIImage *(*)(id,SEL,NSString *,NSInteger,CGFloat))objc_msgSend)(cls,selector,identifier,0,(CGFloat)scale);}
        @catch(NSException *exception){return nil;}
    }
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

static void HDClose(int *fd) { if (*fd >= 0) { close(*fd); *fd = -1; } }
int hd_spawn(const char *path, char *const argv[], HDChild *child) {
    child->pid = -1; child->stdout_fd = -1; child->stderr_fd = -1; child->cancel_fd = -1;
    int out[2] = {-1,-1}, err[2] = {-1,-1}, cancellation[2] = {-1,-1};
    if (pipe(out) != 0) return errno;
    if (pipe(err) != 0) { int code = errno; HDClose(&out[0]); HDClose(&out[1]); return code; }
    if (socketpair(AF_UNIX, SOCK_STREAM, 0, cancellation) != 0) {
        int code = errno; HDClose(&out[0]); HDClose(&out[1]); HDClose(&err[0]); HDClose(&err[1]); return code;
    }
    int noSigPipe = 1;
    if (setsockopt(cancellation[0], SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, sizeof(noSigPipe)) != 0) {
        int code = errno; HDClose(&out[0]); HDClose(&out[1]); HDClose(&err[0]); HDClose(&err[1]);
        HDClose(&cancellation[0]); HDClose(&cancellation[1]); return code;
    }
    // Keep all pipe descriptors above stdio, even if UIKit inherited closed stdio.
    for (int i = 0; i < 6; i++) {
        int *fd = i < 2 ? &out[i] : (i < 4 ? &err[i - 2] : &cancellation[i - 4]);
        if (*fd < 3) {
            int high = fcntl(*fd, F_DUPFD_CLOEXEC, 3);
            if (high < 0) {
                int failure = errno;
                HDClose(&out[0]); HDClose(&out[1]); HDClose(&err[0]); HDClose(&err[1]);
                HDClose(&cancellation[0]); HDClose(&cancellation[1]);
                return failure;
            }
            close(*fd); *fd = high;
        }
        if (fcntl(*fd, F_SETFD, FD_CLOEXEC) < 0) {
            int failure = errno;
            HDClose(&out[0]); HDClose(&out[1]); HDClose(&err[0]); HDClose(&err[1]);
            HDClose(&cancellation[0]); HDClose(&cancellation[1]);
            return failure;
        }
    }
    posix_spawn_file_actions_t actions;
    int code = posix_spawn_file_actions_init(&actions);
    bool initialized = code == 0;
    if (!code) code = posix_spawn_file_actions_adddup2(&actions, cancellation[1], STDIN_FILENO);
    if (!code) code = posix_spawn_file_actions_adddup2(&actions, out[1], STDOUT_FILENO);
    if (!code) code = posix_spawn_file_actions_adddup2(&actions, err[1], STDERR_FILENO);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, out[0]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, err[0]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, out[1]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, err[1]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, cancellation[0]);
    if (!code) code = posix_spawn_file_actions_addclose(&actions, cancellation[1]);
    size_t count = 0; while (environ[count]) count++;
    char **environment = calloc(count + 2, sizeof(char *));
    if (!environment) code = ENOMEM;
    if (!code) {
        size_t n = 0;
        for (size_t i = 0; i < count; i++)
            if (strncmp(environ[i], "HDUMP_CANCEL_STDIN=", 19) != 0) environment[n++] = environ[i];
        environment[n++] = "HDUMP_CANCEL_STDIN=1"; environment[n] = NULL;
        code = posix_spawn(&child->pid, path, &actions, NULL, argv, environment);
    }
    free(environment);
    if (initialized) posix_spawn_file_actions_destroy(&actions);
    HDClose(&out[1]); HDClose(&err[1]); HDClose(&cancellation[1]);
    if (code) {
        HDClose(&out[0]); HDClose(&err[0]); HDClose(&cancellation[0]);
        // The jailbreak hook's 202 follows a successful spawn and SIGKILL.
        // Reap that child even though the caller will receive a spawn error.
        if (code == 202 && child->pid > 0)
            (void)hd_wait(child->pid);
        child->pid = -1; return code;
    }
    child->stdout_fd = out[0]; child->stderr_fd = err[0]; child->cancel_fd = cancellation[0]; return 0;
}
int hd_wait(pid_t pid) {
    int status = 0;
    for (;;) {
        pid_t result = waitpid(pid, &status, 0);
        if (result < 0) { if (errno == EINTR) continue; return 127; }
        // A traced child may report a stop without WUNTRACED. Keep owning
        // the CLI until its real termination; do not turn a stop into 127.
        if (result == pid && WIFEXITED(status)) return WEXITSTATUS(status);
        if (result == pid && WIFSIGNALED(status)) return 128 + WTERMSIG(status);
    }
}
