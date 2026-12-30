#import "krw_api_internal.h"
#import "../clearsword/poc.h"
#import "../clearsword/krw.h"
#import <sys/sysctl.h>
#import <string.h>

static KRWContext *gContext;
static krw_log_block_t gLogger;
static NSString *gLastError = @"";
static KRWBackend gBackend = KRWBackendUnsupported;
static BOOL gClearSwordReady;
static KRWInfo gClearSwordInfo;
static const NSTimeInterval KRWTransportQuiesceTimeout = 180.0;

static BOOL KRWVersionAtLeast(NSOperatingSystemVersion version,
                              NSInteger major, NSInteger minor,
                              NSInteger patch) {
    if (version.majorVersion != major) return version.majorVersion > major;
    if (version.minorVersion != minor) return version.minorVersion > minor;
    return version.patchVersion >= patch;
}

static BOOL KRWVersionAtMost(NSOperatingSystemVersion version,
                             NSInteger major, NSInteger minor,
                             NSInteger patch) {
    if (version.majorVersion != major) return version.majorVersion < major;
    if (version.minorVersion != minor) return version.minorVersion < minor;
    return version.patchVersion <= patch;
}

KRWBackend krw_backend_for_os_version(NSOperatingSystemVersion version) {
    if (KRWVersionAtLeast(version, 15, 0, 0) &&
        KRWVersionAtMost(version, 26, 0, 1)) {
        return KRWBackendClearSword;
    }
    if (KRWVersionAtLeast(version, 27, 0, 0) &&
        KRWVersionAtMost(version, 27, 2, 1)) {
        return KRWBackendTerminus;
    }
    return KRWBackendUnsupported;
}

KRWBackend krw_active_backend(void) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        return gBackend;
    } @finally {
        [lock unlock];
    }
}

static BOOL KRWClearSwordDeviceSupported(NSString **failure) {
    char machine[256] = {0};
    size_t size = sizeof machine - 1;
    if (sysctlbyname("hw.machine", machine, &size, NULL, 0) != 0 ||
        !machine[0]) {
        if (failure) *failure = @"could not identify this device";
        return NO;
    }
    if (strncmp(machine, "iPhone17,", 9) == 0) {
        if (failure) *failure = [NSString stringWithFormat:
            @"ClearSword's A18 device path is not implemented (%s)", machine];
        return NO;
    }
    return YES;
}

KRWContext *KRWAPIContext(void) {
    return gContext;
}

void KRWAPIClearError(void) {
    gLastError = @"";
}

NSRecursiveLock *KRWAPILock(void) {
    static NSRecursiveLock *lock;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        lock = [NSRecursiveLock new];
        lock.name = @"Terminus.krw";
    });
    return lock;
}

static void KRWAPILog(NSString *message) {
    if (gLogger) gLogger(message ?: @"");
}

// Initialization can fail after a temporary read session redirects a cache,
// after ANE work starts, or after the socket carrier owns kernel state. Restore
// cache pointers, drain ANE work, then release the selected carrier in that
// order. A failed step retains the context for krw_deinit or the next krw_init.
static BOOL KRWAPICleanupContext(NSString **details) {
    if (!gContext) return YES;

    NSError *bulkError = nil;
    if (![gContext endBulkSessionIfActiveWithError:&bulkError]) {
        if (details) {
            *details = [NSString stringWithFormat:@"bulk: %@",
                bulkError.localizedDescription ?: @"restore failed"];
        }
        return NO;
    }

    NSError *quiesceError = nil;
    if (![gContext quiesceTransportWithTimeout:KRWTransportQuiesceTimeout
                                         error:&quiesceError]) {
        if (details) {
            *details = [NSString stringWithFormat:@"transport: %@",
                quiesceError.localizedDescription ?: @"drain failed"];
        }
        return NO;
    }

    NSError *teardownError = nil;
    if (![gContext teardownWithError:&teardownError]) {
        if (details) {
            *details = [NSString stringWithFormat:@"carrier: %@",
                teardownError.localizedDescription ?: @"restore failed"];
        }
        return NO;
    }

    gContext.ready = NO;
    gContext = nil;
    return YES;
}

