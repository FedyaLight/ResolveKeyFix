#include <ApplicationServices/ApplicationServices.h>
#include <Carbon/Carbon.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <errno.h>
#include <fcntl.h>
#include <libproc.h>
#include <mach-o/dyld.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <signal.h>
#include <stdarg.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/time.h>
#include <sys/un.h>
#include <time.h>
#include <unistd.h>

// Objective-C autorelease pool runtime entry points (avoids leaking temporary Foundation objects).
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *pool);

// Exported Blood state machine entry points (core.blood).
extern uint64_t rkf_sm_create(
    const uint8_t *shortcut_ptr, size_t shortcut_len,
    const uint8_t *initial_ptr, size_t initial_len,
    uint8_t enabled, uint8_t fix_mods, uint8_t restore_on_leave
);
extern void rkf_sm_destroy(uint64_t handle);
extern uint8_t rkf_sm_classify_focus(
    const uint8_t *role_ptr, size_t role_len,
    const uint8_t *subrole_ptr, size_t subrole_len,
    uint8_t val_settable, uint8_t sel_settable
);
extern uint8_t rkf_sm_resolve_shortcut(
    const uint8_t *sources_tsv_ptr, size_t sources_tsv_len,
    const uint8_t *preferred_ptr, size_t preferred_len,
    uint8_t *out_id_ptr, size_t out_id_cap,
    uint32_t *out_len
);
extern uint8_t rkf_sm_on_resolve_activated(
    uint64_t handle, uint8_t is_text, int64_t gen,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern uint8_t rkf_sm_on_resolve_deactivated(
    uint64_t handle,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern uint8_t rkf_sm_on_focus_changed(
    uint64_t handle, uint8_t is_text, int64_t gen,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern uint8_t rkf_sm_on_modifier_changed(
    uint64_t handle, uint8_t active,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern void rkf_sm_on_space_with_mod(uint64_t handle, uint8_t is_sys_hotkey);
extern uint8_t rkf_sm_on_escape(
    uint64_t handle,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern void rkf_sm_on_manual_layout(uint64_t handle, const uint8_t *new_id_ptr, size_t new_id_len);
extern void rkf_sm_on_programmatic_applied(uint64_t handle, const uint8_t *new_id_ptr, size_t new_id_len);
extern uint8_t rkf_sm_on_quit(
    uint64_t handle,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern uint8_t rkf_sm_set_enabled(
    uint64_t handle, uint8_t enabled,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern void rkf_sm_set_flags(uint64_t handle, uint8_t fix_mods, uint8_t restore_on_leave);
extern uint8_t rkf_sm_set_shortcut_id(
    uint64_t handle,
    const uint8_t *shortcut_ptr, size_t shortcut_len,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern uint8_t rkf_sm_on_sources_changed(
    uint64_t handle,
    const uint8_t *sources_tsv_ptr, size_t sources_tsv_len,
    const uint8_t *preferred_ptr, size_t preferred_len,
    uint8_t *out_target_ptr, size_t out_target_cap,
    uint32_t *out_len, uint8_t *out_reason
);
extern void rkf_sm_get_state(
    uint64_t handle,
    uint8_t *out_mode, uint8_t *out_is_enabled, uint8_t *out_is_active,
    uint8_t *cur_buf, size_t cur_cap, uint32_t *cur_len,
    uint8_t *usr_buf, size_t usr_cap, uint32_t *usr_len,
    uint8_t *sc_buf, size_t sc_cap, uint32_t *sc_len
);

// --- Constants & Limits ---

#define RKF_MAX_SOURCES      128
#define RKF_ID_CAP           256
#define RKF_NAME_CAP         256
#define RKF_LANG_CAP         32
#define RKF_LOG_CAP          100
#define RKF_LOG_LINE_CAP     192
#define RKF_MAX_RECHECKS     2

#define RKF_VK_RETURN        36
#define RKF_VK_M             46
#define RKF_VK_TAB           48
#define RKF_VK_SPACE         49
#define RKF_VK_ESCAPE        53
#define RKF_VK_KP_ENTER      76
#define RKF_VK_F2            120

typedef struct {
    char id[RKF_ID_CAP];
    char name[RKF_NAME_CAP];
    char lang[RKF_LANG_CAP];
    bool is_ascii;
    TISInputSourceRef ref;
} RkfSource;

typedef struct {
    bool present;
    char role[64];
    char subrole[64];
    bool val_settable;
    bool sel_settable;
    bool editable;
} RkfFocusSnapshot;

typedef struct {
    bool enabled;
    bool fix_modifiers_in_text_fields;
    bool restore_layout_on_leave;
    char shortcut_layout_id[RKF_ID_CAP];
} RkfConfig;

// --- Daemon State (single-threaded on main CFRunLoop) ---

static uint64_t g_sm = 0;
static RkfConfig g_cfg = { true, true, true, "" };
static char g_config_path[1024] = {0};
static char g_pid_path[1024] = {0};
static char g_sock_path[1024] = {0};

static RkfSource g_sources[RKF_MAX_SOURCES];
static size_t g_source_count = 0;

static bool g_sys_hk_cmd = false;
static bool g_sys_hk_ctrl = false;
static bool g_sys_hk_opt = false;

static bool g_prog_guard_active = false;
static char g_prog_guard_id[RKF_ID_CAP] = {0};
static CFAbsoluteTime g_prog_guard_expires = 0.0;
static char g_last_known_layout[RKF_ID_CAP] = {0};

static bool g_trusted = false;
static bool g_resolve_running = false;
static bool g_resolve_active = false;
static pid_t g_resolve_pid = 0;
static bool g_last_mod_active = false;

static pid_t g_ax_observed_pid = 0;
static AXUIElementRef g_ax_app = NULL;
static AXObserverRef g_ax_observer = NULL;
static AXUIElementRef g_last_focused_el = NULL;
static int64_t g_element_generation = 0;
static RkfFocusSnapshot g_last_focus = {0};

static CFMachPortRef g_event_tap = NULL;
static CFRunLoopSourceRef g_tap_src = NULL;
static CFRunLoopTimerRef g_trust_timer = NULL;
static CFRunLoopTimerRef g_recheck_timers[RKF_MAX_RECHECKS] = { NULL, NULL };

static int g_sig_pipe[2] = { -1, -1 };
static int g_ipc_fd = -1;
static CFFileDescriptorRef g_ipc_cf_fd = NULL;
static CFRunLoopSourceRef g_ipc_src = NULL;

static id g_ws_observer = nil;

// On-demand in-memory diagnostic log (off by default, cleared when disabled).
static bool g_logging_enabled = false;
static char g_log_ring[RKF_LOG_CAP][RKF_LOG_LINE_CAP];
static size_t g_log_head = 0;
static size_t g_log_count = 0;

// Forward declarations.
static void rkf_start_monitoring(void);
static void rkf_stop_monitoring(void);
static void rkf_cancel_rechecks(void);
static void rkf_schedule_rechecks(double d1, double d2);
static void rkf_handle_resolve_activated(pid_t pid);
static void rkf_handle_resolve_deactivated(void);
static bool rkf_query_current_focus(pid_t pid, RkfFocusSnapshot *out_snap, int64_t *out_gen);
static void rkf_process_focus(const RkfFocusSnapshot *snap, int64_t gen, const char *source);
static void rkf_poll_manual_change(void);

// --- Logging ---

static void rkf_log_clear(void) {
    g_log_head = 0;
    g_log_count = 0;
}

static void rkf_log_append(const char *fmt, ...) {
    if (!g_logging_enabled) return;
    struct timeval tv;
    gettimeofday(&tv, NULL);
    struct tm tmv;
    localtime_r(&tv.tv_sec, &tmv);

    char msg[RKF_LOG_LINE_CAP];
    int prefix = snprintf(
        msg, sizeof(msg), "[%02d:%02d:%02d.%03d] ",
        tmv.tm_hour, tmv.tm_min, tmv.tm_sec, (int)(tv.tv_usec / 1000)
    );
    if (prefix < 0) prefix = 0;
    if ((size_t)prefix < sizeof(msg)) {
        va_list ap;
        va_start(ap, fmt);
        vsnprintf(msg + prefix, sizeof(msg) - (size_t)prefix, fmt, ap);
        va_end(ap);
    }

    size_t slot = (g_log_head + g_log_count) % RKF_LOG_CAP;
    if (g_log_count == RKF_LOG_CAP) {
        g_log_head = (g_log_head + 1) % RKF_LOG_CAP;
    } else {
        g_log_count++;
    }
    snprintf(g_log_ring[slot], RKF_LOG_LINE_CAP, "%s", msg);
}

static const char *rkf_reason_str(uint8_t reason) {
    switch (reason) {
        case 0:  return "Entered Resolve in a text field";
        case 1:  return "Entered Resolve outside a text field";
        case 2:  return "Left Resolve";
        case 3:  return "Focused a text field";
        case 4:  return "Left a text field";
        case 5:  return "Held Cmd/Ctrl";
        case 6:  return "Released Cmd/Ctrl";
        case 7:  return "Pressed Escape";
        case 8:  return "Stopped ResolveKeyFix";
        case 9:  return "Paused";
        case 10: return "Enabled";
        case 11: return "Changed shortcut layout";
        default: return "Layout switched";
    }
}

static const char *rkf_mode_str(uint8_t mode) {
    switch (mode) {
        case 0: return "Paused";
        case 1: return "Waiting for Resolve";
        case 2: return "No ASCII layout";
        case 3: return "Shortcuts";
        case 4: return "Text field";
        case 5: return "Cmd/Ctrl shortcut";
        case 6: return "Manual layout";
        default: return "Unknown";
    }
}

// --- CFString / JSON Helpers ---

static void rkf_cfstr_to_cstr(CFStringRef s, char *out, size_t cap) {
    if (!out || cap == 0) return;
    out[0] = '\0';
    if (!s || CFGetTypeID(s) != CFStringGetTypeID()) return;
    if (!CFStringGetCString(s, out, (CFIndex)cap, kCFStringEncodingUTF8)) {
        CFRange rng = CFRangeMake(0, CFStringGetLength(s));
        CFIndex used = 0;
        CFStringGetBytes(s, rng, kCFStringEncodingUTF8, '?', false, (UInt8 *)out, (CFIndex)(cap - 1), &used);
        out[used] = '\0';
    }
}

typedef struct {
    char *buf;
    size_t len;
    size_t cap;
} RkfStrBuf;

static void rkf_sb_init(RkfStrBuf *sb, char *buf, size_t cap) {
    sb->buf = buf;
    sb->len = 0;
    sb->cap = cap;
    if (cap > 0) buf[0] = '\0';
}

static void rkf_sb_append_raw(RkfStrBuf *sb, const char *s) {
    if (!s || sb->cap == 0) return;
    while (*s && sb->len + 1 < sb->cap) {
        sb->buf[sb->len++] = *s++;
    }
    sb->buf[sb->len] = '\0';
}

static void rkf_sb_append_json_str(RkfStrBuf *sb, const char *s) {
    rkf_sb_append_raw(sb, "\"");
    if (s) {
        for (const unsigned char *p = (const unsigned char *)s; *p; p++) {
            if (sb->len + 8 >= sb->cap) break;
            unsigned char c = *p;
            if (c == '"') {
                rkf_sb_append_raw(sb, "\\\"");
            } else if (c == '\\') {
                rkf_sb_append_raw(sb, "\\\\");
            } else if (c == '\n') {
                rkf_sb_append_raw(sb, "\\n");
            } else if (c == '\r') {
                rkf_sb_append_raw(sb, "\\r");
            } else if (c == '\t') {
                rkf_sb_append_raw(sb, "\\t");
            } else if (c < 0x20) {
                char esc[8];
                snprintf(esc, sizeof(esc), "\\u%04x", (unsigned)c);
                rkf_sb_append_raw(sb, esc);
            } else {
                sb->buf[sb->len++] = (char)c;
                sb->buf[sb->len] = '\0';
            }
        }
    }
    rkf_sb_append_raw(sb, "\"");
}

static void rkf_sb_append_fmt(RkfStrBuf *sb, const char *fmt, ...) {
    if (sb->len + 1 >= sb->cap) return;
    va_list ap;
    va_start(ap, fmt);
    int n = vsnprintf(sb->buf + sb->len, sb->cap - sb->len, fmt, ap);
    va_end(ap);
    if (n > 0) {
        size_t adv = (size_t)n;
        if (sb->len + adv >= sb->cap) {
            sb->len = sb->cap - 1;
        } else {
            sb->len += adv;
        }
    }
}

// --- Minimal JSON Config Parser ---

static bool rkf_json_bool(const char *json, const char *key, bool def_val) {
    const char *p = strstr(json, key);
    if (!p) return def_val;
    p += strlen(key);
    while (*p == ' ' || *p == '\t' || *p == ':' || *p == '\n' || *p == '\r') p++;
    if (strncmp(p, "true", 4) == 0) return true;
    if (strncmp(p, "false", 5) == 0) return false;
    return def_val;
}

static void rkf_json_str(const char *json, const char *key, char *out, size_t cap) {
    out[0] = '\0';
    const char *p = strstr(json, key);
    if (!p) return;
    p += strlen(key);
    while (*p == ' ' || *p == '\t' || *p == ':' || *p == '\n' || *p == '\r') p++;
    if (*p != '"') return;
    p++;
    size_t i = 0;
    while (*p && *p != '"' && i + 1 < cap) {
        if (*p == '\\' && p[1]) {
            p++;
            if (*p == 'n') out[i++] = '\n';
            else if (*p == 't') out[i++] = '\t';
            else out[i++] = *p;
        } else {
            out[i++] = *p;
        }
        p++;
    }
    out[i] = '\0';
}

static RkfConfig rkf_load_config(const char *path) {
    RkfConfig cfg = { true, true, true, "" };
    if (!path || path[0] == '\0') return cfg;
    FILE *f = fopen(path, "rb");
    if (!f) return cfg;
    char buf[4096];
    size_t n = fread(buf, 1, sizeof(buf) - 1, f);
    fclose(f);
    buf[n] = '\0';
    cfg.enabled = rkf_json_bool(buf, "\"enabled\"", true);
    cfg.fix_modifiers_in_text_fields = rkf_json_bool(buf, "\"fix_modifiers_in_text_fields\"", true);
    cfg.restore_layout_on_leave = rkf_json_bool(buf, "\"restore_layout_on_leave\"", true);
    rkf_json_str(buf, "\"shortcut_layout_id\"", cfg.shortcut_layout_id, sizeof(cfg.shortcut_layout_id));
    return cfg;
}

// --- TIS Input Sources ---

static void rkf_clear_sources(void) {
    for (size_t i = 0; i < g_source_count; i++) {
        if (g_sources[i].ref) {
            CFRelease(g_sources[i].ref);
            g_sources[i].ref = NULL;
        }
    }
    g_source_count = 0;
}

static void rkf_tis_str_prop(TISInputSourceRef src, CFStringRef key, char *out, size_t cap) {
    out[0] = '\0';
    CFTypeRef val = TISGetInputSourceProperty(src, key);
    if (val && CFGetTypeID(val) == CFStringGetTypeID()) {
        rkf_cfstr_to_cstr((CFStringRef)val, out, cap);
    }
}

static bool rkf_tis_bool_prop(TISInputSourceRef src, CFStringRef key) {
    CFTypeRef val = TISGetInputSourceProperty(src, key);
    if (val && CFGetTypeID(val) == CFBooleanGetTypeID()) {
        return CFBooleanGetValue((CFBooleanRef)val);
    }
    return false;
}

static void rkf_tis_primary_lang(TISInputSourceRef src, char *out, size_t cap) {
    out[0] = '\0';
    CFTypeRef val = TISGetInputSourceProperty(src, kTISPropertyInputSourceLanguages);
    if (val && CFGetTypeID(val) == CFArrayGetTypeID()) {
        CFArrayRef arr = (CFArrayRef)val;
        if (CFArrayGetCount(arr) > 0) {
            CFTypeRef first = CFArrayGetValueAtIndex(arr, 0);
            if (first && CFGetTypeID(first) == CFStringGetTypeID()) {
                rkf_cfstr_to_cstr((CFStringRef)first, out, cap);
            }
        }
    }
}

static void rkf_refresh_sources(void) {
    rkf_clear_sources();
    CFArrayRef list = TISCreateInputSourceList(NULL, false);
    if (!list) return;

    CFIndex n = CFArrayGetCount(list);
    for (CFIndex i = 0; i < n && g_source_count < RKF_MAX_SOURCES; i++) {
        TISInputSourceRef src = (TISInputSourceRef)CFArrayGetValueAtIndex(list, i);
        if (!src) continue;
        CFTypeRef cat = TISGetInputSourceProperty(src, kTISPropertyInputSourceCategory);
        if (!cat || !CFEqual(cat, kTISCategoryKeyboardInputSource)) continue;
        if (!rkf_tis_bool_prop(src, kTISPropertyInputSourceIsSelectCapable)) continue;
        if (!rkf_tis_bool_prop(src, kTISPropertyInputSourceIsEnabled)) continue;

        char id[RKF_ID_CAP];
        rkf_tis_str_prop(src, kTISPropertyInputSourceID, id, sizeof(id));
        if (id[0] == '\0') continue;

        RkfSource *dst = &g_sources[g_source_count++];
        snprintf(dst->id, sizeof(dst->id), "%s", id);
        rkf_tis_str_prop(src, kTISPropertyLocalizedName, dst->name, sizeof(dst->name));
        if (dst->name[0] == '\0') {
            snprintf(dst->name, sizeof(dst->name), "%s", id);
        }
        rkf_tis_primary_lang(src, dst->lang, sizeof(dst->lang));
        dst->is_ascii = rkf_tis_bool_prop(src, kTISPropertyInputSourceIsASCIICapable);
        dst->ref = (TISInputSourceRef)CFRetain(src);
    }
    CFRelease(list);
}

static const char *rkf_localized_name(const char *id) {
    if (!id || id[0] == '\0') return "-";
    for (size_t i = 0; i < g_source_count; i++) {
        if (strcmp(g_sources[i].id, id) == 0) {
            return g_sources[i].name;
        }
    }
    return id;
}

static size_t rkf_build_sources_tsv(char *buf, size_t cap) {
    RkfStrBuf sb;
    rkf_sb_init(&sb, buf, cap);
    for (size_t i = 0; i < g_source_count; i++) {
        rkf_sb_append_fmt(
            &sb, "%s\t%s\t%d\t%s\n",
            g_sources[i].id,
            g_sources[i].name,
            g_sources[i].is_ascii ? 1 : 0,
            g_sources[i].lang
        );
    }
    return sb.len;
}

static void rkf_refresh_system_hotkeys(void) {
    g_sys_hk_cmd = false;
    g_sys_hk_ctrl = false;
    g_sys_hk_opt = false;

    CFPropertyListRef val = CFPreferencesCopyAppValue(
        CFSTR("AppleSymbolicHotKeys"),
        CFSTR("com.apple.symbolichotkeys")
    );
    if (!val) return;
    if (CFGetTypeID(val) == CFDictionaryGetTypeID()) {
        CFDictionaryRef dict = (CFDictionaryRef)val;
        CFStringRef keys[2] = { CFSTR("60"), CFSTR("61") };
        for (int k = 0; k < 2; k++) {
            CFDictionaryRef entry = (CFDictionaryRef)CFDictionaryGetValue(dict, keys[k]);
            if (!entry || CFGetTypeID(entry) != CFDictionaryGetTypeID()) continue;
            CFTypeRef en = CFDictionaryGetValue(entry, CFSTR("enabled"));
            if (!en || CFGetTypeID(en) != CFBooleanGetTypeID() || !CFBooleanGetValue((CFBooleanRef)en)) continue;
            CFDictionaryRef vdict = (CFDictionaryRef)CFDictionaryGetValue(entry, CFSTR("value"));
            if (!vdict || CFGetTypeID(vdict) != CFDictionaryGetTypeID()) continue;
            CFArrayRef params = (CFArrayRef)CFDictionaryGetValue(vdict, CFSTR("parameters"));
            if (!params || CFGetTypeID(params) != CFArrayGetTypeID() || CFArrayGetCount(params) < 3) continue;
            CFTypeRef flag_ref = CFArrayGetValueAtIndex(params, 2);
            int64_t flags = 0;
            if (flag_ref && CFGetTypeID(flag_ref) == CFNumberGetTypeID() &&
                CFNumberGetValue((CFNumberRef)flag_ref, kCFNumberSInt64Type, &flags)) {
                if ((flags & 0x100000) != 0) g_sys_hk_cmd = true;
                if ((flags & 0x040000) != 0) g_sys_hk_ctrl = true;
                if ((flags & 0x080000) != 0) g_sys_hk_opt = true;
            }
        }
    }
    CFRelease(val);
}

static void rkf_get_current_layout(char *out, size_t cap) {
    out[0] = '\0';
    TISInputSourceRef src = TISCopyCurrentKeyboardInputSource();
    if (!src) return;
    rkf_tis_str_prop(src, kTISPropertyInputSourceID, out, cap);
    CFRelease(src);
}

static TISInputSourceRef rkf_find_source_ref(const char *id) {
    for (size_t i = 0; i < g_source_count; i++) {
        if (strcmp(g_sources[i].id, id) == 0) return g_sources[i].ref;
    }
    return NULL;
}

static bool rkf_select_layout(const char *id) {
    if (!id || id[0] == '\0') return false;
    TISInputSourceRef ref = rkf_find_source_ref(id);
    if (!ref) {
        rkf_refresh_sources();
        ref = rkf_find_source_ref(id);
    }
    if (!ref) return false;

    char current[RKF_ID_CAP];
    rkf_get_current_layout(current, sizeof(current));
    if (strcmp(current, id) == 0) {
        snprintf(g_last_known_layout, sizeof(g_last_known_layout), "%s", id);
        return true;
    }

    g_prog_guard_active = true;
    snprintf(g_prog_guard_id, sizeof(g_prog_guard_id), "%s", id);
    g_prog_guard_expires = CFAbsoluteTimeGetCurrent() + 0.6;

    OSStatus st = TISSelectInputSource(ref);
    if (st != noErr) {
        g_prog_guard_active = false;
        return false;
    }
    snprintf(g_last_known_layout, sizeof(g_last_known_layout), "%s", id);
    return true;
}

static void rkf_apply_action(uint8_t has_action, const char *target, uint32_t target_len, uint8_t reason) {
    if (!has_action || target_len == 0) return;
    char id[RKF_ID_CAP];
    size_t n = target_len < sizeof(id) - 1 ? target_len : sizeof(id) - 1;
    memcpy(id, target, n);
    id[n] = '\0';

    if (rkf_select_layout(id)) {
        rkf_sm_on_programmatic_applied(g_sm, (const uint8_t *)id, strlen(id));
        rkf_log_append("Layout -> %s (%s)", rkf_localized_name(id), rkf_reason_str(reason));
    } else {
        rkf_log_append("Failed to select %s", id);
    }
}

static void rkf_poll_manual_change(void) {
    char actual[RKF_ID_CAP];
    rkf_get_current_layout(actual, sizeof(actual));
    if (actual[0] == '\0') return;

    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    if (g_prog_guard_active) {
        if (now > g_prog_guard_expires) {
            g_prog_guard_active = false;
        } else if (strcmp(actual, g_prog_guard_id) == 0) {
            snprintf(g_last_known_layout, sizeof(g_last_known_layout), "%s", actual);
            return;
        } else {
            g_prog_guard_active = false;
        }
    }

    if (strcmp(actual, g_last_known_layout) == 0) return;

    snprintf(g_last_known_layout, sizeof(g_last_known_layout), "%s", actual);
    if (g_sm != 0) {
        rkf_sm_on_manual_layout(g_sm, (const uint8_t *)actual, strlen(actual));
        if (g_resolve_active) {
            uint8_t mode = 0, en = 0, act = 0;
            uint8_t b1[4], b2[4], b3[4];
            uint32_t l1 = 0, l2 = 0, l3 = 0;
            rkf_sm_get_state(g_sm, &mode, &en, &act, b1, 4, &l1, b2, 4, &l2, b3, 4, &l3);
            rkf_log_append("Manual selection -> %s (%s)", rkf_localized_name(actual), rkf_mode_str(mode));
        }
    }
}

static void rkf_tis_selected_cb(
    CFNotificationCenterRef center,
    void *observer,
    CFNotificationName name,
    const void *object,
    CFDictionaryRef userInfo
) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    rkf_poll_manual_change();
}

static void rkf_tis_enabled_cb(
    CFNotificationCenterRef center,
    void *observer,
    CFNotificationName name,
    const void *object,
    CFDictionaryRef userInfo
) {
    (void)center; (void)observer; (void)name; (void)object; (void)userInfo;
    rkf_refresh_sources();
    rkf_refresh_system_hotkeys();
    rkf_poll_manual_change();
    if (g_sm == 0) return;

    char tsv[16384];
    size_t tsv_len = rkf_build_sources_tsv(tsv, sizeof(tsv));
    uint8_t target[RKF_ID_CAP];
    uint32_t tlen = 0;
    uint8_t reason = 0;
    uint8_t has = rkf_sm_on_sources_changed(
        g_sm,
        (const uint8_t *)tsv, tsv_len,
        (const uint8_t *)g_cfg.shortcut_layout_id, strlen(g_cfg.shortcut_layout_id),
        target, sizeof(target), &tlen, &reason
    );
    rkf_apply_action(has, (const char *)target, tlen, reason);
}

// --- AX Focus Inspector ---

static void rkf_ax_copy_str(AXUIElementRef el, CFStringRef attr, char *out, size_t cap) {
    out[0] = '\0';
    CFTypeRef val = NULL;
    if (AXUIElementCopyAttributeValue(el, attr, &val) == kAXErrorSuccess && val) {
        if (CFGetTypeID(val) == CFStringGetTypeID()) {
            rkf_cfstr_to_cstr((CFStringRef)val, out, cap);
        }
        CFRelease(val);
    }
}

static bool rkf_ax_is_settable(AXUIElementRef el, CFStringRef attr) {
    Boolean settable = false;
    AXError err = AXUIElementIsAttributeSettable(el, attr, &settable);
    return err == kAXErrorSuccess && settable;
}

static void rkf_ax_build_snapshot(AXUIElementRef el, RkfFocusSnapshot *out_snap, int64_t *out_gen) {
    AXUIElementSetMessagingTimeout(el, 0.25f);
    if (g_last_focused_el) {
        if (!CFEqual(g_last_focused_el, el)) {
            g_element_generation++;
            CFRelease(g_last_focused_el);
            g_last_focused_el = (AXUIElementRef)CFRetain(el);
        }
    } else {
        g_element_generation++;
        g_last_focused_el = (AXUIElementRef)CFRetain(el);
    }

    memset(out_snap, 0, sizeof(*out_snap));
    out_snap->present = true;
    rkf_ax_copy_str(el, kAXRoleAttribute, out_snap->role, sizeof(out_snap->role));
    rkf_ax_copy_str(el, kAXSubroleAttribute, out_snap->subrole, sizeof(out_snap->subrole));
    out_snap->val_settable = rkf_ax_is_settable(el, kAXValueAttribute);
    out_snap->sel_settable = rkf_ax_is_settable(el, kAXSelectedTextRangeAttribute);
    out_snap->editable = rkf_sm_classify_focus(
        (const uint8_t *)out_snap->role, strlen(out_snap->role),
        (const uint8_t *)out_snap->subrole, strlen(out_snap->subrole),
        out_snap->val_settable ? 1 : 0,
        out_snap->sel_settable ? 1 : 0
    ) != 0;
    *out_gen = g_element_generation;
}

static void rkf_detach_ax(void) {
    if (g_ax_observer) {
        CFRunLoopRemoveSource(
            CFRunLoopGetMain(),
            AXObserverGetRunLoopSource(g_ax_observer),
            kCFRunLoopCommonModes
        );
        CFRelease(g_ax_observer);
        g_ax_observer = NULL;
    }
    if (g_ax_app) {
        CFRelease(g_ax_app);
        g_ax_app = NULL;
    }
    if (g_last_focused_el) {
        CFRelease(g_last_focused_el);
        g_last_focused_el = NULL;
    }
    g_ax_observed_pid = 0;
}

static void rkf_ax_callback(AXObserverRef observer, AXUIElementRef element, CFStringRef notification, void *refcon) {
    (void)observer; (void)notification; (void)refcon;
    if (!g_resolve_active || g_ax_observed_pid <= 0) return;

    RkfFocusSnapshot snap;
    int64_t gen = 0;
    if (rkf_query_current_focus(g_ax_observed_pid, &snap, &gen)) {
        rkf_process_focus(&snap, gen, "AXObserver");
    } else if (element) {
        rkf_ax_build_snapshot(element, &snap, &gen);
        rkf_process_focus(&snap, gen, "AXObserver");
    }
}

static void rkf_attach_ax_if_needed(pid_t pid) {
    if (!g_trusted || pid <= 0) return;
    if (g_ax_observed_pid == pid && g_ax_observer != NULL) return;
    rkf_detach_ax();

    AXUIElementRef app = AXUIElementCreateApplication(pid);
    if (!app) return;
    AXUIElementSetMessagingTimeout(app, 0.25f);

    AXObserverRef obs = NULL;
    if (AXObserverCreate(pid, rkf_ax_callback, &obs) != kAXErrorSuccess || !obs) {
        CFRelease(app);
        return;
    }

    CFStringRef notifs[4] = {
        kAXFocusedUIElementChangedNotification,
        kAXFocusedWindowChangedNotification,
        kAXMainWindowChangedNotification,
        kAXWindowCreatedNotification
    };
    for (int i = 0; i < 4; i++) {
        AXObserverAddNotification(obs, app, notifs[i], NULL);
    }

    CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), kCFRunLoopCommonModes);
    g_ax_observed_pid = pid;
    g_ax_app = app;
    g_ax_observer = obs;
}

static bool rkf_query_current_focus(pid_t pid, RkfFocusSnapshot *out_snap, int64_t *out_gen) {
    if (!g_trusted || pid <= 0) return false;
    if (g_ax_observed_pid != pid || !g_ax_app) {
        rkf_attach_ax_if_needed(pid);
    }
    if (!g_ax_app) return false;

    CFTypeRef focused = NULL;
    if (AXUIElementCopyAttributeValue(g_ax_app, kAXFocusedUIElementAttribute, &focused) == kAXErrorSuccess && focused) {
        rkf_ax_build_snapshot((AXUIElementRef)focused, out_snap, out_gen);
        CFRelease(focused);
        return true;
    }

    AXUIElementRef sys = AXUIElementCreateSystemWide();
    if (sys) {
        AXUIElementSetMessagingTimeout(sys, 0.25f);
        CFTypeRef sys_el = NULL;
        if (AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute, &sys_el) == kAXErrorSuccess && sys_el) {
            pid_t el_pid = 0;
            bool ok = false;
            if (AXUIElementGetPid((AXUIElementRef)sys_el, &el_pid) == kAXErrorSuccess && el_pid == pid) {
                rkf_ax_build_snapshot((AXUIElementRef)sys_el, out_snap, out_gen);
                ok = true;
            }
            CFRelease(sys_el);
            CFRelease(sys);
            if (ok) return true;
        } else {
            CFRelease(sys);
        }
    }
    return false;
}

static bool rkf_focus_equal(const RkfFocusSnapshot *a, const RkfFocusSnapshot *b) {
    return a->present == b->present &&
           a->val_settable == b->val_settable &&
           a->sel_settable == b->sel_settable &&
           a->editable == b->editable &&
           strcmp(a->role, b->role) == 0 &&
           strcmp(a->subrole, b->subrole) == 0;
}

static void rkf_process_focus(const RkfFocusSnapshot *snap, int64_t gen, const char *source) {
    rkf_poll_manual_change();

    uint8_t prev_mode = 0, en = 0, act = 0;
    uint8_t b1[4], b2[4], b3[4];
    uint32_t l1 = 0, l2 = 0, l3 = 0;
    rkf_sm_get_state(g_sm, &prev_mode, &en, &act, b1, 4, &l1, b2, 4, &l2, b3, 4, &l3);

    bool changed_info = !rkf_focus_equal(&g_last_focus, snap);
    g_last_focus = *snap;

    uint8_t target[RKF_ID_CAP];
    uint32_t tlen = 0;
    uint8_t reason = 0;
    uint8_t has = rkf_sm_on_focus_changed(
        g_sm, snap->editable ? 1 : 0, gen,
        target, sizeof(target), &tlen, &reason
    );
    rkf_apply_action(has, (const char *)target, tlen, reason);

    uint8_t next_mode = 0;
    rkf_sm_get_state(g_sm, &next_mode, &en, &act, b1, 4, &l1, b2, 4, &l2, b3, 4, &l3);

    if (changed_info || prev_mode != next_mode || has) {
        rkf_log_append(
            "[%s] %s (valSet=%d, selSet=%d) -> %s",
            source,
            snap->role[0] ? snap->role : "-",
            snap->val_settable ? 1 : 0,
            snap->sel_settable ? 1 : 0,
            rkf_mode_str(next_mode)
        );
    }
}

// --- Focus Recheck Timers ---

static void rkf_recheck_timer_cb(CFRunLoopTimerRef timer, void *info) {
    (void)info;
    for (int i = 0; i < RKF_MAX_RECHECKS; i++) {
        if (g_recheck_timers[i] == timer) {
            CFRelease(g_recheck_timers[i]);
            g_recheck_timers[i] = NULL;
        }
    }
    if (!g_resolve_active || !g_cfg.enabled || !g_trusted || g_resolve_pid <= 0) return;
    RkfFocusSnapshot snap;
    int64_t gen = 0;
    if (rkf_query_current_focus(g_resolve_pid, &snap, &gen)) {
        rkf_process_focus(&snap, gen, "recheck");
    }
}

static void rkf_cancel_rechecks(void) {
    for (int i = 0; i < RKF_MAX_RECHECKS; i++) {
        if (g_recheck_timers[i]) {
            CFRunLoopTimerInvalidate(g_recheck_timers[i]);
            CFRelease(g_recheck_timers[i]);
            g_recheck_timers[i] = NULL;
        }
    }
}

static void rkf_schedule_rechecks(double d1, double d2) {
    rkf_cancel_rechecks();
    double delays[2] = { d1, d2 };
    CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
    for (int i = 0; i < 2; i++) {
        if (delays[i] <= 0.0) continue;
        CFRunLoopTimerRef t = CFRunLoopTimerCreate(
            kCFAllocatorDefault,
            now + delays[i],
            0.0, 0, 0,
            rkf_recheck_timer_cb,
            NULL
        );
        if (t) {
            g_recheck_timers[i] = t;
            CFRunLoopAddTimer(CFRunLoopGetMain(), t, kCFRunLoopCommonModes);
        }
    }
}

// --- Resolve-Only Listen-Only Event Tap ---

static CGEventRef rkf_event_tap_cb(
    CGEventTapProxy proxy,
    CGEventType type,
    CGEventRef event,
    void *user_info
) {
    (void)proxy; (void)user_info;

    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (g_event_tap) CGEventTapEnable(g_event_tap, true);
        return event;
    }

    if (!g_cfg.enabled || !g_resolve_active) return event;

    if (type == kCGEventFlagsChanged) {
        CGEventFlags flags = CGEventGetFlags(event);
        bool cmd = (flags & kCGEventFlagMaskCommand) != 0;
        bool ctrl = ((flags & kCGEventFlagMaskControl) != 0) && !g_sys_hk_ctrl;
        bool active = cmd || ctrl;
        if (active != g_last_mod_active) {
            rkf_poll_manual_change();
            g_last_mod_active = active;
            uint8_t target[RKF_ID_CAP];
            uint32_t tlen = 0;
            uint8_t reason = 0;
            uint8_t has = rkf_sm_on_modifier_changed(
                g_sm, active ? 1 : 0,
                target, sizeof(target), &tlen, &reason
            );
            rkf_apply_action(has, (const char *)target, tlen, reason);
        }
        return event;
    }

    if (type == kCGEventKeyDown) {
        int64_t keycode = CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
        CGEventFlags flags = CGEventGetFlags(event);

        if (keycode == RKF_VK_SPACE && g_last_mod_active) {
            bool is_sys = (((flags & kCGEventFlagMaskCommand) != 0) && g_sys_hk_cmd) ||
                          (((flags & kCGEventFlagMaskControl) != 0) && g_sys_hk_ctrl);
            rkf_sm_on_space_with_mod(g_sm, is_sys ? 1 : 0);
        }

        if (keycode == RKF_VK_ESCAPE) {
            uint8_t target[RKF_ID_CAP];
            uint32_t tlen = 0;
            uint8_t reason = 0;
            uint8_t has = rkf_sm_on_escape(g_sm, target, sizeof(target), &tlen, &reason);
            rkf_apply_action(has, (const char *)target, tlen, reason);
            rkf_schedule_rechecks(0.04, 0.12);
            return event;
        }

        bool focus_key = (keycode == RKF_VK_RETURN ||
                          keycode == RKF_VK_KP_ENTER ||
                          keycode == RKF_VK_TAB ||
                          keycode == RKF_VK_F2 ||
                          keycode == RKF_VK_M ||
                          (flags & kCGEventFlagMaskCommand) != 0);
        if (focus_key) {
            rkf_schedule_rechecks(0.05, 0.16);
        }
        return event;
    }

    if (type == kCGEventLeftMouseUp) {
        rkf_schedule_rechecks(0.035, 0.14);
        return event;
    }

    return event;
}

static void rkf_start_monitoring(void) {
    if (!g_trusted || !g_cfg.enabled || g_event_tap != NULL) return;

    CGEventMask mask = CGEventMaskBit(kCGEventFlagsChanged) |
                       CGEventMaskBit(kCGEventKeyDown) |
                       CGEventMaskBit(kCGEventLeftMouseUp);
    g_event_tap = CGEventTapCreate(
        kCGSessionEventTap,
        kCGHeadInsertEventTap,
        kCGEventTapOptionListenOnly,
        mask,
        rkf_event_tap_cb,
        NULL
    );
    if (g_event_tap) {
        g_tap_src = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, g_event_tap, 0);
        if (g_tap_src) {
            CFRunLoopAddSource(CFRunLoopGetMain(), g_tap_src, kCFRunLoopCommonModes);
        }
        CGEventTapEnable(g_event_tap, true);
    }

    if (g_resolve_pid > 0) {
        rkf_attach_ax_if_needed(g_resolve_pid);
    }
    rkf_log_append("Monitoring active");
}

static void rkf_stop_monitoring(void) {
    rkf_cancel_rechecks();
    g_last_mod_active = false;
    if (g_tap_src) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), g_tap_src, kCFRunLoopCommonModes);
        CFRelease(g_tap_src);
        g_tap_src = NULL;
    }
    if (g_event_tap) {
        CGEventTapEnable(g_event_tap, false);
        CFMachPortInvalidate(g_event_tap);
        CFRelease(g_event_tap);
        g_event_tap = NULL;
    }
    rkf_detach_ax();
}

