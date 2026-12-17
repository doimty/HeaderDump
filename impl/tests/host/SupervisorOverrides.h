#pragma once

// Import Darwin's real declarations before redirecting calls. Renaming them in
// system headers could also inherit their __DARWIN_ALIAS_C assembly labels.
#include <sys/socket.h>
#include <poll.h>
ssize_t HDTestRecv(int fd, void *bytes, size_t length, int flags);
int HDTestPoll(struct pollfd *descriptors, nfds_t count, int timeout);
#define recv HDTestRecv
#define poll HDTestPoll