static int KRWAPIFailInitialization(KRWStatus status, NSString *message) {
    NSString *cleanupDetails = nil;
    if (!KRWAPICleanupContext(&cleanupDetails)) {
        message = [message stringByAppendingFormat:@"; cleanup incomplete: %@",
            cleanupDetails ?: @"unknown failure"];
    } else {
        gBackend = KRWBackendUnsupported;
    }
    return KRWAPISetError(status, message);
}

int KRWAPISetError(KRWStatus status, NSString *message) {
    gLastError = [message copy] ?: @"unknown KRW error";
    KRWAPILog([NSString stringWithFormat:@"KRW error %ld: %@",
        (long)status, gLastError]);
    return (int)status;
}

int KRWAPIValidateBuffer(uint64_t address,
                         const void *buffer,
                         size_t size,
                         NSString *operation) {
    if (!gContext.primitiveActive && !gClearSwordReady) {
        return KRWAPISetError(KRWStatusNotReady, @"KRW is not initialized");
    }
    if (size == 0) return KRWStatusOK;
    if (!buffer) {
        return KRWAPISetError(KRWStatusInvalidArgument,
            [NSString stringWithFormat:@"%@ buffer is null", operation]);
    }

    uint64_t end = 0;
    if (!KRWIsCanonicalKernelAddress(address) ||
        __builtin_add_overflow(address, (uint64_t)size - 1, &end) ||
        !KRWIsCanonicalKernelAddress(end)) {
        return KRWAPISetError(KRWStatusOutOfRange,
            [NSString stringWithFormat:
                @"%@ range %@+0x%zx is not canonical kernel memory",
                operation, KRWHex64(address), size]);
    }
    return KRWStatusOK;
}

int krw_init(krw_log_block_t logger) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        if (logger) gLogger = [logger copy];
        NSOperatingSystemVersion version =
            NSProcessInfo.processInfo.operatingSystemVersion;
        KRWBackend requestedBackend = krw_backend_for_os_version(version);
        if (requestedBackend == KRWBackendUnsupported) {
            return KRWAPISetError(KRWStatusPrimitiveFailed,
                [NSString stringWithFormat:
                    @"no confirmed kernel backend for iOS %ld.%ld.%ld",
                    (long)version.majorVersion, (long)version.minorVersion,
                    (long)version.patchVersion]);
        }
        if (gClearSwordReady && requestedBackend == KRWBackendClearSword) {
            KRWAPIClearError();
            return KRWStatusOK;
        }
        if (gContext.primitiveActive &&
            requestedBackend == KRWBackendTerminus) {
            KRWAPIClearError();
            return KRWStatusOK;
        }
        if (gContext) {
            NSString *cleanupDetails = nil;
            if (!KRWAPICleanupContext(&cleanupDetails)) {
                return KRWAPISetError(KRWStatusNotReady,
                    [NSString stringWithFormat:
                        @"previous KRW setup cleanup is incomplete: %@",
                        cleanupDetails ?: @"unknown failure"]);
            }
        }
        if (requestedBackend == KRWBackendClearSword) {
            NSString *deviceFailure = nil;
            if (!KRWClearSwordDeviceSupported(&deviceFailure)) {
                return KRWAPISetError(KRWStatusPrimitiveFailed,
                    deviceFailure ?: @"ClearSword does not support this device");
            }
            gBackend = KRWBackendClearSword;
            KRWAPILog(@"ClearSword selected for the running iOS version");
            int result = clearsword_run();
            if (result != 0 ||
                clearsword_kernel_info(&gClearSwordInfo.kernelBase,
                                      &gClearSwordInfo.kernelSlide) != 0) {
                gBackend = KRWBackendUnsupported;
                memset(&gClearSwordInfo, 0, sizeof gClearSwordInfo);
                return KRWAPISetError(KRWStatusPrimitiveFailed,
                    [NSString stringWithFormat:
                        @"ClearSword failed to establish kernel read/write (%d)",
                        result]);
            }
            gClearSwordReady = YES;
            KRWAPIClearError();
            KRWAPILog([NSString stringWithFormat:
                @"ClearSword kernel read/write ready: slide=%@ base=%@",
                KRWHex64(gClearSwordInfo.kernelSlide),
                KRWHex64(gClearSwordInfo.kernelBase)]);
            return KRWStatusOK;
        }

        gBackend = KRWBackendTerminus;
        gContext = [[KRWContext alloc] initWithLogger:gLogger];

        NSError *error = nil;
        if (![gContext initializeWithError:&error]) {
            return KRWAPIFailInitialization(KRWStatusPrimitiveFailed,
                error.localizedDescription ?: gContext.lastError);
        }
        if (!gContext.ready) {
            return KRWAPIFailInitialization(KRWStatusNotReady,
                @"KRW initialization returned not-ready");
        }

        if (![gContext activatePrimitiveWithError:&error]) {
            NSString *message = error.localizedDescription ?:
                gContext.lastError ?: @"KRW primitive activation failed";
            return KRWAPIFailInitialization(KRWStatusPrimitiveFailed, message);
        }

        KRWAPIClearError();
        KRWAPILog([NSString stringWithFormat:
            @"KRW ready: slide=%@ base=%@", KRWHex64(gContext.slide),
            KRWHex64(gContext.runtimeKernelBase)]);
        return KRWStatusOK;
    } @finally {
        [lock unlock];
    }
}

