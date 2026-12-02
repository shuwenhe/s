#include <stdint.h>
#include <stddef.h>

typedef uint64_t SV;

typedef struct {
    uint64_t tag;
    uint64_t len;
    unsigned char bytes[];
} s_string;

typedef struct {
    uint64_t tag;
    uint64_t len;
    SV values[];
} s_array;

typedef struct {
    uint64_t variant;
    SV payload;
} s_result;

typedef struct {
    SV key;
    SV value;
} s_record_slot;

typedef struct {
    uint64_t tag;
    SV type_name;
    uint64_t len;
    uint64_t cap;
    s_record_slot *slots;
} s_record;

extern void *s_alloc(uint64_t size);
extern uint64_t s_heap_cursor;
extern uint64_t s_heap_storage_begin;
extern uint64_t s_heap_storage_end;
extern uint64_t s_alloc_total_calls;
extern uint64_t s_alloc_total_bytes;
extern uint64_t s_alloc_peak_used;
extern uint64_t s_alloc_max_request;
extern uint64_t s_alloc_failures;
extern uint64_t s_alloc_last_request;
extern uint64_t s_alloc_last_cursor;
extern uint64_t s_alloc_last_capacity;
extern unsigned char s_literal_rodata_begin[];
extern unsigned char s_literal_rodata_end[];

uint64_t s_host_argc = 0;
char **s_host_argv = (char **)0;
char **s_host_envp = (char **)0;
uint64_t s_alloc_trace_enabled = 0;

static unsigned char s_byte_value_data[256];
static struct {
    uint64_t tag;
    uint64_t len;
    unsigned char value;
    unsigned char zero;
} s_byte_value_pool[256];
static int s_byte_value_ready = 0;
static SV s_host_args_cache = 0;
static uint64_t s_temp_counter = 0;
static struct {
    uint64_t tag;
    uint64_t len;
    unsigned char bytes[7];
} s_record_type_key = {2, 6, {'_', '_', 't', 'y', 'p', 'e', 0}};
SV s_cmp(SV left, SV right);
static int s_text_equal_n(const char *a, const char *b, uint64_t n);

static inline SV s_int_tag(int64_t value) {
    return (SV)value;
}

static inline int64_t s_int_untag(SV value) {
    return (int64_t)value;
}

static inline int s_is_tagged_int(SV value) {
    return !(value >= 0x10000ULL && (value & 7ULL) == 0);
}

static inline long s_syscall0(long n) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0");
    __asm__ __volatile__("svc #0" : "=r"(x0) : "r"(x8) : "memory");
    return x0;
}

static inline long s_syscall1(long n, long a0) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a0;
    __asm__ __volatile__("svc #0" : "+r"(x0) : "r"(x8) : "memory");
    return x0;
}

static inline long s_syscall2(long n, long a0, long a1) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    __asm__ __volatile__("svc #0" : "+r"(x0) : "r"(x8), "r"(x1) : "memory");
    return x0;
}

static inline long s_syscall3(long n, long a0, long a1, long a2) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    register long x2 __asm__("x2") = a2;
    __asm__ __volatile__("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2) : "memory");
    return x0;
}

static inline long s_syscall4(long n, long a0, long a1, long a2, long a3) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    register long x2 __asm__("x2") = a2;
    register long x3 __asm__("x3") = a3;
    __asm__ __volatile__("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3) : "memory");
    return x0;
}

static inline long s_syscall5(long n, long a0, long a1, long a2, long a3, long a4) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    register long x2 __asm__("x2") = a2;
    register long x3 __asm__("x3") = a3;
    register long x4 __asm__("x4") = a4;
    __asm__ __volatile__("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4) : "memory");
    return x0;
}

static inline long s_syscall6(long n, long a0, long a1, long a2, long a3, long a4, long a5) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a0;
    register long x1 __asm__("x1") = a1;
    register long x2 __asm__("x2") = a2;
    register long x3 __asm__("x3") = a3;
    register long x4 __asm__("x4") = a4;
    register long x5 __asm__("x5") = a5;
    __asm__ __volatile__("svc #0" : "+r"(x0) : "r"(x8), "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5) : "memory");
    return x0;
}