// --- Resolve Activation / Deactivation ---

static bool rkf_is_resolve_bundle_id(const char *bid) {
    if (!bid) return false;
    return strcmp(bid, "com.blackmagic-design.DaVinciResolve") == 0 ||
           strcmp(bid, "com.blackmagic-design.DaVinciResolveLite") == 0;
}

static void rkf_handle_resolve_activated(pid_t pid) {
    g_resolve_running = true;
    g_resolve_active = true;
    g_resolve_pid = pid;
    g_last_mod_active = false;

    rkf_poll_manual_change();
    if (!g_trusted) return;

    rkf_start_monitoring();

    RkfFocusSnapshot snap;
    memset(&snap, 0, sizeof(snap));
    int64_t gen = g_element_generation;
    bool has_focus = false;
    if (g_cfg.enabled) {
        has_focus = rkf_query_current_focus(pid, &snap, &gen);
    }
    g_last_focus = snap;

    uint8_t target[RKF_ID_CAP];
    uint32_t tlen = 0;
    uint8_t reason = 0;
    uint8_t has_act = rkf_sm_on_resolve_activated(
        g_sm,
        (has_focus && snap.editable) ? 1 : 0,
        gen,
        target, sizeof(target), &tlen, &reason
    );
    rkf_apply_action(has_act, (const char *)target, tlen, reason);

    uint8_t mode = 0, en = 0, act = 0;
    uint8_t b1[4], b2[4], b3[4];
    uint32_t l1 = 0, l2 = 0, l3 = 0;
    rkf_sm_get_state(g_sm, &mode, &en, &act, b1, 4, &l1, b2, 4, &l2, b3, 4, &l3);
    rkf_log_append("Resolve active (%s) -> %s", snap.role[0] ? snap.role : "-", rkf_mode_str(mode));

    if (g_cfg.enabled) {
        rkf_schedule_rechecks(0.06, 0.18);
    }
}

