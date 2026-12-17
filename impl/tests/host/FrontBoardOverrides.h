#pragma once
#include <signal.h>
#include <sys/types.h>

// Declare Darwin's real API before substituting the host-only boundary. A fake
// old application PID must never let a regressed launcher kill the test process.
int HDTestKill(pid_t pid, int signal);
#define kill HDTestKill