static int s_is_sys_error(long value) {
    return value < 0 && value >= -4095;
}

static uint64_t s_text_len(const char *text) {
    uint64_t n = 0;
    if (!text) return 0;
    while (text[n] != '\0') n++;
    return n;
}

static void s_diag_write_cstr(const char *text) {
    uint64_t len = s_text_len(text);
    if (len == 0) return;
    (void)s_syscall3(64, 2, (long)text, (long)len);
}

static void s_diag_write_u64(uint64_t value) {
    char buf[32];
    uint64_t i = 0;
    if (value == 0) {
        buf[0] = '0';
        (void)s_syscall3(64, 2, (long)buf, 1);
        return;
    }
    while (value > 0 && i < sizeof(buf)) {
        buf[i] = (char)('0' + (value % 10));
        value /= 10;
        i++;
    }
    while (i > 0) {
        i--;
        (void)s_syscall3(64, 2, (long)(buf + i), 1);
    }
}

static int s_env_is_truthy(const char *key) {
    uint64_t key_len = s_text_len(key);
    uint64_t i = 0;
    if (!s_host_envp) return 0;
    while (s_host_envp[i]) {
        char *entry = s_host_envp[i];
        uint64_t pos = 0;
        while (entry[pos] && entry[pos] != '=') pos++;
        if (entry[pos] == '=' && pos == key_len && s_text_equal_n(entry, key, key_len)) {
            const char *value = entry + pos + 1;
            uint64_t len = s_text_len(value);
            if (len == 0) return 0;
            if (len == 1 && value[0] == '1') return 1;
            if (len == 2 && value[0] == 'o' && value[1] == 'n') return 1;
            if (len == 3 && value[0] == 'y' && value[1] == 'e' && value[2] == 's') return 1;
            if (len == 4 && value[0] == 't' && value[1] == 'r' && value[2] == 'u' && value[3] == 'e') return 1;
            return 0;
        }
        i++;
    }
    return 0;
}

void s_runtime_init(void) {
    s_alloc_trace_enabled = s_env_is_truthy("S_ALLOC_TRACE") ? 1 : 0;
}

void s_alloc_trace_report(void) {
    uint64_t begin = s_heap_storage_begin;
    uint64_t end = s_heap_storage_end;
    uint64_t cursor = s_heap_cursor;
    uint64_t capacity = (end >= begin) ? (end - begin) : 0;
    uint64_t used = (cursor >= begin) ? (cursor - begin) : 0;
    if (!s_alloc_trace_enabled) return;
    s_diag_write_cstr("ALLOCTRACE total_calls=");
    s_diag_write_u64(s_alloc_total_calls);
    s_diag_write_cstr(" total_allocated=");
    s_diag_write_u64(s_alloc_total_bytes);
    s_diag_write_cstr(" peak_used=");
    s_diag_write_u64(s_alloc_peak_used);
    s_diag_write_cstr(" used=");
    s_diag_write_u64(used);
    s_diag_write_cstr(" capacity=");
    s_diag_write_u64(capacity);
    s_diag_write_cstr(" max_request=");
    s_diag_write_u64(s_alloc_max_request);
    s_diag_write_cstr(" failures=");
    s_diag_write_u64(s_alloc_failures);
    s_diag_write_cstr(" last_request=");
    s_diag_write_u64(s_alloc_last_request);
    s_diag_write_cstr(" last_cursor=");
    s_diag_write_u64(s_alloc_last_cursor);
    s_diag_write_cstr(" last_capacity=");
    s_diag_write_u64(s_alloc_last_capacity);
    s_diag_write_cstr("\n");
}

static int s_text_equal_n(const char *a, const char *b, uint64_t n) {
    uint64_t i = 0;
    for (i = 0; i < n; i++) if (a[i] != b[i]) return 0;
    return 1;
}