static void rkf_handle_resolve_deactivated(void) {
    rkf_poll_manual_change();
    rkf_stop_monitoring();
    g_resolve_active = false;

    uint8_t target[RKF_ID_CAP];
    uint32_t tlen = 0;
    uint8_t reason = 0;
    uint8_t has_act = rkf_sm_on_resolve_deactivated(g_sm, target, sizeof(target), &tlen, &reason);
    rkf_apply_action(has_act, (const char *)target, tlen, reason);
    rkf_log_append("Left Resolve");
}

// --- NSWorkspace Observer (Pure C11 via Objective-C Runtime, no NSApplication) ---

static bool rkf_extract_resolve_from_note(id note, pid_t *out_pid) {
    if (!note) return false;
    id (*msg_id)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    id (*msg_id_obj)(id, SEL, id) = (id (*)(id, SEL, id))objc_msgSend;
    const char *(*msg_cstr)(id, SEL) = (const char *(*)(id, SEL))objc_msgSend;
    pid_t (*msg_pid)(id, SEL) = (pid_t (*)(id, SEL))objc_msgSend;

    id user_info = msg_id(note, sel_registerName("userInfo"));
    if (!user_info) return false;
    id app = msg_id_obj(user_info, sel_registerName("objectForKey:"), (id)CFSTR("NSWorkspaceApplicationKey"));
    if (!app) return false;
    id bid_obj = msg_id(app, sel_registerName("bundleIdentifier"));
    if (!bid_obj) return false;
    const char *bid = msg_cstr(bid_obj, sel_registerName("UTF8String"));
    if (!rkf_is_resolve_bundle_id(bid)) return false;
    if (out_pid) *out_pid = msg_pid(app, sel_registerName("processIdentifier"));
    return true;
}

