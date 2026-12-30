#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef void (^krw_log_block_t)(NSString *line);

typedef NS_ENUM(NSInteger, KRWStatus) {
    KRWStatusOK = 0,
    KRWStatusNotReady = -1,
    KRWStatusInvalidArgument = -2,
    KRWStatusOutOfRange = -3,
    KRWStatusPrimitiveFailed = -4,
};

/// Runtime kernel addresses for the active session. Both values are measured
/// in bytes. `kernelBase` is the loaded Mach-O header address and
/// `kernelSlide` is the amount added to an unslid kernelcache address.
typedef struct {
    uint64_t kernelSlide;
    uint64_t kernelBase;
} KRWInfo;

typedef NS_ENUM(NSInteger, KRWBackend) {
    KRWBackendUnsupported = 0,
    KRWBackendClearSword,
    KRWBackendTerminus,
};

/// Selects a backend from the OS version ranges each implementation supports.
FOUNDATION_EXPORT KRWBackend krw_backend_for_os_version(
    NSOperatingSystemVersion version);
FOUNDATION_EXPORT KRWBackend krw_active_backend(void);

/// Initializes one process-wide kernel read/write session. Terminus selects
/// the usable carrier from the running kernel and ANE; ClearSword is selected
/// on compatible iOS 15.0-26.0.1 systems. A successful return guarantees that
/// both buffer functions below are available. Calls are
/// serialized, so callers can use the API from different threads. A repeated
/// call returns success when the existing session is ready. After a setup
/// failure, the next call finishes any incomplete cleanup before it retries.
FOUNDATION_EXPORT int krw_init(krw_log_block_t _Nullable logger);

/// Restores kernel state owned by the session and releases its resources.
/// Call this before the process exits. The socket carrier uses an app-backed
/// receive-queue header until this function restores the six kernel queue
/// words. Closing that socket first can panic the kernel. ClearSword retains
/// its socket references until process exit and is not torn down here.
FOUNDATION_EXPORT int krw_deinit(void);

/// Copies `size` bytes from mapped kernel virtual address `kaddr` into the
/// caller-owned `output` buffer. The range can be unaligned and can cross
/// kernel pages. A zero-byte request succeeds without accessing either range.
FOUNDATION_EXPORT int krw_kreadbuf(uint64_t kaddr,
                                   void *output,
                                   size_t size);

/// Copies `size` bytes from the caller-owned `input` buffer to mapped kernel
/// virtual address `kaddr`. Terminus preserves bytes outside the requested
/// range. ClearSword writes through 32-byte read/modify/write windows and does
/// not provide atomic 64-bit stores.
FOUNDATION_EXPORT int krw_kwritebuf(uint64_t kaddr,
                                    const void *input,
                                    size_t size);

FOUNDATION_EXPORT BOOL krw_is_ready(void);
FOUNDATION_EXPORT KRWInfo krw_info(void);
FOUNDATION_EXPORT NSString *krw_last_error(void);
FOUNDATION_EXPORT uint64_t krw_current_proc(void);
FOUNDATION_EXPORT uint64_t krw_current_task(void);

NS_ASSUME_NONNULL_END