static void s_copy_bytes(unsigned char *dst, const unsigned char *src, uint64_t n) {
    uint64_t i = 0;
    for (i = 0; i < n; i++) dst[i] = src[i];
}

static SV s_empty_string(void) {
    static struct {
        uint64_t tag;
        uint64_t len;
        unsigned char zero;
    } empty = {2, 0, 0};
    return (SV)&empty;
}

static int s_is_managed_pointer(SV value) {
    uintptr_t p = (uintptr_t)value;
    uintptr_t heap_begin = (uintptr_t)s_heap_storage_begin;
    uintptr_t heap_end = (uintptr_t)s_heap_storage_end;
    uintptr_t heap_used = (uintptr_t)s_heap_cursor;
    uintptr_t byte_begin = (uintptr_t)&s_byte_value_pool[0];
    uintptr_t byte_end = (uintptr_t)(&s_byte_value_pool[256]);
    uintptr_t ro_begin = (uintptr_t)s_literal_rodata_begin;
    uintptr_t ro_end = (uintptr_t)s_literal_rodata_end;
    uintptr_t empty_ptr = (uintptr_t)s_empty_string();
    if (!value || s_is_tagged_int(value)) return 0;
    if ((p & 7ULL) != 0) return 0;
    if (heap_begin != 0 && heap_end >= heap_begin) {
        if (heap_used == 0 || heap_used < heap_begin || heap_used > heap_end) heap_used = heap_begin;
        if (p >= heap_begin && p < heap_used) return 1;
    }
    if (p >= byte_begin && p < byte_end) return 1;
    if (p >= ro_begin && p < ro_end) return 1;
    if (p == empty_ptr) return 1;
    return 0;
}

static SV s_new_string(const unsigned char *bytes, uint64_t len) {
    s_string *obj = (s_string *)s_alloc(16 + len + 1);
    if (!obj) return s_empty_string();
    obj->tag = 2;
    obj->len = len;
    if (len > 0 && bytes) s_copy_bytes(obj->bytes, bytes, len);
    obj->bytes[len] = 0;
    return (SV)obj;
}

static s_string *s_expect_string(SV value) {
    s_string *text;
    if (!s_is_managed_pointer(value)) return (s_string *)0;
    text = (s_string *)value;
    if (text->tag != 2) return (s_string *)0;
    return text;
}

static s_array *s_expect_array(SV value) {
    s_array *array;
    if (!s_is_managed_pointer(value)) return (s_array *)0;
    array = (s_array *)value;
    if (array->tag != 4) return (s_array *)0;
    return array;
}

static s_record *s_expect_record(SV value) {
    s_record *record;
    if (!s_is_managed_pointer(value)) return (s_record *)0;
    record = (s_record *)value;
    if (record->tag != 8) return (s_record *)0;
    return record;
}

static s_record *s_record_new_empty(void) {
    s_record *record = (s_record *)s_alloc(sizeof(s_record));
    if (!record) return (s_record *)0;
    record->tag = 8;
    record->type_name = s_empty_string();
    record->len = 0;
    record->cap = 0;
    record->slots = (s_record_slot *)0;
    return record;
}

SV s_record_get(SV object, SV key) {
    s_record *record = s_expect_record(object);
    uint64_t i = 0;
    if (!record) return 0;
    if (s_cmp(key, (SV)&s_record_type_key) == 0) return record->type_name;
    for (i = 0; i < record->len; i++) {
        if (s_cmp(record->slots[i].key, key) == 0) return record->slots[i].value;
    }
    return 0;
}

