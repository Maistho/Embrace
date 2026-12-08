// Minimal test support for the standalone tests in this directory.
// Each Test*.m file is compiled into its own executable by run-tests.sh.

#import <Foundation/Foundation.h>

static NSInteger sTestFailures = 0;
static NSInteger sTestChecks   = 0;

#define TEST_CHECK(condition, ...) do { \
    sTestChecks++; \
    if (!(condition)) { \
        sTestFailures++; \
        fprintf(stderr, "  FAIL %s:%d: %s\n", __FILE__, __LINE__, #condition); \
        fprintf(stderr, "       %s\n", [[NSString stringWithFormat:@"" __VA_ARGS__] UTF8String]); \
    } \
} while (0)

#define TEST_CASE(name) static void name(void)

#define TEST_RUN(name) do { \
    NSInteger failuresBefore = sTestFailures; \
    @autoreleasepool { name(); } \
    fprintf(stderr, "%s %s\n", (sTestFailures == failuresBefore) ? "  ok  " : "  FAIL", #name); \
} while (0)

#define TEST_FINISH() do { \
    fprintf(stderr, "%ld checks, %ld failures\n", (long)sTestChecks, (long)sTestFailures); \
    return sTestFailures ? 1 : 0; \
} while (0)
