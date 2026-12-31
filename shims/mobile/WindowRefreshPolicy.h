#pragma once
#include <stdbool.h>
#include <string.h>

// Restrict the fallback-only window policy to the tested main application.
// A nil identifier, extensions and every other host retain immediate requests.
static inline bool encoreUsesTargetedRefresh(const char *identifier) {
    return identifier && !strcmp(identifier, "com.google.Antigravity");
}