SV s_record_set(SV object, SV key, SV value) {
    s_record *record = s_expect_record(object);
    uint64_t i = 0;
    uint64_t new_cap = 0;
    s_record_slot *slots = (s_record_slot *)0;
    if (!record) record = s_record_new_empty();
    if (!record) return 0;
    if (s_cmp(key, (SV)&s_record_type_key) == 0) {
        record->type_name = value;
        return (SV)record;
    }
    for (i = 0; i < record->len; i++) {
        if (s_cmp(record->slots[i].key, key) == 0) {
            record->slots[i].value = value;
            return (SV)record;
        }
    }
    if (record->len == record->cap) {
        new_cap = record->cap == 0 ? 4 : record->cap * 2;
        slots = (s_record_slot *)s_alloc(new_cap * sizeof(s_record_slot));
        if (!slots) return 0;
        for (i = 0; i < record->len; i++) slots[i] = record->slots[i];
        record->slots = slots;
        record->cap = new_cap;
    }
    record->slots[record->len].key = key;
    record->slots[record->len].value = value;
    record->len = record->len + 1;
    return (SV)record;
}

SV s_record_set_path(SV object, SV path, SV value) {
    s_string *spec = s_expect_string(path);
    SV parents[32];
    SV keys[32];
    uint64_t starts[32];
    uint64_t lens[32];
    uint64_t count = 0;
    uint64_t i = 0;
    uint64_t seg_start = 0;
    SV current = object;
    if (!spec || spec->len == 0) return object;
    for (i = 0; i <= spec->len; i++) {
        if (i < spec->len && spec->bytes[i] != '.') continue;
        if (i == seg_start) return object;
        if (count >= 32) return object;
        starts[count] = seg_start;
        lens[count] = i - seg_start;
        count++;
        seg_start = i + 1;
    }
    if (count == 0) return object;
    for (i = 0; i + 1 < count; i++) {
        SV key = s_new_string(spec->bytes + starts[i], lens[i]);
        keys[i] = key;
        parents[i] = current;
        current = s_record_get(current, key);
    }
    current = s_record_set(current, s_new_string(spec->bytes + starts[count - 1], lens[count - 1]), value);
    while (count > 1) {
        count--;
        current = s_record_set(parents[count - 1], keys[count - 1], current);
    }
    return current;
}

SV s_value_add(SV left, SV right) {
    s_string *a = s_expect_string(left);
    s_string *b = s_expect_string(right);
    s_string *out;
    uint64_t i = 0;
    if (a && b) {
        if (left == 0 && b->tag == 2) return right;
        if (right == 0 && a->tag == 2) return left;
        if (a->tag != 2 || b->tag != 2) return 0;
        if (a->len == 0) return right;
        if (b->len == 0) return left;
        if (a->len > (~(uint64_t)0) - b->len) return 0;
        out = (s_string *)s_alloc(sizeof(s_string) + a->len + b->len + 1);
        if (!out) return 0;
        out->tag = 2;
        out->len = a->len + b->len;
        for (i = 0; i < a->len; i++) out->bytes[i] = a->bytes[i];
        for (i = 0; i < b->len; i++) out->bytes[a->len + i] = b->bytes[i];
        out->bytes[out->len] = 0;
        return (SV)out;
    }
    return s_int_tag(s_int_untag(left) + s_int_untag(right));
}

SV s_cmp(SV left, SV right) {
    s_string *a = s_expect_string(left);
    s_string *b = s_expect_string(right);
    if (left == 0 && right == 0) return 0;
    if (left == 0 && b) return b->len == 0 ? 0 : (SV)-1;
    if (right == 0 && a) return a->len == 0 ? 0 : (SV)1;
    if (a && b) {
        uint64_t i = 0;
        uint64_t limit = a->len < b->len ? a->len : b->len;
        for (i = 0; i < limit; i++) {
            if (a->bytes[i] < b->bytes[i]) return (SV)-1;
            if (a->bytes[i] > b->bytes[i]) return (SV)1;
        }
        if (a->len < b->len) return (SV)-1;
        if (a->len > b->len) return (SV)1;
        return 0;
    }
    if ((int64_t)left < (int64_t)right) return (SV)-1;
    if ((int64_t)left > (int64_t)right) return (SV)1;
    return 0;
}

