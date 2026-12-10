#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <math.h>
#include <unistd.h>
#include <signal.h>
#include <dispatch/dispatch.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <IOKit/IOMessage.h>
#include <IOKit/pwr_mgt/IOPMLib.h>

static const char *BD_CLI = "/Applications/BetterDisplay.app/Contents/MacOS/BetterDisplay";
static const char *DISPLAY_NAME = "VG2781-5K";

static dispatch_queue_t g_sync_queue = NULL;
static dispatch_block_t g_pending_block = NULL;
static io_connect_t g_root_port = 0;
static bool g_was_asleep = false;

static bool run_cmd_capture(const char *cmd, char *out, size_t out_sz) {
    out[0] = '\0';
    FILE *fp = popen(cmd, "r");
    if (!fp) return false;
    size_t n = fread(out, 1, out_sz - 1, fp);
    out[n] = '\0';
    pclose(fp);
    while (n > 0 && (out[n - 1] == '\n' || out[n - 1] == '\r' || out[n - 1] == ' ')) {
        out[--n] = '\0';
    }
    return n > 0;
}

static void sync_brightness(const char *reason) {
    if (access(BD_CLI, X_OK) != 0) return;

    char cmd[512];
    char remembered_str[64];
    snprintf(cmd, sizeof(cmd), "'%s' get -name='%s' -hardwareBrightness 2>/dev/null", BD_CLI, DISPLAY_NAME);
    if (!run_cmd_capture(cmd, remembered_str, sizeof(remembered_str))) {
        fprintf(stderr, "[VG2781-Sync] (%s) Could not read remembered hardwareBrightness\n", reason);
        return;
    }

    char *endp = NULL;
    double remembered = strtod(remembered_str, &endp);
    if (endp == remembered_str || remembered < 0.0 || remembered > 1.0) {
        fprintf(stderr, "[VG2781-Sync] (%s) Invalid hardwareBrightness: %s\n", reason, remembered_str);
        return;
    }

    int expected_vcp = (int)llround(remembered * 100.0);
    char actual_str[64];
    snprintf(cmd, sizeof(cmd), "'%s' get -name='%s' -ddc -vcp=0x10 2>/dev/null", BD_CLI, DISPLAY_NAME);
    bool got_actual = run_cmd_capture(cmd, actual_str, sizeof(actual_str));
    int actual_vcp = got_actual ? atoi(actual_str) : -1;

    if (got_actual && abs(actual_vcp - expected_vcp) <= 2) {
        fprintf(stderr, "[VG2781-Sync] (%s) OK: monitor VCP 0x10=%d matches remembered %d%%\n",
                reason, actual_vcp, expected_vcp);
        fflush(stderr);
        return;
    }

    fprintf(stderr, "[VG2781-Sync] (%s) Mismatch: monitor VCP 0x10=%s, remembered=%d%% -> reapplying DDC...\n",
            reason, got_actual ? actual_str : "unknown", expected_vcp);
    fflush(stderr);

    snprintf(cmd, sizeof(cmd), "'%s' set -name='%s' -hardwareBrightness='%s' >/dev/null 2>&1",
             BD_CLI, DISPLAY_NAME, remembered_str);
    system(cmd);

    sleep(1);
    char verify_str[64];
    snprintf(cmd, sizeof(cmd), "'%s' get -name='%s' -ddc -vcp=0x10 2>/dev/null", BD_CLI, DISPLAY_NAME);
    if (run_cmd_capture(cmd, verify_str, sizeof(verify_str)) && abs(atoi(verify_str) - expected_vcp) <= 2) {
        fprintf(stderr, "[VG2781-Sync] (%s) Reapplied successfully! VCP 0x10 is now %s\n", reason, verify_str);
    } else {
        fprintf(stderr, "[VG2781-Sync] (%s) Retrying DDC reapply...\n", reason);
        snprintf(cmd, sizeof(cmd), "'%s' set -name='%s' -hardwareBrightness='%s' >/dev/null 2>&1",
                 BD_CLI, DISPLAY_NAME, remembered_str);
        system(cmd);
    }
    fflush(stderr);
}

static void schedule_sync(double delay_sec, const char *reason) {
    char *reason_copy = strdup(reason);
    dispatch_async(g_sync_queue, ^{
        if (g_pending_block) {
            dispatch_block_cancel(g_pending_block);
            g_pending_block = NULL;
        }
        dispatch_block_t blk = dispatch_block_create(0, ^{
            sync_brightness(reason_copy);
            free(reason_copy);
        });
        g_pending_block = blk;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay_sec * NSEC_PER_SEC)), g_sync_queue, blk);
    });
}

static void power_callback(void *refcon, io_service_t service, natural_t msg_type, void *msg_arg) {
    (void)refcon;
    (void)service;
    switch (msg_type) {
        case kIOMessageCanSystemSleep:
            IOAllowPowerChange(g_root_port, (long)msg_arg);
            break;
        case kIOMessageSystemWillSleep:
            g_was_asleep = true;
            IOAllowPowerChange(g_root_port, (long)msg_arg);
            break;
        case kIOMessageSystemHasPoweredOn:
            g_was_asleep = false;
            schedule_sync(4.0, "systemWake");
            break;
        default:
            break;
    }
}

static void poll_display_sleep(CFRunLoopTimerRef timer, void *info) {
    (void)timer;
    (void)info;
    CGDirectDisplayID main_id = CGMainDisplayID();
    bool asleep = (main_id != 0) && (CGDisplayIsAsleep(main_id) != 0);
    if (asleep) {
        g_was_asleep = true;
    } else if (g_was_asleep) {
        g_was_asleep = false;
        schedule_sync(3.5, "displayWake");
    }
}

static void handle_signal(int sig) {
    (void)sig;
    exit(0);
}

int main(void) {
    signal(SIGINT, handle_signal);
    signal(SIGTERM, handle_signal);

    g_sync_queue = dispatch_queue_create("vg2781.brightness.sync", DISPATCH_QUEUE_SERIAL);

    IONotificationPortRef notify_port = NULL;
    io_object_t notifier = 0;
    g_root_port = IORegisterForSystemPower(NULL, &notify_port, power_callback, &notifier);
    if (g_root_port && notify_port) {
        CFRunLoopAddSource(CFRunLoopGetCurrent(),
                           IONotificationPortGetRunLoopSource(notify_port),
                           kCFRunLoopCommonModes);
    }

    CFRunLoopTimerRef timer = CFRunLoopTimerCreate(
        kCFAllocatorDefault,
        CFAbsoluteTimeGetCurrent() + 3.0,
        3.0,
        0,
        0,
        poll_display_sleep,
        NULL
    );
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, kCFRunLoopCommonModes);

    fprintf(stderr, "[VG2781-Sync] Started (ultra-light C daemon for %s)\n", DISPLAY_NAME);
    fflush(stderr);

    schedule_sync(6.0, "boot");

    CFRunLoopRun();
    return 0;
}