static void rkf_ws_on_activate(id self, SEL _cmd, id note) {
    (void)self; (void)_cmd;
    void *pool = objc_autoreleasePoolPush();
    pid_t pid = 0;
    if (rkf_extract_resolve_from_note(note, &pid)) {
        rkf_handle_resolve_activated(pid);
    }
    objc_autoreleasePoolPop(pool);
}

static void rkf_ws_on_deactivate(id self, SEL _cmd, id note) {
    (void)self; (void)_cmd;
    void *pool = objc_autoreleasePoolPush();
    if (rkf_extract_resolve_from_note(note, NULL)) {
        rkf_handle_resolve_deactivated();
    }
    objc_autoreleasePoolPop(pool);
}

static void rkf_ws_on_launch(id self, SEL _cmd, id note) {
    (void)self; (void)_cmd;
    void *pool = objc_autoreleasePoolPush();
    pid_t pid = 0;
    if (rkf_extract_resolve_from_note(note, &pid)) {
        g_resolve_running = true;
        g_resolve_pid = pid;
        rkf_log_append("DaVinci Resolve started (PID %d)", (int)pid);
    }
    objc_autoreleasePoolPop(pool);
}

static void rkf_ws_on_terminate(id self, SEL _cmd, id note) {
    (void)self; (void)_cmd;
    void *pool = objc_autoreleasePoolPush();
    if (rkf_extract_resolve_from_note(note, NULL)) {
        g_resolve_running = false;
        g_resolve_pid = 0;
        memset(&g_last_focus, 0, sizeof(g_last_focus));
        rkf_stop_monitoring();
        g_resolve_active = false;
        uint8_t target[RKF_ID_CAP];
        uint32_t tlen = 0;
        uint8_t reason = 0;
        uint8_t has_act = rkf_sm_on_resolve_deactivated(g_sm, target, sizeof(target), &tlen, &reason);
        rkf_apply_action(has_act, (const char *)target, tlen, reason);
        rkf_log_append("DaVinci Resolve quit");
    }
    objc_autoreleasePoolPop(pool);
}