static char *s_string_to_c(SV value) {
    s_string *text = s_expect_string(value);
    char *out;
    uint64_t i = 0;
    if (!text) return (char *)0;
    out = (char *)s_alloc(text->len + 1);
    if (!out) return (char *)0;
    for (i = 0; i < text->len; i++) out[i] = (char)text->bytes[i];
    out[text->len] = 0;
    return out;
}

static int s_string_contains_slash(SV value) {
    s_string *text = s_expect_string(value);
    uint64_t i = 0;
    if (!text) return 0;
    for (i = 0; i < text->len; i++) if (text->bytes[i] == '/') return 1;
    return 0;
}

static void s_init_byte_values(void) {
    uint64_t i = 0;
    if (s_byte_value_ready) return;
    for (i = 0; i < 256; i++) {
        s_byte_value_data[i] = (unsigned char)i;
        s_byte_value_pool[i].tag = 2;
        s_byte_value_pool[i].len = 1;
        s_byte_value_pool[i].value = (unsigned char)i;
        s_byte_value_pool[i].zero = 0;
    }
    s_byte_value_ready = 1;
}

static SV s_byte_string(unsigned int value) {
    s_init_byte_values();
    return (SV)&s_byte_value_pool[value & 0xffU];
}

static SV s_result_make(uint64_t variant, SV payload) {
    s_result *result = (s_result *)s_alloc(sizeof(s_result));
    if (!result) return 0;
    result->variant = variant;
    result->payload = payload;
    return (SV)result;
}

static SV s_result_ok(SV payload) {
    return s_result_make(0, payload);
}

static SV s_result_err(SV payload) {
    return s_result_make(1, payload);
}

static SV s_error_message(const char *message) {
    return s_new_string((const unsigned char *)message, s_text_len(message));
}

static SV s_read_file_internal(SV path, int *ok_out, int reject_nul) {
    char *c_path = s_string_to_c(path);
    long fd;
    long n;
    long total;
    uint64_t i = 0;
    s_string *text;
    if (ok_out) *ok_out = 0;
    if (!c_path) return s_empty_string();
    fd = s_syscall4(56, -100, (long)c_path, 0, 0);
    if (s_is_sys_error(fd)) return s_empty_string();
    total = s_syscall3(62, fd, 0, 2);
    if (s_is_sys_error(total) || total < 0) {
        s_syscall1(57, fd);
        return s_empty_string();
    }
    if (s_is_sys_error(s_syscall3(62, fd, 0, 0))) {
        s_syscall1(57, fd);
        return s_empty_string();
    }
    text = (s_string *)s_alloc(16 + (uint64_t)total + 1);
    if (!text) {
        s_syscall1(57, fd);
        return s_empty_string();
    }
    text->tag = 2;
    text->len = (uint64_t)total;
    while (i < (uint64_t)total) {
        n = s_syscall3(63, fd, (long)(text->bytes + i), (long)((uint64_t)total - i));
        if (n == 0) break;
        if (s_is_sys_error(n)) {
            s_syscall1(57, fd);
            return s_empty_string();
        }
        i += (uint64_t)n;
    }
    s_syscall1(57, fd);
    if (i != (uint64_t)total) return s_empty_string();
    if (reject_nul) {
        uint64_t k = 0;
        for (k = 0; k < (uint64_t)total; k++) if (text->bytes[k] == 0) return s_empty_string();
    }
    text->bytes[total] = 0;
    if (ok_out) *ok_out = 1;
    return (SV)text;
}

static SV s_write_file_internal(SV path, SV value, int *ok_out) {
    char *c_path = s_string_to_c(path);
    s_string *text = s_expect_string(value);
    long fd;
    uint64_t at = 0;
    if (ok_out) *ok_out = 0;
    if (!c_path || !text) return s_int_tag(1);
    fd = s_syscall4(56, -100, (long)c_path, 577, 0644);
    if (s_is_sys_error(fd)) return s_int_tag(1);
    while (at < text->len) {
        long n = s_syscall3(64, fd, (long)(text->bytes + at), (long)(text->len - at));
        if (n == 0 || s_is_sys_error(n)) {
            s_syscall1(57, fd);
            return s_int_tag(1);
        }
        at += (uint64_t)n;
    }
    if (s_is_sys_error(s_syscall1(57, fd))) return s_int_tag(1);
    if (ok_out) *ok_out = 1;
    return s_int_tag(0);
}

