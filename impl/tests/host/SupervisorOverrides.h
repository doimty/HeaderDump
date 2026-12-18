#pragma once

// Import Darwin's real declarations before redirecting calls. Renaming them in
// system headers could also inherit their __DARWIN_ALIAS_C assembly labels.
#include <sys/socket.h>
#include <sys/wait.h>
#include <poll.h>
#include <unistd.h>
#include <signal.h>
#include <spawn.h>
#include <time.h>
// libdispatch declares its source types through macros that would expand
// `read` into _dispatch_source_type_HDTestRead; declare them first.
#include <dispatch/dispatch.h>
ssize_t HDTestRecv(int fd, void *bytes, size_t length, int flags);
ssize_t HDTestSend(int fd, const void *bytes, size_t length, int flags);
int HDTestPoll(struct pollfd *descriptors, nfds_t count, int timeout);
ssize_t HDTestRead(int fd, void *bytes, size_t length);
int HDTestPosixSpawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *actions,
                     const posix_spawnattr_t *attributes, char *const argv[], char *const environment[]);
int HDTestKill(pid_t pid, int signal);
int HDTestClockGettime(clockid_t clock, struct timespec *time);
pid_t HDTestWaitPID(pid_t pid, int *status, int options);
#define recv HDTestRecv
#define send HDTestSend
#define poll HDTestPoll
#define read HDTestRead
#define posix_spawn HDTestPosixSpawn
#define kill HDTestKill
#define clock_gettime HDTestClockGettime
#define waitpid HDTestWaitPID