static void rkf_setup_workspace_observer(void) {
    void *pool = objc_autoreleasePoolPush();

    Class cls = objc_getClass("RkfWorkspaceObserver");
    if (!cls) {
        Class super_cls = objc_getClass("NSObject");
        cls = objc_allocateClassPair(super_cls, "RkfWorkspaceObserver", 0);
        if (cls) {
            class_addMethod(cls, sel_registerName("onActivate:"), (IMP)rkf_ws_on_activate, "v@:@");
            class_addMethod(cls, sel_registerName("onDeactivate:"), (IMP)rkf_ws_on_deactivate, "v@:@");
            class_addMethod(cls, sel_registerName("onLaunch:"), (IMP)rkf_ws_on_launch, "v@:@");
            class_addMethod(cls, sel_registerName("onTerminate:"), (IMP)rkf_ws_on_terminate, "v@:@");
            objc_registerClassPair(cls);
        }
    }
    if (!cls) {
        objc_autoreleasePoolPop(pool);
        return;
    }

    id (*msg_cls_id)(Class, SEL) = (id (*)(Class, SEL))objc_msgSend;
    id (*msg_id)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    void (*msg_add_obs)(id, SEL, id, SEL, id, id) = (void (*)(id, SEL, id, SEL, id, id))objc_msgSend;

    id obs = msg_cls_id(cls, sel_registerName("alloc"));
    g_ws_observer = msg_id(obs, sel_registerName("init"));

    Class ws_cls = objc_getClass("NSWorkspace");
    if (ws_cls && g_ws_observer) {
        id ws = msg_cls_id(ws_cls, sel_registerName("sharedWorkspace"));
        id nc = ws ? msg_id(ws, sel_registerName("notificationCenter")) : nil;
        if (nc) {
            SEL add_sel = sel_registerName("addObserver:selector:name:object:");
            msg_add_obs(nc, add_sel, g_ws_observer, sel_registerName("onActivate:"), (id)CFSTR("NSWorkspaceDidActivateApplicationNotification"), nil);
            msg_add_obs(nc, add_sel, g_ws_observer, sel_registerName("onDeactivate:"), (id)CFSTR("NSWorkspaceDidDeactivateApplicationNotification"), nil);
            msg_add_obs(nc, add_sel, g_ws_observer, sel_registerName("onLaunch:"), (id)CFSTR("NSWorkspaceDidLaunchApplicationNotification"), nil);
            msg_add_obs(nc, add_sel, g_ws_observer, sel_registerName("onTerminate:"), (id)CFSTR("NSWorkspaceDidTerminateApplicationNotification"), nil);
        }
    }
    objc_autoreleasePoolPop(pool);
}