static char *s_env_lookup_cstr(const char *key, uint64_t key_len) {
    uint64_t i = 0;
    if (!s_host_envp) return (char *)0;
    while (s_host_envp[i]) {
        char *entry = s_host_envp[i];
        uint64_t pos = 0;
        while (entry[pos] && entry[pos] != '=') pos++;
        if (entry[pos] == '=' && pos == key_len && s_text_equal_n(entry, key, key_len)) return entry + pos + 1;
        i++;
    }
    return (char *)0;
}

static SV s_env_lookup_s(SV key, SV fallback) {
    s_string *needle = s_expect_string(key);
    char *value;
    if (!needle) return fallback;
    value = s_env_lookup_cstr((const char *)needle->bytes, needle->len);
    if (!value) return fallback;
    return s_new_string((const unsigned char *)value, s_text_len(value));
}

static int s_stat_pair(const char *path, uint64_t *dev, uint64_t *ino) {
    struct {
        uint64_t st_dev;
        uint64_t st_ino;
        unsigned char rest[240];
    } st;
    long rc;
    rc = s_syscall4(79, -100, (long)path, (long)&st, 0);
    if (s_is_sys_error(rc)) return 0;
    *dev = st.st_dev;
    *ino = st.st_ino;
    return 1;
}

static SV s_exec_path_from_argv(char **argv, SV command) {
    char *env_path;
    uint64_t i = 0;
    if (!argv || !argv[0]) return 0;
    if (s_string_contains_slash(command)) {
        s_syscall3(221, (long)argv[0], (long)argv, (long)s_host_envp);
        return 0;
    }
    env_path = s_env_lookup_cstr("PATH", 4);
    if (!env_path) env_path = "/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin";
    while (1) {
        uint64_t start = i;
        uint64_t part_len = 0;
        uint64_t cmd_len = s_text_len(argv[0]);
        char *candidate;
        while (env_path[i] != '\0' && env_path[i] != ':') i++;
        part_len = i - start;
        candidate = (char *)s_alloc(part_len + 1 + cmd_len + 1);
        if (!candidate) return 0;
        if (part_len > 0) {
            uint64_t j = 0;
            for (j = 0; j < part_len; j++) candidate[j] = env_path[start + j];
        }
        candidate[part_len] = '/';
        {
            uint64_t j = 0;
            for (j = 0; j < cmd_len; j++) candidate[part_len + 1 + j] = argv[0][j];
        }
        candidate[part_len + 1 + cmd_len] = 0;
        s_syscall3(221, (long)candidate, (long)argv, (long)s_host_envp);
        if (env_path[i] == '\0') break;
        i++;
    }
    return 0;
}

static SV s_run_argv_internal(SV args) {
    s_array *array = s_expect_array(args);
    char **argv;
    uint64_t i = 0;
    long pid;
    int status = 0;
    if (!array || array->tag != 4 || array->len == 0) return s_int_tag(127);
    argv = (char **)s_alloc(sizeof(char *) * (array->len + 1));
    if (!argv) return s_int_tag(127);
    for (i = 0; i < array->len; i++) {
        argv[i] = s_string_to_c(array->values[i]);
        if (!argv[i]) return s_int_tag(127);
    }
    argv[array->len] = (char *)0;
    pid = s_syscall5(220, 17, 0, 0, 0, 0);
    if (s_is_sys_error(pid)) return s_int_tag(127);
    if (pid == 0) {
        s_exec_path_from_argv(argv, array->values[0]);
        s_syscall1(93, 127);
        while (1) {}
    }
    while (1) {
        long waited = s_syscall4(260, pid, (long)&status, 0, 0);
        if (waited == pid) break;
        if (waited == -4) continue;
        return s_int_tag(127);
    }
    if ((status & 0x7f) == 0) return s_int_tag((status >> 8) & 0xff);
    return s_int_tag(128 + (status & 0x7f));
}