int krw_deinit(void) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        if (gBackend == KRWBackendClearSword && gClearSwordReady) {
            KRWAPILog(@"ClearSword kernel read/write remains active until process exit");
            KRWAPIClearError();
            return KRWStatusOK;
        }
        NSString *cleanupDetails = nil;
        if (!KRWAPICleanupContext(&cleanupDetails)) {
            return KRWAPISetError(KRWStatusPrimitiveFailed,
                [NSString stringWithFormat:@"KRW cleanup incomplete: %@",
                    cleanupDetails ?: @"unknown failure"]);
        }
        KRWAPILog(@"KRW stopped");
        gLogger = nil;
        gBackend = KRWBackendUnsupported;
        KRWAPIClearError();
        return KRWStatusOK;
    } @finally {
        [lock unlock];
    }
}

int krw_kreadbuf(uint64_t address, void *output, size_t size) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        int status = KRWAPIValidateBuffer(address, output, size, @"kreadbuf");
        if (status != KRWStatusOK || size == 0) return status;

        if (gBackend == KRWBackendClearSword) {
            kread_length(address, output, size);
            KRWAPIClearError();
            return KRWStatusOK;
        }

        NSError *error = nil;
        if (![gContext readAtAddress:address output:output size:size
                               error:&error]) {
            return KRWAPISetError(KRWStatusPrimitiveFailed,
                [NSString stringWithFormat:@"kreadbuf %@ failed: %@",
                    KRWHex64(address),
                    error.localizedDescription ?: gContext.lastError]);
        }
        KRWAPIClearError();
        return KRWStatusOK;
    } @finally {
        [lock unlock];
    }
}

int krw_kwritebuf(uint64_t address, const void *input, size_t size) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        int status = KRWAPIValidateBuffer(address, input, size, @"kwritebuf");
        if (status != KRWStatusOK || size == 0) return status;

        if (gBackend == KRWBackendClearSword) {
            kwrite_length(address, (void *)input, size);
            KRWAPIClearError();
            return KRWStatusOK;
        }

        NSError *error = nil;
        if (![gContext writeAtAddress:address input:input size:size
                                error:&error]) {
            return KRWAPISetError(KRWStatusPrimitiveFailed,
                [NSString stringWithFormat:@"kwritebuf %@ failed: %@",
                    KRWHex64(address),
                    error.localizedDescription ?: gContext.lastError]);
        }
        KRWAPIClearError();
        return KRWStatusOK;
    } @finally {
        [lock unlock];
    }
}

BOOL krw_is_ready(void) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        return gContext.primitiveActive || gClearSwordReady;
    } @finally {
        [lock unlock];
    }
}

KRWInfo krw_info(void) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        KRWInfo info = {0};
        if (gClearSwordReady) return gClearSwordInfo;
        if (!gContext.primitiveActive) return info;
        info.kernelSlide = gContext.slide;
        info.kernelBase = gContext.runtimeKernelBase;
        return info;
    } @finally {
        [lock unlock];
    }
}

uint64_t krw_current_proc(void) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        return gClearSwordReady ? clearsword_current_proc() : 0;
    } @finally {
        [lock unlock];
    }
}

uint64_t krw_current_task(void) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        return gClearSwordReady ? clearsword_current_task() : 0;
    } @finally {
        [lock unlock];
    }
}

NSString *krw_last_error(void) {
    NSRecursiveLock *lock = KRWAPILock();
    [lock lock];
    @try {
        return [gLastError copy] ?: @"";
    } @finally {
        [lock unlock];
    }
}