static void rkf_teardown_workspace_observer(void) {
    if (!g_ws_observer) return;
    void *pool = objc_autoreleasePoolPush();
    id (*msg_cls_id)(Class, SEL) = (id (*)(Class, SEL))objc_msgSend;
    id (*msg_id)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    void (*msg_rem)(id, SEL, id) = (void (*)(id, SEL, id))objc_msgSend;

    Class ws_cls = objc_getClass("NSWorkspace");
    if (ws_cls) {
        id ws = msg_cls_id(ws_cls, sel_registerName("sharedWorkspace"));
        id nc = ws ? msg_id(ws, sel_registerName("notificationCenter")) : nil;
        if (nc) {
            msg_rem(nc, sel_registerName("removeObserver:"), g_ws_observer);
        }
    }
    void (*msg_rel)(id, SEL) = (void (*)(id, SEL))objc_msgSend;
    msg_rel(g_ws_observer, sel_registerName("release"));
    g_ws_observer = nil;
    objc_autoreleasePoolPop(pool);
}

static void rkf_check_initial_resolve_state(void) {
    void *pool = objc_autoreleasePoolPush();
    id (*msg_cls_id)(Class, SEL) = (id (*)(Class, SEL))objc_msgSend;
    id (*msg_id)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    const char *(*msg_cstr)(id, SEL) = (const char *(*)(id, SEL))objc_msgSend;
    pid_t (*msg_pid)(id, SEL) = (pid_t (*)(id, SEL))objc_msgSend;
    bool (*msg_bool)(id, SEL) = (bool (*)(id, SEL))objc_msgSend;

    Class ws_cls = objc_getClass("NSWorkspace");
    if (ws_cls) {
        id ws = msg_cls_id(ws_cls, sel_registerName("sharedWorkspace"));
        CFArrayRef apps = ws ? (CFArrayRef)msg_id(ws, sel_registerName("runningApplications")) : NULL;
        if (apps) {
            CFIndex n = CFArrayGetCount(apps);
            for (CFIndex i = 0; i < n; i++) {
                id app = (id)CFArrayGetValueAtIndex(apps, i);
                if (!app) continue;
                id bid_obj = msg_id(app, sel_registerName("bundleIdentifier"));
                if (!bid_obj) continue;
                const char *bid = msg_cstr(bid_obj, sel_registerName("UTF8String"));
                if (rkf_is_resolve_bundle_id(bid)) {
                    pid_t pid = msg_pid(app, sel_registerName("processIdentifier"));
                    g_resolve_running = true;
                    g_resolve_pid = pid;
                    if (msg_bool(app, sel_registerName("isActive"))) {
                        rkf_handle_resolve_activated(pid);
                    }
                    break;
                }
            }
        }
    }
    objc_autoreleasePoolPop(pool);
}

// --- Accessibility Trust Polling (cancelled immediately once granted) ---

static void rkf_trust_timer_cb(CFRunLoopTimerRef timer, void *info) {
    (void)info;
    if (AXIsProcessTrusted()) {
        g_trusted = true;
        CFRunLoopTimerInvalidate(timer);
        if (g_trust_timer) {
            CFRelease(g_trust_timer);
            g_trust_timer = NULL;
        }
        rkf_log_append("Accessibility permission granted");
        rkf_check_initial_resolve_state();
    }
}

// --- Config Hot-Reload ---

static void rkf_reload_config(void) {
    RkfConfig next = rkf_load_config(g_config_path);
    bool prev_enabled = g_cfg.enabled;
    bool sc_changed = strcmp(g_cfg.shortcut_layout_id, next.shortcut_layout_id) != 0;
    bool flags_changed = (g_cfg.fix_modifiers_in_text_fields != next.fix_modifiers_in_text_fields) ||
                         (g_cfg.restore_layout_on_leave != next.restore_layout_on_leave);
    g_cfg = next;

    if (flags_changed) {
        rkf_sm_set_flags(
            g_sm,
            g_cfg.fix_modifiers_in_text_fields ? 1 : 0,
            g_cfg.restore_layout_on_leave ? 1 : 0
        );
    }

    if (sc_changed) {
        char tsv[16384];
        size_t tsv_len = rkf_build_sources_tsv(tsv, sizeof(tsv));
        uint8_t resolved[RKF_ID_CAP];
        uint32_t rlen = 0;
        uint8_t has_sc = rkf_sm_resolve_shortcut(
            (const uint8_t *)tsv, tsv_len,
            (const uint8_t *)g_cfg.shortcut_layout_id, strlen(g_cfg.shortcut_layout_id),
            resolved, sizeof(resolved), &rlen
        );
        uint8_t target[RKF_ID_CAP];
        uint32_t tlen = 0;
        uint8_t reason = 0;
        uint8_t has_act = rkf_sm_set_shortcut_id(
            g_sm,
            has_sc ? resolved : (const uint8_t *)"",
            has_sc ? (size_t)rlen : 0,
            target, sizeof(target), &tlen, &reason
        );
        rkf_apply_action(has_act, (const char *)target, tlen, reason);
    }

    if (prev_enabled != g_cfg.enabled) {
        rkf_poll_manual_change();
        if (g_cfg.enabled && g_resolve_active && g_resolve_pid > 0) {
            RkfFocusSnapshot snap;
            int64_t gen = 0;
            if (rkf_query_current_focus(g_resolve_pid, &snap, &gen)) {
                g_last_focus = snap;
                uint8_t dummy[RKF_ID_CAP];
                uint32_t dlen = 0;
                uint8_t dreason = 0;
                (void)rkf_sm_on_focus_changed(g_sm, snap.editable ? 1 : 0, gen, dummy, sizeof(dummy), &dlen, &dreason);
            }
        }
        uint8_t target[RKF_ID_CAP];
        uint32_t tlen = 0;
        uint8_t reason = 0;
        uint8_t has_act = rkf_sm_set_enabled(
            g_sm, g_cfg.enabled ? 1 : 0,
            target, sizeof(target), &tlen, &reason
        );
        rkf_apply_action(has_act, (const char *)target, tlen, reason);
        if (g_cfg.enabled && g_resolve_active) {
            rkf_start_monitoring();
        } else if (!g_cfg.enabled) {
            rkf_stop_monitoring();
        }
        rkf_log_append(g_cfg.enabled ? "Enabled" : "Paused");
    }
}

// --- Unix Domain Socket IPC (Zero Idle Overhead, Instant Diagnostics) ---

static size_t rkf_build_snapshot_json(char *buf, size_t cap) {
    uint8_t mode = 1, en = 0, act = 0;
    uint8_t cur_b[RKF_ID_CAP], usr_b[RKF_ID_CAP], sc_b[RKF_ID_CAP];
    uint32_t cur_l = 0, usr_l = 0, sc_l = 0;
    char cur[RKF_ID_CAP] = {0}, usr[RKF_ID_CAP] = {0}, sc[RKF_ID_CAP] = {0};

    if (g_sm != 0) {
        rkf_sm_get_state(
            g_sm, &mode, &en, &act,
            cur_b, sizeof(cur_b) - 1, &cur_l,
            usr_b, sizeof(usr_b) - 1, &usr_l,
            sc_b, sizeof(sc_b) - 1, &sc_l
        );
        memcpy(cur, cur_b, cur_l); cur[cur_l] = '\0';
        memcpy(usr, usr_b, usr_l); usr[usr_l] = '\0';
        memcpy(sc, sc_b, sc_l); sc[sc_l] = '\0';
    }

    RkfStrBuf sb;
    rkf_sb_init(&sb, buf, cap);
    rkf_sb_append_fmt(
        &sb,
        "{\"trusted\":%s,\"resolve_running\":%s,\"resolve_active\":%s,\"mode\":%u,",
        g_trusted ? "true" : "false",
        g_resolve_running ? "true" : "false",
        g_resolve_active ? "true" : "false",
        (unsigned)mode
    );
    rkf_sb_append_raw(&sb, "\"current_layout_id\":");
    rkf_sb_append_json_str(&sb, cur);
    rkf_sb_append_raw(&sb, ",\"user_preferred_layout_id\":");
    rkf_sb_append_json_str(&sb, usr);
    rkf_sb_append_raw(&sb, ",\"shortcut_layout_id\":");
    rkf_sb_append_json_str(&sb, sc);
    rkf_sb_append_fmt(&sb, ",\"focus_present\":%s,\"focus_role\":", g_last_focus.present ? "true" : "false");
    rkf_sb_append_json_str(&sb, g_last_focus.role);
    rkf_sb_append_raw(&sb, ",\"focus_subrole\":");
    rkf_sb_append_json_str(&sb, g_last_focus.subrole);
    rkf_sb_append_fmt(
        &sb,
        ",\"focus_val_settable\":%s,\"focus_sel_settable\":%s,\"focus_editable\":%s,\"logging_enabled\":%s,\"sources\":[",
        g_last_focus.val_settable ? "true" : "false",
        g_last_focus.sel_settable ? "true" : "false",
        g_last_focus.editable ? "true" : "false",
        g_logging_enabled ? "true" : "false"
    );
    for (size_t i = 0; i < g_source_count; i++) {
        if (i > 0) rkf_sb_append_raw(&sb, ",");
        rkf_sb_append_raw(&sb, "{\"id\":");
        rkf_sb_append_json_str(&sb, g_sources[i].id);
        rkf_sb_append_raw(&sb, ",\"name\":");
        rkf_sb_append_json_str(&sb, g_sources[i].name);
        rkf_sb_append_fmt(&sb, ",\"ascii\":%s,\"lang\":", g_sources[i].is_ascii ? "true" : "false");
        rkf_sb_append_json_str(&sb, g_sources[i].lang);
        rkf_sb_append_raw(&sb, "}");
    }
    rkf_sb_append_raw(&sb, "],\"log_lines\":[");
    for (size_t i = 0; i < g_log_count; i++) {
        if (i > 0) rkf_sb_append_raw(&sb, ",");
        size_t idx = (g_log_head + i) % RKF_LOG_CAP;
        rkf_sb_append_json_str(&sb, g_log_ring[idx]);
    }
    rkf_sb_append_raw(&sb, "]}");
    return sb.len;
}