SV s_fn_host_args(void) {
    uint64_t i = 0;
    s_array *array;
    if (s_host_args_cache) return s_host_args_cache;
    array = (s_array *)s_alloc(16 + s_host_argc * sizeof(SV));
    if (!array) return 0;
    array->tag = 4;
    array->len = s_host_argc;
    for (i = 0; i < s_host_argc; i++) {
        char *arg = s_host_argv ? s_host_argv[i] : (char *)0;
        if (!arg) {
            array->values[i] = s_empty_string();
            continue;
        }
        array->values[i] = s_new_string((const unsigned char *)arg, s_text_len(arg));
    }
    s_host_args_cache = (SV)array;
    return s_host_args_cache;
}

SV s_fn___host_char_at(SV text, SV index) {
    s_string *s = s_expect_string(text);
    int64_t i = s_int_untag(index);
    if (!s || s->tag != 2 || i < 0 || (uint64_t)i >= s->len) return s_empty_string();
    return s_byte_string((unsigned int)s->bytes[i]);
}

SV s_fn___host_byte_at(SV text, SV index) {
    s_string *s = s_expect_string(text);
    int64_t i = s_int_untag(index);
    if (!s || s->tag != 2 || i < 0 || (uint64_t)i >= s->len) return s_int_tag(0);
    return s_int_tag((int64_t)s->bytes[i]);
}

SV s_fn___host_slice(SV text, SV begin, SV end) {
    s_string *s = s_expect_string(text);
    int64_t b = s_int_untag(begin);
    int64_t e = s_int_untag(end);
    if (!s || s->tag != 2 || b < 0 || e < b || (uint64_t)e > s->len) return s_empty_string();
    return s_new_string(s->bytes + b, (uint64_t)(e - b));
}

SV s_fn___string_char_at(SV text, SV index) {
    return s_fn___host_char_at(text, index);
}

SV s_fn___string_slice(SV text, SV begin, SV end) {
    return s_fn___host_slice(text, begin, end);
}

SV s_fn___int_to_string(SV tagged_value) {
    char buf[32];
    int64_t value = s_int_untag(tagged_value);
    uint64_t len = 0;
    uint64_t start = 0;
    uint64_t i = 0;
    if (value == 0) return s_new_string((const unsigned char *)"0", 1);
    if (value < 0) {
        buf[len++] = '-';
        start = len;
        value = -value;
    }
    while (value > 0 && len < sizeof(buf)) {
        int digit = (int)(value % 10);
        buf[len++] = (char)('0' + digit);
        value /= 10;
    }
    for (i = 0; i < (len - start) / 2; i++) {
        char tmp = buf[start + i];
        buf[start + i] = buf[len - 1 - i];
        buf[len - 1 - i] = tmp;
    }
    return s_new_string((const unsigned char *)buf, len);
}

SV s_fn___host_println(SV text) {
    s_string *s = s_expect_string(text);
    if (!s) return s_int_tag(0);
    if (s->len > 0) s_syscall3(64, 1, (long)s->bytes, (long)s->len);
    s_syscall3(64, 1, (long)"\n", 1);
    return s_int_tag(0);
}

SV s_fn___host_eprintln(SV text) {
    s_string *s = s_expect_string(text);
    if (!s) return s_int_tag(0);
    if (s->len > 0) s_syscall3(64, 2, (long)s->bytes, (long)s->len);
    s_syscall3(64, 2, (long)"\n", 1);
    return s_int_tag(0);
}

SV s_fn___host_exit(SV code) {
    s_syscall1(93, s_int_untag(code));
    while (1) {}
}

SV s_fn_runtime_env_get(SV key, SV fallback) {
    return s_env_lookup_s(key, fallback);
}

SV s_fn___host_read_to_string(SV path) {
    int ok = 0;
    return s_read_file_internal(path, &ok, 0);
}

