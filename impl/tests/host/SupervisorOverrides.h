#pragma once

// Import Darwin's real declarations before redirecting calls. Renaming them in
// system headers could also inherit their __DARWIN_ALIAS_C assembly labels.
#include <sys/socket.h>
#include <poll.h>
#include <unistd.h>
// libdispatch declares its source types through macros that would expand
// `read` into _dispatch_source_type_HDTestRead; declare them first.
#include <dispatch/dispatch.h>
ssize_t HDTestRecv(int fd, void *bytes, size_t length, int flags);
int HDTestPoll(struct pollfd *descriptors, nfds_t count, int timeout);
ssize_t HDTestRead(int fd, void *bytes, size_t length);
#define recv HDTestRecv
#define poll HDTestPoll
#define read HDTestRead
