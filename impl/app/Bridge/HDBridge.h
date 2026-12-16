#ifndef HD_BRIDGE_H
#define HD_BRIDGE_H
#include <sys/types.h>
#include <stdbool.h>
#import <UIKit/UIKit.h>
// Strings returned by copy functions belong to the caller (free()).
char *hd_copy_tool_path(void);
char *hd_copy_host_path(const char *path);
char *hd_copy_real_path(const char *path);
UIImage *_Nullable hd_application_icon(const char *bundle_id, double scale);
typedef struct { pid_t pid; int stdout_fd; int stderr_fd; int cancel_fd; } HDChild;
int hd_spawn(const char *path, char *const argv[], HDChild *child);
int hd_wait(pid_t pid);
#endif