SV s_fn___host_read_source(SV path) {
    int ok = 0;
    return s_read_file_internal(path, &ok, 1);
}

SV s_fn___host_write_text_file(SV path, SV value) {
    int ok = 0;
    (void)s_write_file_internal(path, value, &ok);
    return ok ? s_int_tag(0) : s_int_tag(1);
}

SV s_fn___host_same_file(SV left, SV right) {
    char *l = s_string_to_c(left);
    char *r = s_string_to_c(right);
    uint64_t ldev = 0, lino = 0, rdev = 0, rino = 0;
    if (!l || !r) return s_int_tag(0);
    if (!s_stat_pair(l, &ldev, &lino)) return s_int_tag(0);
    if (!s_stat_pair(r, &rdev, &rino)) return s_int_tag(0);
    return (ldev == rdev && lino == rino) ? s_int_tag(1) : s_int_tag(0);
}

SV s_fn___host_rename_file(SV from, SV to) {
    char *src = s_string_to_c(from);
    char *dst = s_string_to_c(to);
    long rc;
    if (!src || !dst) return s_int_tag(1);
    rc = s_syscall4(38, -100, (long)src, -100, (long)dst);
    return s_is_sys_error(rc) ? s_int_tag(1) : s_int_tag(0);
}

SV s_fn___host_make_temp_dir_in(SV dir) {
    s_string *base = s_expect_string(dir);
    uint64_t i = 0;
    char *path;
    long pid = s_syscall0(172);
    if (!base || base->tag != 2) return s_empty_string();
    path = (char *)s_alloc(base->len + 64);
    if (!path) return s_empty_string();
    for (i = 0; i < base->len; i++) path[i] = (char)base->bytes[i];
    if (base->len == 0 || path[base->len - 1] != '/') path[i++] = '/';
    {
        SV pid_text = s_fn___int_to_string(s_int_tag(pid));
        SV seq_text = s_fn___int_to_string(s_int_tag((int64_t)(++s_temp_counter)));
        s_string *p = s_expect_string(pid_text);
        s_string *q = s_expect_string(seq_text);
        uint64_t j = 0;
        const char prefix[] = "s_tmp_";
        for (j = 0; j < sizeof(prefix) - 1; j++) path[i++] = prefix[j];
        if (p) for (j = 0; j < p->len; j++) path[i++] = (char)p->bytes[j];
        path[i++] = '_';
        if (q) for (j = 0; j < q->len; j++) path[i++] = (char)q->bytes[j];
    }
    path[i] = 0;
    if (s_is_sys_error(s_syscall3(34, -100, (long)path, 0700))) return s_empty_string();
    return s_new_string((const unsigned char *)path, i);
}

SV s_fn___host_run_argv(SV args) {
    return s_run_argv_internal(args);
}

SV s_fn___host_read_to_string_with_error(SV path) {
    int ok = 0;
    SV text = s_read_file_internal(path, &ok, 0);
    if (ok) return s_result_ok(text);
    return s_result_err(s_error_message("read failed"));
}

SV s_fn___host_write_text_file_with_error(SV path, SV value) {
    int ok = 0;
    s_write_file_internal(path, value, &ok);
    if (ok) return s_result_ok(s_int_tag(0));
    return s_result_err(s_error_message("write failed"));
}

SV s_fn___host_make_temp_dir_with_error(SV prefix) {
    SV value = s_fn___host_make_temp_dir_in(prefix);
    if (value && value != s_empty_string()) return s_result_ok(value);
    return s_result_err(s_error_message("mkdir failed"));
}

SV s_fn___host_run_process(SV argv) {
    SV status = s_run_argv_internal(argv);
    if (s_int_untag(status) == 0) return s_result_ok(s_int_tag(0));
    return s_result_err(s_error_message("process failed"));
}

SV s_fn___host_run_process_output(SV argv) {
    SV status = s_run_argv_internal(argv);
    if (s_int_untag(status) == 0) return s_result_ok(s_empty_string());
    return s_result_err(s_error_message("process failed"));
}
