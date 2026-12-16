#pragma once

// Host-only filesystem view for Foundation fixtures; never linked into the deb.
static inline const char *jbroot(const char *path) { return path; }