static void rkf_ipc_accept_cb(CFFileDescriptorRef fdref, CFOptionFlags callBackTypes, void *info) {
    (void)callBackTypes; (void)info;
    for (;;) {
        int cfd = accept(g_ipc_fd, NULL, NULL);
        if (cfd < 0) break;

        struct timeval tv = { 0, 100000 }; // 100ms
        setsockopt(cfd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
        setsockopt(cfd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

        uint8_t cmd = 0;
        ssize_t n = read(cfd, &cmd, 1);
        if (n == 1) {
            if (cmd == 'S') {
                static char resp[65536];
                size_t len = rkf_build_snapshot_json(resp, sizeof(resp));
                size_t off = 0;
                while (off < len) {
                    ssize_t w = write(cfd, resp + off, len - off);
                    if (w <= 0) break;
                    off += (size_t)w;
                }
            } else if (cmd == 'L') {
                g_logging_enabled = true;
                ssize_t unused = write(cfd, "ok", 2);
                (void)unused;
            } else if (cmd == 'l') {
                g_logging_enabled = false;
                rkf_log_clear();
                ssize_t unused = write(cfd, "ok", 2);
                (void)unused;
            } else if (cmd == 'C') {
                rkf_log_clear();
                ssize_t unused = write(cfd, "ok", 2);
                (void)unused;
            } else if (cmd == 'R') {
                rkf_reload_config();
                ssize_t unused = write(cfd, "ok", 2);
                (void)unused;
            }
        }
        close(cfd);
    }
    CFFileDescriptorEnableCallBacks(fdref, kCFFileDescriptorReadCallBack);
}

static void rkf_setup_ipc_socket(const char *path) {
    if (!path || path[0] == '\0') return;
    unlink(path);
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return;

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(path) >= sizeof(addr.sun_path)) {
        close(fd);
        return;
    }
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", path);

    if (bind(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return;
    }
    chmod(path, 0600);
    if (listen(fd, 8) != 0) {
        close(fd);
        unlink(path);
        return;
    }
    fcntl(fd, F_SETFL, O_NONBLOCK);
    g_ipc_fd = fd;

    g_ipc_cf_fd = CFFileDescriptorCreate(kCFAllocatorDefault, fd, true, rkf_ipc_accept_cb, NULL);
    if (g_ipc_cf_fd) {
        CFFileDescriptorEnableCallBacks(g_ipc_cf_fd, kCFFileDescriptorReadCallBack);
        g_ipc_src = CFFileDescriptorCreateRunLoopSource(kCFAllocatorDefault, g_ipc_cf_fd, 0);
        if (g_ipc_src) {
            CFRunLoopAddSource(CFRunLoopGetMain(), g_ipc_src, kCFRunLoopDefaultMode);
        }
    }
}

static void rkf_teardown_ipc_socket(void) {
    if (g_ipc_src) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), g_ipc_src, kCFRunLoopDefaultMode);
        CFRelease(g_ipc_src);
        g_ipc_src = NULL;
    }
    if (g_ipc_cf_fd) {
        CFFileDescriptorInvalidate(g_ipc_cf_fd);
        CFRelease(g_ipc_cf_fd);
        g_ipc_cf_fd = NULL;
    }
    g_ipc_fd = -1;
    if (g_sock_path[0]) unlink(g_sock_path);
}

// --- Signal Handling ---

static void rkf_signal_handler(int sig) {
    if (g_sig_pipe[1] >= 0) {
        char c = (sig == SIGHUP) ? 'R' : 'Q';
        ssize_t unused = write(g_sig_pipe[1], &c, 1);
        (void)unused;
    }
}

static void rkf_sig_pipe_cb(CFFileDescriptorRef fdref, CFOptionFlags callBackTypes, void *info) {
    (void)callBackTypes; (void)info;
    char buf[32];
    ssize_t n = read(g_sig_pipe[0], buf, sizeof(buf));
    bool quit = false;
    bool reload = false;
    for (ssize_t i = 0; i < n; i++) {
        if (buf[i] == 'Q') quit = true;
        if (buf[i] == 'R') reload = true;
    }
    if (quit) {
        CFRunLoopStop(CFRunLoopGetCurrent());
        return;
    }
    if (reload) {
        rkf_reload_config();
    }
    CFFileDescriptorEnableCallBacks(fdref, kCFFileDescriptorReadCallBack);
}

static void rkf_write_pid_file(const char *path) {
    if (!path || path[0] == '\0') return;
    FILE *f = fopen(path, "wb");
    if (!f) return;
    fprintf(f, "%d\n", (int)getpid());
    fclose(f);
}

// --- Exported C Functions Called by Blood ---

int32_t rkf_is_trusted(void) {
    return AXIsProcessTrusted() ? 1 : 0;
}

int32_t rkf_request_accessibility(void) {
    const void *keys[1] = { kAXTrustedCheckOptionPrompt };
    const void *vals[1] = { kCFBooleanTrue };
    CFDictionaryRef opts = CFDictionaryCreate(
        kCFAllocatorDefault, keys, vals, 1,
        &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks
    );
    Boolean trusted = AXIsProcessTrustedWithOptions(opts);
    if (opts) CFRelease(opts);
    return trusted ? 1 : 0;
}

void rkf_show_in_dock(void) {
    Class ns_app_cls = objc_getClass("NSApplication");
    if (!ns_app_cls) return;
    id (*msg_shared)(Class, SEL) = (id (*)(Class, SEL))objc_msgSend;
    id app = msg_shared(ns_app_cls, sel_registerName("sharedApplication"));
    if (!app) return;
    bool (*msg_set_policy)(id, SEL, int64_t) = (bool (*)(id, SEL, int64_t))objc_msgSend;
    (void)msg_set_policy(app, sel_registerName("setActivationPolicy:"), 0);
}

uint32_t rkf_get_uid(void) {
    return (uint32_t)getuid();
}

int32_t rkf_daemon_pid(const char *pid_path) {
    if (!pid_path) return 0;
    FILE *f = fopen(pid_path, "rb");
    if (!f) return 0;
    int pid = 0;
    if (fscanf(f, "%d", &pid) != 1 || pid <= 1) {
        fclose(f);
        return 0;
    }
    fclose(f);
    if (kill((pid_t)pid, 0) != 0) return 0;
    char pbuf[PROC_PIDPATHINFO_MAXSIZE];
    if (proc_pidpath((pid_t)pid, pbuf, sizeof(pbuf)) <= 0) return 0;
    if (strstr(pbuf, "ResolveKeyFix") == NULL && strstr(pbuf, "resolvekeyfix") == NULL) return 0;
    return (int32_t)pid;
}

int64_t rkf_daemon_footprint_kb(int32_t pid) {
    if (pid <= 1) return 0;
    struct rusage_info_v4 ri;
    memset(&ri, 0, sizeof(ri));
    if (proc_pid_rusage((int)pid, RUSAGE_INFO_V4, (rusage_info_t *)&ri) == 0) {
        return (int64_t)(ri.ri_phys_footprint / 1024ULL);
    }
    return 0;
}

int32_t rkf_send_sighup(int32_t pid) {
    if (pid <= 1) return -1;
    return (kill((pid_t)pid, SIGHUP) == 0) ? 0 : -1;
}

uint64_t rkf_exec_path(uint8_t *buf, size_t cap) {
    if (!buf || cap == 0) return 0;
    char raw[4096];
    uint32_t rsz = (uint32_t)sizeof(raw);
    if (_NSGetExecutablePath(raw, &rsz) != 0) return 0;
    char resolved[4096];
    const char *src = realpath(raw, resolved) ? resolved : raw;
    size_t len = strlen(src);
    if (len >= cap) len = cap - 1;
    memcpy(buf, src, len);
    buf[len] = '\0';
    return (uint64_t)len;
}

uint64_t rkf_list_sources_json(uint8_t *buf, size_t cap) {
    if (!buf || cap < 4) return 0;
    CFArrayRef list = TISCreateInputSourceList(NULL, false);
    if (!list) return 0;

    RkfStrBuf sb;
    rkf_sb_init(&sb, (char *)buf, cap);
    rkf_sb_append_raw(&sb, "[");

    bool first = true;
    CFIndex n = CFArrayGetCount(list);
    for (CFIndex i = 0; i < n; i++) {
        TISInputSourceRef src = (TISInputSourceRef)CFArrayGetValueAtIndex(list, i);
        if (!src) continue;
        CFTypeRef cat = TISGetInputSourceProperty(src, kTISPropertyInputSourceCategory);
        if (!cat || !CFEqual(cat, kTISCategoryKeyboardInputSource)) continue;
        if (!rkf_tis_bool_prop(src, kTISPropertyInputSourceIsSelectCapable)) continue;
        if (!rkf_tis_bool_prop(src, kTISPropertyInputSourceIsEnabled)) continue;

        char id[RKF_ID_CAP], name[RKF_NAME_CAP], lang[RKF_LANG_CAP];
        rkf_tis_str_prop(src, kTISPropertyInputSourceID, id, sizeof(id));
        if (id[0] == '\0') continue;
        rkf_tis_str_prop(src, kTISPropertyLocalizedName, name, sizeof(name));
        if (name[0] == '\0') snprintf(name, sizeof(name), "%s", id);
        rkf_tis_primary_lang(src, lang, sizeof(lang));
        bool ascii = rkf_tis_bool_prop(src, kTISPropertyInputSourceIsASCIICapable);

        if (!first) rkf_sb_append_raw(&sb, ",");
        first = false;
        rkf_sb_append_raw(&sb, "{\"id\":");
        rkf_sb_append_json_str(&sb, id);
        rkf_sb_append_raw(&sb, ",\"name\":");
        rkf_sb_append_json_str(&sb, name);
        rkf_sb_append_fmt(&sb, ",\"ascii\":%s,\"lang\":", ascii ? "true" : "false");
        rkf_sb_append_json_str(&sb, lang);
        rkf_sb_append_raw(&sb, "}");
    }
    rkf_sb_append_raw(&sb, "]");
    CFRelease(list);
    return (uint64_t)sb.len;
}

