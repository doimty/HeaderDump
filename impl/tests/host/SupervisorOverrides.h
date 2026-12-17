#pragma once

// Import Darwin's real declaration before redirecting calls. Renaming recv in
// socket.h itself would also inherit its __DARWIN_ALIAS_C assembly label.
#include <sys/socket.h>
ssize_t HDTestRecv(int fd, void *bytes, size_t length, int flags);
#define recv HDTestRecv
