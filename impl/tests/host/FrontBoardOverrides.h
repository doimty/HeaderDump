#pragma once
#include <signal.h>
#include <sys/types.h>
#include <time.h>
#include <dispatch/dispatch.h>

// Declare Darwin's real API before substituting the host-only boundary. A fake
// old application PID must never let a regressed launcher kill the test process.
int HDTestKill(pid_t pid, int signal);
int HDTestFBSClockGettime(clockid_t clock, struct timespec *time);
long HDTestFBSSemaphoreWait(dispatch_semaphore_t semaphore, dispatch_time_t timeout);
#define kill HDTestKill
#define clock_gettime HDTestFBSClockGettime
#define dispatch_semaphore_wait HDTestFBSSemaphoreWait