uint64_t rkf_current_layout_id(uint8_t *buf, size_t cap) {
    if (!buf || cap == 0) return 0;
    rkf_get_current_layout((char *)buf, cap);
    return (uint64_t)strlen((char *)buf);
}

uint64_t rkf_ipc_request(const char *sock_path, uint8_t cmd, uint8_t *buf, size_t cap) {
    if (!sock_path || !buf || cap == 0) return 0;
    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return 0;

    struct timeval tv = { 0, 150000 }; // 150ms
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));

    struct sockaddr_un addr;
    memset(&addr, 0, sizeof(addr));
    addr.sun_family = AF_UNIX;
    if (strlen(sock_path) >= sizeof(addr.sun_path)) {
        close(fd);
        return 0;
    }
    snprintf(addr.sun_path, sizeof(addr.sun_path), "%s", sock_path);

    if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) != 0) {
        close(fd);
        return 0;
    }
    if (write(fd, &cmd, 1) != 1) {
        close(fd);
        return 0;
    }
    size_t total = 0;
    while (total < cap) {
        ssize_t r = read(fd, buf + total, cap - total);
        if (r <= 0) break;
        total += (size_t)r;
    }
    close(fd);
    return (uint64_t)total;
}

int32_t rkf_copy_clipboard(const uint8_t *text, size_t len) {
    void *pool = objc_autoreleasePoolPush();
    Class pb_cls = objc_getClass("NSPasteboard");
    if (!pb_cls) {
        objc_autoreleasePoolPop(pool);
        return -1;
    }
    id (*msg_cls_id)(Class, SEL) = (id (*)(Class, SEL))objc_msgSend;
    int64_t (*msg_i64)(id, SEL) = (int64_t (*)(id, SEL))objc_msgSend;
    bool (*msg_set_str)(id, SEL, id, id) = (bool (*)(id, SEL, id, id))objc_msgSend;

    id pb = msg_cls_id(pb_cls, sel_registerName("generalPasteboard"));
    if (!pb) {
        objc_autoreleasePoolPop(pool);
        return -1;
    }
    (void)msg_i64(pb, sel_registerName("clearContents"));

    CFStringRef cf_str = CFStringCreateWithBytes(
        kCFAllocatorDefault, text, (CFIndex)len, kCFStringEncodingUTF8, false
    );
    int32_t rc = -1;
    if (cf_str) {
        bool ok = msg_set_str(pb, sel_registerName("setString:forType:"), (id)cf_str, (id)CFSTR("public.utf8-plain-text"));
        CFRelease(cf_str);
        rc = ok ? 0 : -1;
    }
    objc_autoreleasePoolPop(pool);
    return rc;
}

static void rkf_copy_slice_cstr(const uint8_t *ptr, size_t len, char *out, size_t cap) {
    if (!out || cap == 0) return;
    if (!ptr || len == 0) {
        out[0] = '\0';
        return;
    }
    size_t n = len < (cap - 1) ? len : (cap - 1);
    memcpy(out, ptr, n);
    out[n] = '\0';
}

int32_t rkf_run_daemon(
    const uint8_t *config_ptr, size_t config_len,
    const uint8_t *pid_ptr, size_t pid_len,
    const uint8_t *sock_ptr, size_t sock_len
) {
    rkf_copy_slice_cstr(config_ptr, config_len, g_config_path, sizeof(g_config_path));
    rkf_copy_slice_cstr(pid_ptr, pid_len, g_pid_path, sizeof(g_pid_path));
    rkf_copy_slice_cstr(sock_ptr, sock_len, g_sock_path, sizeof(g_sock_path));

    g_cfg = rkf_load_config(g_config_path);
    g_trusted = AXIsProcessTrusted();

    rkf_refresh_sources();
    rkf_refresh_system_hotkeys();
    rkf_get_current_layout(g_last_known_layout, sizeof(g_last_known_layout));

    char tsv[16384];
    size_t tsv_len = rkf_build_sources_tsv(tsv, sizeof(tsv));
    uint8_t sc_resolved[RKF_ID_CAP];
    uint32_t sc_len = 0;
    uint8_t has_sc = rkf_sm_resolve_shortcut(
        (const uint8_t *)tsv, tsv_len,
        (const uint8_t *)g_cfg.shortcut_layout_id, strlen(g_cfg.shortcut_layout_id),
        sc_resolved, sizeof(sc_resolved), &sc_len
    );

    g_sm = rkf_sm_create(
        has_sc ? sc_resolved : (const uint8_t *)"",
        has_sc ? (size_t)sc_len : 0,
        (const uint8_t *)g_last_known_layout, strlen(g_last_known_layout),
        g_cfg.enabled ? 1 : 0,
        g_cfg.fix_modifiers_in_text_fields ? 1 : 0,
        g_cfg.restore_layout_on_leave ? 1 : 0
    );
    if (g_sm == 0) return 1;

    if (pipe(g_sig_pipe) == 0) {
        fcntl(g_sig_pipe[0], F_SETFL, O_NONBLOCK);
        fcntl(g_sig_pipe[1], F_SETFL, O_NONBLOCK);
        signal(SIGTERM, rkf_signal_handler);
        signal(SIGINT, rkf_signal_handler);
        signal(SIGHUP, rkf_signal_handler);
    }
    signal(SIGPIPE, SIG_IGN);

    CFRunLoopRef rl = CFRunLoopGetMain();
    CFFileDescriptorRef sig_fd = NULL;
    CFRunLoopSourceRef sig_src = NULL;
    if (g_sig_pipe[0] >= 0) {
        sig_fd = CFFileDescriptorCreate(kCFAllocatorDefault, g_sig_pipe[0], true, rkf_sig_pipe_cb, NULL);
        if (sig_fd) {
            CFFileDescriptorEnableCallBacks(sig_fd, kCFFileDescriptorReadCallBack);
            sig_src = CFFileDescriptorCreateRunLoopSource(kCFAllocatorDefault, sig_fd, 0);
            if (sig_src) CFRunLoopAddSource(rl, sig_src, kCFRunLoopDefaultMode);
        }
    }

    CFNotificationCenterRef dist = CFNotificationCenterGetDistributedCenter();
    CFNotificationCenterAddObserver(
        dist, &g_sm, rkf_tis_selected_cb,
        kTISNotifySelectedKeyboardInputSourceChanged, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately
    );
    CFNotificationCenterAddObserver(
        dist, &g_sm, rkf_tis_enabled_cb,
        kTISNotifyEnabledKeyboardInputSourcesChanged, NULL,
        CFNotificationSuspensionBehaviorDeliverImmediately
    );

    rkf_setup_workspace_observer();
    rkf_check_initial_resolve_state();

    if (!g_trusted) {
        g_trust_timer = CFRunLoopTimerCreate(
            kCFAllocatorDefault,
            CFAbsoluteTimeGetCurrent() + 1.5,
            1.5, 0, 0,
            rkf_trust_timer_cb,
            NULL
        );
        if (g_trust_timer) CFRunLoopAddTimer(rl, g_trust_timer, kCFRunLoopDefaultMode);
    }

    rkf_setup_ipc_socket(g_sock_path);
    rkf_write_pid_file(g_pid_path);

    // Block in kernel mach_msg wait — 0.0% CPU when idle.
    CFRunLoopRun();

    // Clean shutdown: restore user typing layout if currently overridden.
    uint8_t target[RKF_ID_CAP];
    uint32_t tlen = 0;
    uint8_t reason = 0;
    uint8_t has_quit = rkf_sm_on_quit(g_sm, target, sizeof(target), &tlen, &reason);
    rkf_apply_action(has_quit, (const char *)target, tlen, reason);

    rkf_stop_monitoring();
    rkf_teardown_ipc_socket();
    rkf_teardown_workspace_observer();
    CFNotificationCenterRemoveEveryObserver(dist, &g_sm);

    if (g_trust_timer) {
        CFRunLoopTimerInvalidate(g_trust_timer);
        CFRelease(g_trust_timer);
        g_trust_timer = NULL;
    }
    if (sig_src) {
        CFRunLoopRemoveSource(rl, sig_src, kCFRunLoopDefaultMode);
        CFRelease(sig_src);
    }
    if (sig_fd) {
        CFFileDescriptorInvalidate(sig_fd);
        CFRelease(sig_fd);
    }
    if (g_sig_pipe[1] >= 0) {
        close(g_sig_pipe[1]);
        g_sig_pipe[1] = -1;
    }
    if (g_pid_path[0]) unlink(g_pid_path);
    rkf_clear_sources();
    rkf_sm_destroy(g_sm);
    g_sm = 0;
    return 0;
}
