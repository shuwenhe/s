#if !defined(__APPLE__) && !defined(_POSIX_C_SOURCE)
#define _POSIX_C_SOURCE 200809L
#endif
#include <ctype.h>
#include <errno.h>
#include <stdint.h>
#include <stdbool.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <unistd.h>
#include "target.h"

#define ARM64_MAX_INS 262144
#define ARM64_MAX_FUNCS 4096
#define ARM64_MAX_LOCALS 8192
#define ARM64_MAX_ARGS 16
#define ARM64_MAX_GLOBALS 8192
#define ARM64_TEXT_CAP 1024
#define ARM64_CALL_SCRATCH_BYTES (ARM64_MAX_ARGS * 8)

typedef struct arm64_ir_ins {
	char op[32];
	char result[ARM64_TEXT_CAP];
	char operand1[ARM64_TEXT_CAP];
	char operand2[ARM64_TEXT_CAP];
} arm64_ir_ins;

typedef struct arm64_ir_program {
	arm64_ir_ins ins[ARM64_MAX_INS];
	size_t len;
} arm64_ir_program;

typedef struct arm64_local_slot {
	char name[ARM64_TEXT_CAP];
	int offset;
} arm64_local_slot;

typedef struct arm64_function {
	char name[ARM64_TEXT_CAP];
	size_t begin;
	size_t end;
	arm64_local_slot locals[ARM64_MAX_LOCALS];
	size_t local_count;
	int frame_size;
} arm64_function;

typedef struct arm64_module {
	arm64_ir_program ir;
	arm64_function functions[ARM64_MAX_FUNCS];
	size_t function_count;
	arm64_local_slot globals[ARM64_MAX_GLOBALS];
	size_t global_count;
} arm64_module;

static size_t arm64_literal_counter = 0;
static int arm64_array_literal_depth = 0;
static bool arm64_is_string_literal(const char *text);
static bool arm64_is_array_literal(const char *text);
static const arm64_module *arm64_emitting_module = NULL;

static void arm64_copy_text(char *dst, size_t cap, const char *src) {
	size_t i = 0;
	if (!src) src = "";
	if (cap == 0) return;
	for (; i + 1 < cap && src[i] != '\0'; i++) dst[i] = src[i];
	dst[i] = '\0';
}

static bool arm64_split_ir_record(char *line, char *fields[4]) {
	size_t count = 0;
	char *read = line;
	char *write = line;
	fields[count++] = write;
	for (;;) {
		char ch = *read++;
		if (ch == '\\') {
			char escaped = *read++;
			if (escaped == '\0') return false;
			if (escaped == 'n') ch = '\n';
			else if (escaped == 'r') ch = '\r';
			else if (escaped == 't') ch = '\t';
			else ch = escaped;
			*write++ = ch;
			continue;
		}
		if (ch == '|') {
			if (count >= 4) return false;
			*write++ = '\0';
			fields[count++] = write;
			continue;
		}
		if (ch == '\0' || ch == '\n' || ch == '\r') {
			*write = '\0';
			break;
		}
		*write++ = ch;
	}
	return count == 4;
}

static bool arm64_load_ir(const char *path, arm64_ir_program *ir, compile_error *err) {
	FILE *fp = NULL;
	char *line = NULL;
	size_t cap = 0;
	ssize_t n;
	bool saw_header = false;
	ir->len = 0;
	fp = fopen(path, "rb");
	if (!fp) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed to open standalone IR input: %s", path);
		return false;
	}
	while ((n = getline(&line, &cap, fp)) >= 0) {
		char *fields[4];
		arm64_ir_ins *ins;
		(void)n;
		if (!saw_header) {
			saw_header = true;
			if (strncmp(line, "SSEED-TARGET-V1", 15) != 0) {
				error_set(err, ERR_SEMANTIC, 1, 1, "invalid standalone IR header");
				free(line);
				fclose(fp);
				return false;
			}
			continue;
		}
		if (line[0] == '\0' || line[0] == '\n' || line[0] == '\r') continue;
		if (ir->len >= ARM64_MAX_INS || !arm64_split_ir_record(line, fields)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "invalid or oversized standalone IR");
			free(line);
			fclose(fp);
			return false;
		}
		ins = &ir->ins[ir->len++];
		arm64_copy_text(ins->op, sizeof(ins->op), fields[0]);
		arm64_copy_text(ins->result, sizeof(ins->result), fields[1]);
		arm64_copy_text(ins->operand1, sizeof(ins->operand1), fields[2]);
		arm64_copy_text(ins->operand2, sizeof(ins->operand2), fields[3]);
	}
	free(line);
	if (fclose(fp) != 0 || !saw_header) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed reading standalone IR input: %s", path);
		return false;
	}
	return true;
}

static int arm64_integer_base(const char *text) {
	const char *digits = text;
	if (*digits == '+' || *digits == '-') digits++;
	return digits[0] == '0' && (digits[1] == 'x' || digits[1] == 'X') ? 16 : 10;
}

static bool arm64_is_integer(const char *text) {
	char *end = NULL;
	if (!text || !*text) return false;
	errno = 0;
	(void)strtoll(text, &end, arm64_integer_base(text));
	return errno == 0 && end && *end == '\0';
}

static bool arm64_is_string_literal(const char *text) {
	size_t len = text ? strlen(text) : 0;
	return len >= 2 && text[0] == '"' && text[len - 1] == '"';
}

static bool arm64_is_array_literal(const char *text) {
	size_t len = text ? strlen(text) : 0;
	return len >= 2 && text[0] == '[' && text[len - 1] == ']';
}

static bool arm64_is_literal(const char *text) {
	if (!text || !*text) return false;
	if (arm64_is_array_literal(text)) return true;
	if (arm64_is_string_literal(text)) return true;
	if (arm64_is_integer(text)) return true;
	if (strcmp(text, "true") == 0 || strcmp(text, "false") == 0) return true;
	return false;
}

static void arm64_symbol_text(const char *src, char *dst, size_t cap) {
	size_t i = 0;
	if (!src) src = "";
	if (cap == 0) return;
	for (; src[i] != '\0' && i + 1 < cap; i++) {
		unsigned char ch = (unsigned char)src[i];
		if (isalnum(ch) || ch == '_') dst[i] = (char)ch;
		else dst[i] = '_';
	}
	dst[i] = '\0';
}

static bool arm64_is_variable(const char *text) {
	return text && *text && strcmp(text, "_") != 0 && !arm64_is_literal(text);
}

static bool arm64_supported_op(const char *op) {
	return strcmp(op, "NOP") == 0 ||
		strcmp(op, "FUNC_BEGIN") == 0 ||
		strcmp(op, "FUNC_END") == 0 ||
		strcmp(op, "PARAM") == 0 ||
		strcmp(op, "LABEL") == 0 ||
		strcmp(op, "JUMP") == 0 ||
		strcmp(op, "JUMP_IF_FALSE") == 0 ||
		strcmp(op, "ARG") == 0 ||
		strcmp(op, "CALL") == 0 ||
		strcmp(op, "RET") == 0 ||
		strcmp(op, "MOV") == 0 ||
		strcmp(op, "ARRAY_NEW") == 0 ||
		strcmp(op, "INDEX_SET") == 0 ||
		strcmp(op, "UNIT") == 0 ||
		strcmp(op, "TRAP") == 0 ||
		strcmp(op, "ADD") == 0 ||
		strcmp(op, "SUB") == 0 ||
		strcmp(op, "MUL") == 0 ||
		strcmp(op, "DIV") == 0 ||
		strcmp(op, "MOD") == 0 ||
		strcmp(op, "CMP_EQ") == 0 ||
		strcmp(op, "CMP_NE") == 0 ||
		strcmp(op, "CMP_LT") == 0 ||
		strcmp(op, "CMP_LE") == 0 ||
		strcmp(op, "CMP_GT") == 0 ||
		strcmp(op, "CMP_GE") == 0;
}

static int arm64_find_slot(arm64_function *fn, const char *name) {
	size_t i;
	for (i = 0; i < fn->local_count; i++) {
		if (strcmp(fn->locals[i].name, name) == 0) return (int)i;
	}
	return -1;
}

static bool arm64_ensure_slot(arm64_function *fn, const char *name, compile_error *err) {
	if (!arm64_is_variable(name)) return true;
	if (arm64_find_slot(fn, name) >= 0) return true;
	if (fn->local_count >= ARM64_MAX_LOCALS) {
		error_set(err, ERR_SEMANTIC, 0, 0, "too many arm64 standalone locals in %s", fn->name);
		return false;
	}
	arm64_copy_text(fn->locals[fn->local_count].name, sizeof(fn->locals[fn->local_count].name), name);
	fn->locals[fn->local_count].offset = ARM64_CALL_SCRATCH_BYTES + (int)(fn->local_count * 8);
	fn->local_count++;
	return true;
}

static int arm64_global_index(const arm64_module *module, const char *name) {
	size_t i = 0;
	if (!module || !name) return -1;
	for (i = 0; i < module->global_count; i++) {
		if (strcmp(module->globals[i].name, name) == 0) return (int)i;
	}
	return -1;
}

static bool arm64_ensure_global(arm64_module *module, const char *name, compile_error *err) {
	if (!module || !name || !*name) return true;
	if (arm64_global_index(module, name) >= 0) return true;
	if (module->global_count >= ARM64_MAX_GLOBALS) {
		error_set(err, ERR_SEMANTIC, 0, 0, "too many arm64 standalone globals");
		return false;
	}
	arm64_copy_text(module->globals[module->global_count].name, sizeof(module->globals[module->global_count].name), name);
	module->globals[module->global_count].offset = 0;
	module->global_count++;
	return true;
}

static bool arm64_analyze_module(arm64_module *module, compile_error *err) {
	size_t i;
	int current = -1;
	module->function_count = 0;
	module->global_count = 0;
	for (i = 0; i < module->ir.len; i++) {
		arm64_ir_ins *ins = &module->ir.ins[i];
		if (strcmp(ins->op, "NOP") == 0 && strncmp(ins->result, "global-slot:", 12) == 0) {
			if (!arm64_ensure_global(module, ins->result + 12, err)) return false;
		}
		if (!arm64_supported_op(ins->op)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone unsupported IR op: %s", ins->op);
			return false;
		}
		if (strcmp(ins->op, "FUNC_BEGIN") == 0) {
			if (module->function_count >= ARM64_MAX_FUNCS) {
				error_set(err, ERR_SEMANTIC, 0, 0, "too many arm64 standalone functions");
				return false;
			}
			current = (int)module->function_count++;
			memset(&module->functions[current], 0, sizeof(module->functions[current]));
			module->functions[current].begin = i;
			arm64_copy_text(module->functions[current].name, sizeof(module->functions[current].name), ins->result);
			continue;
		}
		if (strcmp(ins->op, "FUNC_END") == 0) {
			if (current < 0) {
				error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone malformed IR: FUNC_END without FUNC_BEGIN");
				return false;
			}
			module->functions[current].end = i;
			module->functions[current].frame_size = ARM64_CALL_SCRATCH_BYTES + (int)(module->functions[current].local_count * 8);
			if ((module->functions[current].frame_size % 16) != 0) module->functions[current].frame_size += 8;
			if (module->functions[current].frame_size > 32760) {
				error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone frame too large in %s (limit 32760 bytes)", module->functions[current].name);
				return false;
			}
			current = -1;
			continue;
		}
		if (current < 0) continue;
		if (!arm64_ensure_slot(&module->functions[current], ins->result, err) ||
			!arm64_ensure_slot(&module->functions[current], ins->operand1, err) ||
			!arm64_ensure_slot(&module->functions[current], ins->operand2, err)) {
			return false;
		}
		if (strcmp(ins->op, "CALL") == 0 && !arm64_is_integer(ins->operand2)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone CALL requires integer arg count");
			return false;
		}
		if (strcmp(ins->op, "ARG") == 0 && !arm64_is_variable(ins->result) && !arm64_is_literal(ins->result)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone ARG requires literal or local variable");
			return false;
		}
	}
	if (current >= 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone malformed IR: missing FUNC_END");
		return false;
	}
	return true;
}

static bool arm64_slot_offset(const arm64_function *fn, const char *name, int *offset_out) {
	int index = arm64_find_slot((arm64_function *)fn, name);
	if (index < 0) return false;
	*offset_out = fn->locals[index].offset;
	return true;
}

static bool arm64_emit_load_value(FILE *out, const arm64_function *fn, const char *operand, const char *reg, compile_error *err);
static bool arm64_emit_load_literal(FILE *out, const char *literal, const char *reg, compile_error *err);
static bool arm64_decode_string_literal(const char *literal, unsigned char **bytes_out, size_t *len_out, compile_error *err);
static bool arm64_emit_stack_load(FILE *out, const char *reg, int offset, compile_error *err);
static bool arm64_emit_stack_store(FILE *out, const char *reg, int offset, compile_error *err);
static bool arm64_emit_global_load(FILE *out, int index, const char *reg, compile_error *err);
static bool arm64_emit_global_store(FILE *out, int index, const char *reg, compile_error *err);
static bool arm64_emit_array_literal(FILE *out, const arm64_function *fn, const char *value, const char *reg, compile_error *err);

static bool arm64_is_projection_path(const char *text) {
	const char *dot = NULL;
	if (!text || !*text) return false;
	if (!arm64_is_variable(text)) return false;
	dot = strchr(text, '.');
	return dot != NULL && dot != text && dot[1] != '\0';
}

static bool arm64_projection_root(const char *path, char *root, size_t root_cap) {
	const char *dot = strchr(path, '.');
	size_t n = 0;
	if (!dot || dot == path || !root || root_cap == 0) return false;
	n = (size_t)(dot - path);
	if (n + 1 > root_cap) return false;
	memcpy(root, path, n);
	root[n] = '\0';
	return true;
}

static bool arm64_emit_projection(FILE *out, const arm64_function *fn, const char *path, const char *reg, bool store, const char *store_reg, compile_error *err) {
	char root[ARM64_TEXT_CAP];
	char subpath_literal[ARM64_TEXT_CAP];
	int root_offset = 0;
	int root_global = -1;
	const char *start = NULL;
	const char *cursor = NULL;
	if (!arm64_projection_root(path, root, sizeof(root))) return false;
	if (!arm64_slot_offset(fn, root, &root_offset)) {
		root_global = arm64_global_index(arm64_emitting_module, root);
		if (root_global < 0) return false;
	}
	if (store) {
		const char *subpath = strchr(path, '.');
		size_t n = 0;
		if (!subpath || !subpath[1]) return false;
		subpath++;
		n = strlen(subpath);
		if (n + 3 >= sizeof(subpath_literal)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone projection path too long: %s", path);
			return false;
		}
		subpath_literal[0] = '"';
		memcpy(subpath_literal + 1, subpath, n);
		subpath_literal[n + 1] = '"';
		subpath_literal[n + 2] = '\0';
		if (!arm64_emit_stack_store(out, store_reg, 0, err)) return false;
		if (!arm64_emit_load_value(out, fn, root, "x0", err)) return false;
		if (!arm64_emit_load_literal(out, subpath_literal, "x1", err)) return false;
		if (!arm64_emit_stack_load(out, "x2", 0, err)) return false;
		if (fprintf(out, "    bl s_record_set_path\n") < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone projection set-path");
			return false;
		}
		if (root_global >= 0) {
			if (!arm64_emit_global_store(out, root_global, "x0", err)) return false;
		} else {
			if (!arm64_emit_stack_store(out, "x0", root_offset, err)) return false;
		}
		return true;
	}
	if (!arm64_emit_load_value(out, fn, root, "x0", err)) return false;
	start = strchr(path, '.');
	if (!start) return false;
	cursor = start + 1;
	for (;;) {
		const char *next = strchr(cursor, '.');
		size_t n = next ? (size_t)(next - cursor) : strlen(cursor);
		char key_literal[ARM64_TEXT_CAP];
		bool is_last = next == NULL;
		if (n == 0 || n + 3 >= sizeof(key_literal)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone invalid projection path: %s", path);
			return false;
		}
		key_literal[0] = '"';
		memcpy(key_literal + 1, cursor, n);
		key_literal[n + 1] = '"';
		key_literal[n + 2] = '\0';
		if (!arm64_emit_load_literal(out, key_literal, "x1", err)) return false;
		if (fprintf(out, "    bl s_record_get\n") < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone projection load");
			return false;
		}
		if (is_last) break;
		cursor = next + 1;
	}
	if (!store && strcmp(reg, "x0") != 0) {
		if (fprintf(out, "    mov %s, x0\n", reg) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone projection result");
			return false;
		}
	}
	return true;
}

static bool arm64_decode_path_literal(const char *literal, char *out, size_t cap, compile_error *err) {
	unsigned char *bytes = NULL;
	size_t len = 0;
	if (!arm64_is_string_literal(literal)) return false;
	if (!arm64_decode_string_literal(literal, &bytes, &len, err)) return false;
	if (memchr(bytes, '\0', len) != NULL) {
		free(bytes);
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone path literal contains NUL");
		return false;
	}
	if (len + 1 > cap) {
		free(bytes);
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone path literal too long");
		return false;
	}
	memcpy(out, bytes, len);
	out[len] = '\0';
	free(bytes);
	return true;
}

static bool arm64_emit_u64_immediate(FILE *out, const char *reg, uint64_t value, compile_error *err) {
	bool emitted = false;
	int shift = 0;
	if (value == 0) return fprintf(out, "    mov %s, xzr\n", reg) >= 0;
	for (shift = 0; shift < 64; shift += 16) {
		unsigned chunk = (unsigned)((value >> shift) & 0xffffu);
		if (chunk == 0) continue;
		if (!emitted) {
			if (fprintf(out, "    movz %s, #%u, lsl #%d\n", reg, chunk, shift) < 0) goto write_error;
			emitted = true;
		} else {
			if (fprintf(out, "    movk %s, #%u, lsl #%d\n", reg, chunk, shift) < 0) goto write_error;
		}
	}
	return true;
write_error:
	error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
	return false;
}

static bool arm64_decode_string_literal(const char *literal, unsigned char **bytes_out, size_t *len_out, compile_error *err) {
	size_t src = 1;
	size_t end = strlen(literal) - 1;
	size_t cap = end > src ? end - src : 0;
	size_t len = 0;
	unsigned char *bytes = NULL;
	if (!bytes_out || !len_out || end < src) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone invalid string literal");
		return false;
	}
	bytes = cap > 0 ? (unsigned char *)malloc(cap) : NULL;
	while (src < end) {
		unsigned char c = (unsigned char)literal[src++];
		if (c == '\\') {
			if (src >= end) {
				free(bytes);
				error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone invalid string escape");
				return false;
			}
			c = (unsigned char)literal[src++];
			if (c == 'n') c = '\n';
			else if (c == 'r') c = '\r';
			else if (c == 't') c = '\t';
			else if (c == '\\') c = '\\';
			else if (c == '"') c = '"';
		}
		if (bytes) bytes[len] = c;
		len++;
	}
	*bytes_out = bytes;
	*len_out = len;
	return true;
}

static bool arm64_emit_load_literal(FILE *out, const char *literal, const char *reg, compile_error *err) {
	long long signed_value = 0;
	uint64_t value = 0;
	if (arm64_is_string_literal(literal)) {
		unsigned char *bytes = NULL;
		size_t len = 0;
		size_t i = 0;
		size_t id = arm64_literal_counter++;
		if (!arm64_decode_string_literal(literal, &bytes, &len, err)) return false;
		if (fprintf(out,
			"    .pushsection .rodata\n"
			"    .balign 8\n"
			".Ls_literal_%zu:\n"
			"    .xword 2\n"
			"    .xword %zu\n",
			id, len) < 0) goto string_write_error;
		for (i = 0; i < len; i++) {
			if (fprintf(out, "    .byte %u\n", (unsigned)bytes[i]) < 0) goto string_write_error;
		}
		if (fprintf(out,
			"    .byte 0\n"
			"    .popsection\n"
			"    adrp %s, .Ls_literal_%zu\n"
			"    add %s, %s, :lo12:.Ls_literal_%zu\n",
			reg, id, reg, reg, id) < 0) goto string_write_error;
		free(bytes);
		return true;
string_write_error:
		free(bytes);
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone string literal");
		return false;
	}
	if (strcmp(literal, "true") == 0) literal = "1";
	if (strcmp(literal, "false") == 0) literal = "0";
	if (!arm64_is_integer(literal)) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone unsupported literal: %s", literal);
		return false;
	}
	signed_value = strtoll(literal, NULL, arm64_integer_base(literal));
	value = (uint64_t)signed_value;
	return arm64_emit_u64_immediate(out, reg, value, err);
}

static bool arm64_emit_stack_load(FILE *out, const char *reg, int offset, compile_error *err) {
	if (offset >= 0 && offset <= 32760 && (offset % 8) == 0) {
		if (fprintf(out, "    ldr %s, [sp, #%d]\n", reg, offset) >= 0) return true;
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
		return false;
	}
	if (!arm64_emit_u64_immediate(out, "x12", (uint64_t)(unsigned int)offset, err)) return false;
	if (fprintf(out, "    add x12, sp, x12\n    ldr %s, [x12]\n", reg) < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
		return false;
	}
	return true;
}

static bool arm64_emit_stack_store(FILE *out, const char *reg, int offset, compile_error *err) {
	if (offset >= 0 && offset <= 32760 && (offset % 8) == 0) {
		if (fprintf(out, "    str %s, [sp, #%d]\n", reg, offset) >= 0) return true;
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
		return false;
	}
	if (!arm64_emit_u64_immediate(out, "x12", (uint64_t)(unsigned int)offset, err)) return false;
	if (fprintf(out, "    add x12, sp, x12\n    str %s, [x12]\n", reg) < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
		return false;
	}
	return true;
}

static bool arm64_emit_global_load(FILE *out, int index, const char *reg, compile_error *err) {
	if (fprintf(out,
		"    adrp x12, .Ls_global_%d\n"
		"    add x12, x12, :lo12:.Ls_global_%d\n"
		"    ldr %s, [x12]\n",
		index, index, reg) < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone global load");
		return false;
	}
	return true;
}

static bool arm64_emit_global_store(FILE *out, int index, const char *reg, compile_error *err) {
	if (fprintf(out,
		"    adrp x12, .Ls_global_%d\n"
		"    add x12, x12, :lo12:.Ls_global_%d\n"
		"    str %s, [x12]\n",
		index, index, reg) < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone global store");
		return false;
	}
	return true;
}

static bool arm64_emit_array_literal(FILE *out, const arm64_function *fn, const char *value, const char *reg, compile_error *err) {
	const char *p;
	const char *start;
	const char *end = value + strlen(value) - 1;
	char item[ARM64_TEXT_CAP];
	char *trim_end;
	int count = 0;
	int depth = 0;
	int in_string = 0;
	int item_index = 0;
	static const char *saved_array_regs[] = {
		"x28", "x27", "x26", "x25", "x24",
		"x23", "x22", "x21", "x20", "x19",
	};
	const char *saved_array_reg = NULL;
	int saved_depth = arm64_array_literal_depth;
	bool ok = false;

	if (saved_depth >= 10) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone array literal nesting too deep in %s", fn->name);
		return false;
	}
	saved_array_reg = saved_array_regs[saved_depth];
	arm64_array_literal_depth++;

	for (p = value + 1, start = p; p <= end; p++) {
		int separator = p == end || (*p == ',' && !in_string && depth == 0);
		if (*p == '"' && (p == value + 1 || p[-1] != '\\')) in_string = !in_string;
		if (*p == '[' && !in_string) depth++;
		if (*p == ']' && !in_string && depth > 0) depth--;
		if (!separator) continue;
		if ((size_t)(p - start) >= sizeof(item)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone array literal item too long in %s", fn->name);
			return false;
		}
		memcpy(item, start, (size_t)(p - start));
		item[p - start] = '\0';
		trim_end = item + strlen(item);
		while (trim_end > item && isspace((unsigned char)trim_end[-1])) *--trim_end = '\0';
		memmove(item, item + strspn(item, " \t\r\n"), strlen(item) + 1);
		if (item[0] != '\0') count++;
		start = p + 1;
	}

	if (!arm64_emit_u64_immediate(out, "x0", (uint64_t)(unsigned int)count, err)) return false;
	if (fprintf(out, "    bl s_array_new\n") < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone array literal allocation");
		return false;
	}

	for (p = value + 1, start = p, depth = 0, in_string = 0, item_index = 0; p <= end; p++) {
		int separator = p == end || (*p == ',' && !in_string && depth == 0);
		int element_offset = 16 + item_index * 8;
		if (*p == '"' && (p == value + 1 || p[-1] != '\\')) in_string = !in_string;
		if (*p == '[' && !in_string) depth++;
		if (*p == ']' && !in_string && depth > 0) depth--;
		if (!separator) continue;
		memcpy(item, start, (size_t)(p - start));
		item[p - start] = '\0';
		trim_end = item + strlen(item);
		while (trim_end > item && isspace((unsigned char)trim_end[-1])) *--trim_end = '\0';
		memmove(item, item + strspn(item, " \t\r\n"), strlen(item) + 1);
		if (item[0] != '\0') {
			if (fprintf(out, "    mov %s, x0\n", saved_array_reg) < 0) {
				error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone array literal save");
				goto done;
			}
			if (!arm64_emit_load_value(out, fn, item, "x9", err)) goto done;
			if (fprintf(out, "    mov x0, %s\n", saved_array_reg) < 0) {
				error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone array literal restore");
				goto done;
			}
			if (element_offset <= 4095) {
				if (fprintf(out, "    str x9, [x0, #%d]\n", element_offset) < 0) {
					error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone array literal store");
					goto done;
				}
			} else {
				if (!arm64_emit_u64_immediate(out, "x12", (uint64_t)(unsigned int)element_offset, err)) goto done;
				if (fprintf(out, "    add x12, x0, x12\n    str x9, [x12]\n") < 0) {
					error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone array literal indexed store");
					goto done;
				}
			}
			item_index++;
		}
		start = p + 1;
	}

	if (strcmp(reg, "x0") != 0) {
		if (fprintf(out, "    mov %s, x0\n", reg) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone array literal move");
			goto done;
		}
	}
	ok = true;
done:
	arm64_array_literal_depth = saved_depth;
	return ok;
}

static bool arm64_emit_load_value(FILE *out, const arm64_function *fn, const char *operand, const char *reg, compile_error *err) {
	int offset = 0;
	int global_index = -1;
	if (!operand || !*operand || strcmp(operand, "_") == 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone missing operand");
		return false;
	}
	if (arm64_is_array_literal(operand)) {
		return arm64_emit_array_literal(out, fn, operand, reg, err);
	}
	if (arm64_is_literal(operand)) {
		return arm64_emit_load_literal(out, operand, reg, err);
	}
	if (arm64_is_projection_path(operand)) {
		if (arm64_emit_projection(out, fn, operand, reg, false, "xzr", err)) return true;
	}
	global_index = arm64_global_index(arm64_emitting_module, operand);
	if (global_index >= 0) return arm64_emit_global_load(out, global_index, reg, err);
	if (!arm64_slot_offset(fn, operand, &offset)) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone unknown value %s in %s", operand, fn->name);
		return false;
	}
	return arm64_emit_stack_load(out, reg, offset, err);
}

static bool arm64_emit_store_value(FILE *out, const arm64_function *fn, const char *name, const char *reg, compile_error *err) {
	int offset = 0;
	int global_index = -1;
	if (!arm64_is_variable(name)) return true;
	if (arm64_is_projection_path(name)) {
		if (arm64_emit_projection(out, fn, name, "xzr", true, reg, err)) return true;
	}
	global_index = arm64_global_index(arm64_emitting_module, name);
	if (global_index >= 0) return arm64_emit_global_store(out, global_index, reg, err);
	if (!arm64_slot_offset(fn, name, &offset)) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone unknown destination %s in %s", name, fn->name);
		return false;
	}
	return arm64_emit_stack_store(out, reg, offset, err);
}

static bool arm64_emit_adjust_sp(FILE *out, bool subtract, int bytes, compile_error *err) {
	if (bytes <= 0) return true;
	if (bytes <= 4095) {
		if (fprintf(out, "    %s sp, sp, #%d\n", subtract ? "sub" : "add", bytes) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
			return false;
		}
		return true;
	}
	if (!arm64_emit_u64_immediate(out, "x12", (uint64_t)(unsigned int)bytes, err)) return false;
	if (fprintf(out, "    %s sp, sp, x12\n", subtract ? "sub" : "add") < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
		return false;
	}
	return true;
}

static const char *arm64_runtime_callee(const char *name) {
	const char *tail = strrchr(name, '.');
	if (tail != NULL) name = tail + 1;
	if (strcmp(name, "len") == 0 || strcmp(name, "__string_len") == 0 || strcmp(name, "__vec_len") == 0) return "s_value_len";
	if (strcmp(name, "__index_get") == 0) return "s_index_get";
	if (strcmp(name, "append") == 0 || strcmp(name, "__vec_push") == 0) return "s_array_append";
	if (strcmp(name, "__vec_set") == 0) return "s_index_set";
	return NULL;
}

static const char *arm64_defined_function_name(const arm64_module *module, const char *name) {
	size_t i;
	const char *candidate = NULL;
	char normalized[ARM64_TEXT_CAP];
	arm64_symbol_text(name, normalized, sizeof(normalized));
	for (i = 0; i < module->function_count; i++) {
		if (strcmp(module->functions[i].name, name) == 0) return module->functions[i].name;
	}
	for (i = 0; i < module->function_count; i++) {
		char fn_symbol[ARM64_TEXT_CAP];
		arm64_symbol_text(module->functions[i].name, fn_symbol, sizeof(fn_symbol));
		if (strcmp(fn_symbol, normalized) == 0) return module->functions[i].name;
	}
	{
		const char *base = strrchr(name, '.');
		if (base != NULL && base[1] != '\0') {
			candidate = NULL;
			for (i = 0; i < module->function_count; i++) {
				const char *fn_base = strrchr(module->functions[i].name, '.');
				fn_base = fn_base ? fn_base + 1 : module->functions[i].name;
				if (strcmp(fn_base, base + 1) != 0) continue;
				if (candidate != NULL) return NULL;
				candidate = module->functions[i].name;
			}
			if (candidate != NULL) return candidate;
		}
	}
	return NULL;
}

static int arm64_function_index(const arm64_module *module, const char *name) {
	size_t i;
	for (i = 0; i < module->function_count; i++) {
		if (strcmp(module->functions[i].name, name) == 0) return (int)i;
	}
	return -1;
}

static bool arm64_collect_reachable_functions(const arm64_module *module, bool *reachable, compile_error *err) {
	size_t queue[ARM64_MAX_FUNCS];
	size_t qh = 0;
	size_t qt = 0;
	size_t i;
	const char *main_name = arm64_defined_function_name(module, "main");
	if (!main_name) {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone missing main entry");
		return false;
	}
	memset(reachable, 0, module->function_count * sizeof(bool));
	{
		int main_index = arm64_function_index(module, main_name);
		if (main_index < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone failed resolving main entry");
			return false;
		}
		reachable[main_index] = true;
		queue[qt++] = (size_t)main_index;
	}
	while (qh < qt) {
		size_t fn_index = queue[qh++];
		const arm64_function *fn = &module->functions[fn_index];
		for (i = fn->begin + 1; i < fn->end; i++) {
			const arm64_ir_ins *ins = &module->ir.ins[i];
			const char *defined = NULL;
			int callee = -1;
			if (strcmp(ins->op, "CALL") != 0) continue;
			defined = arm64_defined_function_name(module, ins->operand1);
			if (!defined) continue;
			callee = arm64_function_index(module, defined);
			if (callee < 0 || reachable[callee]) continue;
			reachable[callee] = true;
			queue[qt++] = (size_t)callee;
		}
	}
	return true;
}

static bool arm64_emit_instruction(FILE *out, const arm64_module *module, const arm64_function *fn, const arm64_ir_ins *ins, size_t ins_index, const char *label_prefix, char args[ARM64_MAX_ARGS][ARM64_TEXT_CAP], int *arg_count, compile_error *err) {
	char symbol[ARM64_TEXT_CAP];
	if (strcmp(ins->op, "NOP") == 0 || strcmp(ins->op, "FUNC_BEGIN") == 0 || strcmp(ins->op, "FUNC_END") == 0) return true;
	if (strcmp(ins->op, "PARAM") == 0) return true;
	if (strcmp(ins->op, "LABEL") == 0) {
		arm64_symbol_text(ins->result, symbol, sizeof(symbol));
		if (fprintf(out, ".L_%s_%s:\n", label_prefix, symbol) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone label");
			return false;
		}
		return true;
	}
	if (strcmp(ins->op, "JUMP") == 0) {
		arm64_symbol_text(ins->result, symbol, sizeof(symbol));
		if (fprintf(out, "    b .L_%s_%s\n", label_prefix, symbol) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone jump");
			return false;
		}
		return true;
	}
	if (strcmp(ins->op, "JUMP_IF_FALSE") == 0) {
		if (!arm64_emit_load_value(out, fn, ins->operand1, "x9", err)) return false;
		arm64_symbol_text(ins->result, symbol, sizeof(symbol));
		if (fprintf(out, "    cmp x9, #0\n    b.ne .L_%s_jf_cont_%zu\n    b .L_%s_%s\n.L_%s_jf_cont_%zu:\n", label_prefix, ins_index, label_prefix, symbol, label_prefix, ins_index) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone conditional jump");
			return false;
		}
		return true;
	}
	if (strcmp(ins->op, "RET") == 0) {
		if (!arm64_emit_load_value(out, fn, ins->result, "x0", err)) return false;
		if (fprintf(out, "    b .L_%s_ret\n", label_prefix) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone return");
			return false;
		}
		return true;
	}
	if (strcmp(ins->op, "ARG") == 0) {
		if (*arg_count >= ARM64_MAX_ARGS) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone too many pending call args");
			return false;
		}
		arm64_copy_text(args[*arg_count], ARM64_TEXT_CAP, ins->result);
		(*arg_count)++;
		return true;
	}
	if (strcmp(ins->op, "CALL") == 0) {
		const char *runtime = NULL;
		const char *defined = NULL;
		char callee_symbol[ARM64_TEXT_CAP];
		char receiver_path[ARM64_TEXT_CAP];
		int expected = atoi(ins->operand2);
		int first_arg = 0;
		int stack_arg_count = 0;
		int args_scratch_base = 0;
		int i;
		if (expected > *arg_count) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone CALL arg mismatch for %s: expected %d got %d", ins->operand1, expected, *arg_count);
			return false;
		}
		first_arg = *arg_count - expected;
		if (strcmp(ins->operand1, "__vec_len") == 0 && expected == 1) {
			if (!arm64_decode_path_literal(args[first_arg], receiver_path, sizeof(receiver_path), err)) {
				error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone __vec_len expects receiver path literal");
				return false;
			}
			if (!arm64_emit_load_value(out, fn, receiver_path, "x0", err)) return false;
			if (fprintf(out, "    bl s_value_len\n") < 0) goto write_error;
			*arg_count = first_arg;
			return arm64_emit_store_value(out, fn, ins->result, "x0", err);
		}
		if (strcmp(ins->operand1, "__vec_set") == 0 && expected == 3) {
			if (!arm64_decode_path_literal(args[first_arg], receiver_path, sizeof(receiver_path), err)) {
				error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone __vec_set expects receiver path literal");
				return false;
			}
			if (!arm64_emit_load_value(out, fn, receiver_path, "x9", err)) return false;
			if (!arm64_emit_stack_store(out, "x9", args_scratch_base + 0, err)) return false;
			if (!arm64_emit_load_value(out, fn, args[first_arg + 1], "x9", err)) return false;
			if (!arm64_emit_stack_store(out, "x9", args_scratch_base + 8, err)) return false;
			if (!arm64_emit_load_value(out, fn, args[first_arg + 2], "x9", err)) return false;
			if (!arm64_emit_stack_store(out, "x9", args_scratch_base + 16, err)) return false;
			if (!arm64_emit_stack_load(out, "x0", args_scratch_base + 0, err)) return false;
			if (!arm64_emit_stack_load(out, "x1", args_scratch_base + 8, err)) return false;
			if (!arm64_emit_stack_load(out, "x2", args_scratch_base + 16, err)) return false;
			if (fprintf(out, "    bl s_index_set\n    mov x9, #1\n") < 0) goto write_error;
			*arg_count = first_arg;
			return arm64_emit_store_value(out, fn, ins->result, "x9", err);
		}
		if (strcmp(ins->operand1, "__vec_push") == 0 && expected == 2) {
			if (!arm64_decode_path_literal(args[first_arg], receiver_path, sizeof(receiver_path), err)) {
				error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone __vec_push expects receiver path literal");
				return false;
			}
			if (!arm64_emit_load_value(out, fn, receiver_path, "x9", err)) return false;
			if (!arm64_emit_stack_store(out, "x9", args_scratch_base + 0, err)) return false;
			if (!arm64_emit_load_value(out, fn, args[first_arg + 1], "x9", err)) return false;
			if (!arm64_emit_stack_store(out, "x9", args_scratch_base + 8, err)) return false;
			if (!arm64_emit_stack_load(out, "x0", args_scratch_base + 0, err)) return false;
			if (!arm64_emit_stack_load(out, "x1", args_scratch_base + 8, err)) return false;
			if (fprintf(out, "    bl s_array_append\n") < 0) goto write_error;
			if (!arm64_emit_store_value(out, fn, receiver_path, "x0", err)) return false;
			*arg_count = first_arg;
			return arm64_emit_store_value(out, fn, ins->result, "x0", err);
		}
		if (expected > 8) { stack_arg_count = expected - 8; }
		for (i = 0; i < expected; i++) {
			if (!arm64_emit_load_value(out, fn, args[first_arg + i], "x9", err)) return false;
			if (!arm64_emit_stack_store(out, "x9", args_scratch_base + (i * 8), err)) return false;
		}
		for (i = 0; i < expected && i < 8; i++) {
			char reg[8];
			snprintf(reg, sizeof(reg), "x%d", i);
			if (!arm64_emit_stack_load(out, reg, args_scratch_base + (i * 8), err)) return false;
		}
		if (expected > 8) {
			for (i = 0; i < stack_arg_count; i++) {
				if (!arm64_emit_stack_load(out, "x9", args_scratch_base + ((8 + i) * 8), err)) return false;
				if (!arm64_emit_stack_store(out, "x9", i * 8, err)) return false;
			}
		}
		defined = arm64_defined_function_name(module, ins->operand1);
		if (!defined) runtime = arm64_runtime_callee(ins->operand1);
		if (runtime) {
			if (fprintf(out, "    bl %s\n", runtime) < 0) {
				error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone call");
				return false;
			}
		} else {
			arm64_symbol_text(defined ? defined : ins->operand1, callee_symbol, sizeof(callee_symbol));
			if (fprintf(out, "    bl s_fn_%s\n", callee_symbol) < 0) {
				error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone call");
				return false;
			}
		}
		*arg_count = first_arg;
		return arm64_emit_store_value(out, fn, ins->result, "x0", err);
	}
	if (strcmp(ins->op, "ARRAY_NEW") == 0) {
		if (!arm64_emit_load_value(out, fn, ins->operand2, "x0", err)) return false;
		if (fprintf(out, "    bl s_array_new\n") < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone call");
			return false;
		}
		return arm64_emit_store_value(out, fn, ins->result, "x0", err);
	}
	if (strcmp(ins->op, "INDEX_SET") == 0) {
		if (!arm64_emit_load_value(out, fn, ins->result, "x9", err)) return false;
		if (!arm64_emit_stack_store(out, "x9", 0, err)) return false;
		if (!arm64_emit_load_value(out, fn, ins->operand1, "x9", err)) return false;
		if (!arm64_emit_stack_store(out, "x9", 8, err)) return false;
		if (!arm64_emit_load_value(out, fn, ins->operand2, "x9", err)) return false;
		if (!arm64_emit_stack_store(out, "x9", 16, err)) return false;
		if (!arm64_emit_stack_load(out, "x0", 0, err)) return false;
		if (!arm64_emit_stack_load(out, "x1", 8, err)) return false;
		if (!arm64_emit_stack_load(out, "x2", 16, err)) return false;
		if (fprintf(out, "    bl s_index_set\n") < 0) goto write_error;
		return true;
	}
	if (strcmp(ins->op, "UNIT") == 0) {
		if (fprintf(out, "    mov x9, #1\n") < 0) goto write_error;
		return arm64_emit_store_value(out, fn, ins->result, "x9", err);
	}
	if (strcmp(ins->op, "TRAP") == 0) {
		if (fprintf(out, "    mov x0, #101\n    mov x8, #93\n    svc #0\n    brk #0\n") < 0) goto write_error;
		return true;
	}
	if (strcmp(ins->op, "MOV") == 0) {
		if (!arm64_emit_load_value(out, fn, ins->operand1, "x9", err)) return false;
		return arm64_emit_store_value(out, fn, ins->result, "x9", err);
	}
	if (!arm64_emit_load_value(out, fn, ins->operand1, "x9", err)) return false;
	if (!arm64_emit_stack_store(out, "x9", 0, err)) return false;
	if (!arm64_emit_load_value(out, fn, ins->operand2, "x10", err)) return false;
	if (!arm64_emit_stack_store(out, "x10", 8, err)) return false;
	if (!arm64_emit_stack_load(out, "x9", 0, err)) return false;
	if (!arm64_emit_stack_load(out, "x10", 8, err)) return false;
	if (strcmp(ins->op, "ADD") == 0) {
		if (fprintf(out, "    mov x0, x9\n    mov x1, x10\n    bl s_value_add\n    mov x9, x0\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "SUB") == 0) {
		if (fprintf(out, "    sub x9, x9, x10\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "MUL") == 0) {
		if (fprintf(out, "    mul x9, x9, x10\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "DIV") == 0) {
		if (fprintf(out, "    cmp x10, #0\n    b.ne .L_%s_div_ok_%zu\n    mov x0, #86\n    mov x8, #93\n    svc #0\n.L_%s_div_ok_%zu:\n    sdiv x9, x9, x10\n", label_prefix, ins_index, label_prefix, ins_index) < 0) goto write_error;
	} else if (strcmp(ins->op, "MOD") == 0) {
		if (fprintf(out, "    cmp x10, #0\n    b.ne .L_%s_mod_ok_%zu\n    mov x0, #86\n    mov x8, #93\n    svc #0\n.L_%s_mod_ok_%zu:\n    sdiv x11, x9, x10\n    msub x9, x11, x10, x9\n", label_prefix, ins_index, label_prefix, ins_index) < 0) goto write_error;
	} else if (strcmp(ins->op, "CMP_EQ") == 0) {
		if (fprintf(out, "    mov x0, x9\n    mov x1, x10\n    bl s_cmp\n    cmp x0, #0\n    cset x9, eq\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "CMP_NE") == 0) {
		if (fprintf(out, "    mov x0, x9\n    mov x1, x10\n    bl s_cmp\n    cmp x0, #0\n    cset x9, ne\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "CMP_LT") == 0) {
		if (fprintf(out, "    mov x0, x9\n    mov x1, x10\n    bl s_cmp\n    cmp x0, #0\n    cset x9, lt\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "CMP_LE") == 0) {
		if (fprintf(out, "    mov x0, x9\n    mov x1, x10\n    bl s_cmp\n    cmp x0, #0\n    cset x9, le\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "CMP_GT") == 0) {
		if (fprintf(out, "    mov x0, x9\n    mov x1, x10\n    bl s_cmp\n    cmp x0, #0\n    cset x9, gt\n") < 0) goto write_error;
	} else if (strcmp(ins->op, "CMP_GE") == 0) {
		if (fprintf(out, "    mov x0, x9\n    mov x1, x10\n    bl s_cmp\n    cmp x0, #0\n    cset x9, ge\n") < 0) goto write_error;
	} else {
		error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone unsupported IR op: %s", ins->op);
		return false;
	}
	return arm64_emit_store_value(out, fn, ins->result, "x9", err);
write_error:
	error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
	return false;
}

static bool arm64_emit_runtime_helpers(FILE *out, compile_error *err) {
	if (fprintf(out,
		".data\n"
		".balign 8\n"
		".global s_heap_storage_begin\n"
		"s_heap_storage_begin:\n"
		"    .xword 0\n"
		".global s_heap_storage_end\n"
		"s_heap_storage_end:\n"
		"    .xword 0\n"
		".global s_heap_cursor\n"
		"s_heap_cursor:\n"
		"    .xword 0\n"
		".global s_alloc_total_calls\n"
		"s_alloc_total_calls:\n"
		"    .xword 0\n"
		".global s_alloc_total_bytes\n"
		"s_alloc_total_bytes:\n"
		"    .xword 0\n"
		".global s_alloc_peak_used\n"
		"s_alloc_peak_used:\n"
		"    .xword 0\n"
		".global s_alloc_max_request\n"
		"s_alloc_max_request:\n"
		"    .xword 0\n"
		".global s_alloc_failures\n"
		"s_alloc_failures:\n"
		"    .xword 0\n"
		".global s_alloc_last_request\n"
		"s_alloc_last_request:\n"
		"    .xword 0\n"
		".global s_alloc_last_cursor\n"
		"s_alloc_last_cursor:\n"
		"    .xword 0\n"
		".global s_alloc_last_capacity\n"
		"s_alloc_last_capacity:\n"
		"    .xword 0\n"
		".global s_projection_store_tmp\n"
		"s_projection_store_tmp:\n"
		"    .xword 0\n"
		".text\n"
		".global s_alloc\n"
		".type s_alloc, %%function\n"
		"s_alloc:\n"
		"    add x11, x0, #15\n"
		"    and x11, x11, #0xfffffffffffffff0\n"
		"    adrp x16, s_alloc_total_calls\n"
		"    add x16, x16, :lo12:s_alloc_total_calls\n"
		"    ldr x17, [x16]\n"
		"    add x17, x17, #1\n"
		"    str x17, [x16]\n"
		"    adrp x16, s_alloc_max_request\n"
		"    add x16, x16, :lo12:s_alloc_max_request\n"
		"    ldr x17, [x16]\n"
		"    cmp x11, x17\n"
		"    b.ls 0f\n"
		"    str x11, [x16]\n"
		"0:\n"
		"    cbnz x11, 1f\n"
		"    adrp x9, s_heap_cursor\n"
		"    add x9, x9, :lo12:s_heap_cursor\n"
		"    ldr x0, [x9]\n"
		"    ret\n"
		"1:\n"
		"    adrp x9, s_heap_cursor\n"
		"    add x9, x9, :lo12:s_heap_cursor\n"
		"    adrp x14, s_heap_storage_begin\n"
		"    add x14, x14, :lo12:s_heap_storage_begin\n"
		"    adrp x15, s_heap_storage_end\n"
		"    add x15, x15, :lo12:s_heap_storage_end\n"
		"    ldr x10, [x9]\n"
		"    cbnz x10, 2f\n"
		"    mov x0, xzr\n"
		"    mov x1, #0\n"
		"    movk x1, #0x10, lsl #32\n"
		"    mov x2, #3\n"
		"    mov x3, #0x4022\n"
		"    mov x4, #-1\n"
		"    mov x5, xzr\n"
		"    mov x8, #222\n"
		"    svc #0\n"
		"    mov x17, #-4095\n"
		"    cmp x0, x17\n"
		"    b.hs 9f\n"
		"    str x0, [x14]\n"
		"    mov x17, #0\n"
		"    movk x17, #0x10, lsl #32\n"
		"    add x17, x0, x17\n"
		"    str x17, [x15]\n"
		"    str x0, [x9]\n"
		"    mov x10, x0\n"
		"2:\n"
		"    adds x12, x10, x11\n"
		"    b.hs 9f\n"
		"    ldr x13, [x15]\n"
		"    cmp x12, x13\n"
		"    b.hi 9f\n"
		"4:\n"
		"    str x12, [x9]\n"
		"    adrp x16, s_alloc_total_bytes\n"
		"    add x16, x16, :lo12:s_alloc_total_bytes\n"
		"    ldr x17, [x16]\n"
		"    add x17, x17, x11\n"
		"    str x17, [x16]\n"
		"    ldr x17, [x14]\n"
		"    sub x17, x12, x17\n"
		"    adrp x16, s_alloc_peak_used\n"
		"    add x16, x16, :lo12:s_alloc_peak_used\n"
		"    ldr x13, [x16]\n"
		"    cmp x17, x13\n"
		"    b.ls 5f\n"
		"    str x17, [x16]\n"
		"5:\n"
		"    mov x0, x10\n"
		"    ret\n"
		"9:\n"
		"    adrp x16, s_alloc_failures\n"
		"    add x16, x16, :lo12:s_alloc_failures\n"
		"    ldr x17, [x16]\n"
		"    add x17, x17, #1\n"
		"    str x17, [x16]\n"
		"    adrp x16, s_alloc_last_request\n"
		"    add x16, x16, :lo12:s_alloc_last_request\n"
		"    str x11, [x16]\n"
		"    adrp x16, s_alloc_last_cursor\n"
		"    add x16, x16, :lo12:s_alloc_last_cursor\n"
		"    str x10, [x16]\n"
		"    ldr x12, [x14]\n"
		"    ldr x13, [x15]\n"
		"    cmp x13, x12\n"
		"    b.lo 10f\n"
		"    sub x12, x13, x12\n"
		"    b 11f\n"
		"10:\n"
		"    mov x12, xzr\n"
		"11:\n"
		"    adrp x16, s_alloc_last_capacity\n"
		"    add x16, x16, :lo12:s_alloc_last_capacity\n"
		"    str x12, [x16]\n"
		"    mov x0, xzr\n"
		"    ret\n"
		".size s_alloc, .-s_alloc\n"
		".global s_value_len\n"
		".type s_value_len, %%function\n"
		"s_value_len:\n"
		"    cbz x0, 1f\n"
		"    mov x2, #0xffff\n"
		"    cmp x0, x2\n"
		"    b.ls 1f\n"
		"    and x2, x0, #7\n"
		"    cbnz x2, 1f\n"
		"    ldr x1, [x0, #8]\n"
		"    mov x0, x1\n"
		"    ret\n"
		"1:\n"
		"    mov x0, #0\n"
		"    ret\n"
		".size s_value_len, .-s_value_len\n"
		".global s_array_new\n"
		".type s_array_new, %%function\n"
		"s_array_new:\n"
		"    stp x19, x20, [sp, #-16]!\n"
		"    stp x30, xzr, [sp, #-16]!\n"
		"    mov x19, x0\n"
		"    cmp x19, #0\n"
		"    b.lt 3f\n"
		"    mov x20, x19\n"
		"    cmp x20, #1\n"
		"    b.ge 2f\n"
		"    mov x20, #1\n"
		"2:\n"
		"    mov x9, #24\n"
		"    add x0, x9, x20, lsl #3\n"
		"    bl s_alloc\n"
		"    cbz x0, 3f\n"
		"    str x20, [x0]\n"
		"    add x0, x0, #8\n"
		"    mov x10, #4\n"
		"    str x10, [x0]\n"
		"    str x19, [x0, #8]\n"
		"    mov x11, #0\n"
		"4:\n"
		"    cmp x11, x19\n"
		"    b.ge 5f\n"
		"    str xzr, [x0, #16]\n"
		"    add x0, x0, #8\n"
		"    add x11, x11, #1\n"
		"    b 4b\n"
		"5:\n"
		"    sub x0, x0, x19, lsl #3\n"
		"    ldp x30, xzr, [sp], #16\n"
		"    ldp x19, x20, [sp], #16\n"
		"    ret\n"
		"3:\n"
		"    mov x0, xzr\n"
		"    ldp x30, xzr, [sp], #16\n"
		"    ldp x19, x20, [sp], #16\n"
		"    ret\n"
		".size s_array_new, .-s_array_new\n"
		".global s_index_get\n"
		".type s_index_get, %%function\n"
		"s_index_get:\n"
		"    cbz x0, 6f\n"
		"    mov x3, #0xffff\n"
		"    cmp x0, x3\n"
		"    b.ls 6f\n"
		"    and x3, x0, #7\n"
		"    cbnz x3, 6f\n"
		"    ldr x9, [x0]\n"
		"    cmp x9, #4\n"
		"    b.ne 6f\n"
		"    cmp x1, #0\n"
		"    b.lt 6f\n"
		"    ldr x9, [x0, #8]\n"
		"    cmp x1, x9\n"
		"    b.hs 6f\n"
		"    add x10, x0, #16\n"
		"    ldr x0, [x10, x1, lsl #3]\n"
		"    ret\n"
		"6:\n"
		"    mov x0, #0\n"
		"    ret\n"
		".size s_index_get, .-s_index_get\n"
		".global s_index_set\n"
		".type s_index_set, %%function\n"
		"s_index_set:\n"
		"    cbz x0, 7f\n"
		"    mov x3, #0xffff\n"
		"    cmp x0, x3\n"
		"    b.ls 7f\n"
		"    and x3, x0, #7\n"
		"    cbnz x3, 7f\n"
		"    ldr x9, [x0]\n"
		"    cmp x9, #4\n"
		"    b.ne 7f\n"
		"    cmp x1, #0\n"
		"    b.lt 7f\n"
		"    ldr x9, [x0, #8]\n"
		"    cmp x1, x9\n"
		"    b.hs 7f\n"
		"    add x10, x0, #16\n"
		"    str x2, [x10, x1, lsl #3]\n"
		"    mov x0, x2\n"
		"    ret\n"
		"7:\n"
		"    mov x0, #0\n"
		"    ret\n"
		".size s_index_set, .-s_index_set\n"
		".global s_array_append\n"
		".type s_array_append, %%function\n"
		"s_array_append:\n"
		"    stp x19, x20, [sp, #-16]!\n"
		"    stp x21, x22, [sp, #-16]!\n"
		"    stp x30, xzr, [sp, #-16]!\n"
		"    mov x19, x0\n"
		"    mov x20, x1\n"
		"    mov x21, #0\n"
		"    mov x22, #1\n"
		"    cbz x19, 14f\n"
		"    mov x9, #0xffff\n"
		"    cmp x19, x9\n"
		"    b.ls 11f\n"
		"    and x9, x19, #7\n"
		"    cbnz x9, 11f\n"
		"    ldr x9, [x19]\n"
		"    cmp x9, #4\n"
		"    b.ne 11f\n"
		"    ldr x21, [x19, #8]\n"
		"    ldr x22, [x19, #-8]\n"
		"    cmp x21, x22\n"
		"    b.lt 12f\n"
		"8:\n"
		"    add x9, x21, #1\n"
		"    mov x22, x9\n"
		"    cbz x19, 14f\n"
		"    ldr x10, [x19, #-8]\n"
		"    lsl x10, x10, #1\n"
		"    cmp x10, x22\n"
		"    csel x22, x10, x22, gt\n"
		"14:\n"
		"    mov x0, #24\n"
		"    add x0, x0, x22, lsl #3\n"
		"    bl s_alloc\n"
		"    cbz x0, 10f\n"
		"    str x22, [x0]\n"
		"    add x0, x0, #8\n"
		"    mov x9, #4\n"
		"    str x9, [x0]\n"
		"    str x21, [x0, #8]\n"
		"    mov x9, #0\n"
		"9:\n"
		"    cmp x9, x21\n"
		"    b.ge 13f\n"
		"    add x10, x19, #16\n"
		"    ldr x11, [x10, x9, lsl #3]\n"
		"    add x12, x0, #16\n"
		"    str x11, [x12, x9, lsl #3]\n"
		"    add x9, x9, #1\n"
		"    b 9b\n"
		"13:\n"
		"    add x10, x0, #16\n"
		"    str x20, [x10, x21, lsl #3]\n"
		"    add x21, x21, #1\n"
		"    str x21, [x0, #8]\n"
		"    b 10f\n"
		"12:\n"
		"    add x10, x0, #16\n"
		"    str x20, [x10, x21, lsl #3]\n"
		"    add x21, x21, #1\n"
		"    str x21, [x19, #8]\n"
		"    mov x0, x19\n"
		"10:\n"
		"    ldp x30, xzr, [sp], #16\n"
		"    ldp x21, x22, [sp], #16\n"
		"    ldp x19, x20, [sp], #16\n"
		"    ret\n"
		"11:\n"
		"    mov x0, xzr\n"
		"    b 10b\n"
		".size s_array_append, .-s_array_append\n") < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone runtime helpers");
		return false;
	}
	return true;
}

static bool arm64_emit_global_storage(FILE *out, const arm64_module *module, compile_error *err) {
	size_t i = 0;
	if (!module || module->global_count == 0) return true;
	if (fprintf(out, ".bss\n.balign 8\n") < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone global section");
		return false;
	}
	for (i = 0; i < module->global_count; i++) {
		if (fprintf(out, ".Ls_global_%zu:\n    .xword 0\n", i) < 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone global slot");
			return false;
		}
	}
	if (fprintf(out, ".text\n") < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed restoring arm64 standalone text section");
		return false;
	}
	return true;
}

static bool arm64_emit_assembly(FILE *out, const arm64_module *module, compile_error *err) {
	size_t i;
	bool reachable[ARM64_MAX_FUNCS];
	if (fprintf(out,
		".pushsection .rodata\n"
		".global s_literal_rodata_begin\n"
		"s_literal_rodata_begin:\n"
		"    .byte 0\n"
		".popsection\n"
		".text\n") < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed writing arm64 standalone assembly");
		return false;
	}
	if (!arm64_collect_reachable_functions(module, reachable, err)) return false;
	if (!arm64_emit_global_storage(out, module, err)) return false;
	arm64_emitting_module = module;
	if (fprintf(out, ".global _start\n.type _start, %%function\n_start:\n") < 0) return false;
	if (fprintf(out,
		"    mov x9, sp\n"
		"    ldr x10, [x9]\n"
		"    adrp x11, s_host_argc\n"
		"    add x11, x11, :lo12:s_host_argc\n"
		"    str x10, [x11]\n"
		"    add x12, x9, #8\n"
		"    adrp x11, s_host_argv\n"
		"    add x11, x11, :lo12:s_host_argv\n"
		"    str x12, [x11]\n"
		"    add x13, x12, x10, lsl #3\n"
		"    add x13, x13, #8\n"
		"    adrp x11, s_host_envp\n"
		"    add x11, x11, :lo12:s_host_envp\n"
		"    str x13, [x11]\n"
		"    bl s_runtime_init\n"
		"    bl s_fn_main\n"
		"    mov x19, x0\n"
		"    bl s_alloc_trace_report\n"
		"    mov x0, x19\n"
		"    mov x8, #93\n"
		"    svc #0\n") < 0) return false;
	if (fprintf(out, ".L_divzero:\n    mov x0, #86\n    mov x8, #93\n    svc #0\n") < 0) return false;
	if (!arm64_emit_runtime_helpers(out, err)) return false;
	for (i = 0; i < module->function_count; i++) {
		size_t j;
		int param_index = 0;
		char label_prefix[ARM64_TEXT_CAP];
		char fn_symbol[ARM64_TEXT_CAP];
		char pending_args[ARM64_MAX_ARGS][ARM64_TEXT_CAP];
		int pending_arg_count = 0;
		const arm64_function *fn = &module->functions[i];
		if (!reachable[i]) continue;
		arm64_symbol_text(fn->name, fn_symbol, sizeof(fn_symbol));
		if (strlen(fn_symbol) + 5 >= sizeof(label_prefix)) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone function symbol is too long: %s", fn->name);
			return false;
		}
		memcpy(label_prefix, "s_fn_", 5);
		strcpy(label_prefix + 5, fn_symbol);
		if (fprintf(out, ".global s_fn_%s\n.type s_fn_%s, %%function\ns_fn_%s:\n", fn_symbol, fn_symbol, fn_symbol) < 0) return false;
		if (fprintf(out, "    stp x29, x30, [sp, #-16]!\n    mov x29, sp\n") < 0) return false;
		if (!arm64_emit_adjust_sp(out, true, fn->frame_size, err)) return false;
		for (j = fn->begin + 1; j < fn->end; j++) {
			const arm64_ir_ins *ins = &module->ir.ins[j];
			if (strcmp(ins->op, "PARAM") == 0) {
				int offset = 0;
				if (!arm64_slot_offset(fn, ins->result, &offset)) {
					error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone unknown PARAM slot %s in %s", ins->result, fn->name);
					return false;
				}
				if (param_index < 8) {
					char reg[4];
					reg[0] = 'x';
					reg[1] = (char)('0' + param_index);
					reg[2] = '\0';
					if (!arm64_emit_stack_store(out, reg, offset, err)) return false;
				} else {
					int stack_offset = 16 + (param_index - 8) * 8;
					if (fprintf(out, "    ldr x9, [x29, #%d]\n", stack_offset) < 0) return false;
					if (!arm64_emit_stack_store(out, "x9", offset, err)) return false;
				}
				param_index++;
				continue;
			}
			if (!arm64_emit_instruction(out, module, fn, ins, j, label_prefix, pending_args, &pending_arg_count, err)) return false;
		}
		if (pending_arg_count != 0) {
			error_set(err, ERR_SEMANTIC, 0, 0, "arm64 standalone dangling ARG records in %s", fn->name);
			return false;
		}
		if (fprintf(out, ".L_%s_ret:\n", label_prefix) < 0) return false;
		if (!arm64_emit_adjust_sp(out, false, fn->frame_size, err)) return false;
		if (fprintf(out, "    ldp x29, x30, [sp], #16\n    ret\n") < 0) return false;
	}
	if (fprintf(out,
		".pushsection .rodata\n"
		".global s_literal_rodata_end\n"
		"s_literal_rodata_end:\n"
		"    .byte 0\n"
		".popsection\n") < 0) return false;
	if (fprintf(out, ".section .note.GNU-stack,\"\",@progbits\n") < 0) return false;
	return true;
}

static bool arm64_run_tool(char *const argv[], compile_error *err) {
	pid_t pid;
	int status;
	pid = fork();
	if (pid < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed to launch standalone tool: %s", strerror(errno));
		return false;
	}
	if (pid == 0) {
		execvp(argv[0], argv);
		fprintf(stderr, "failed to execute %s: %s\n", argv[0], strerror(errno));
		_exit(127);
	}
	if (waitpid(pid, &status, 0) < 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed waiting for standalone tool: %s", strerror(errno));
		return false;
	}
	if (!WIFEXITED(status) || WEXITSTATUS(status) != 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "standalone tool failed: %s", argv[0]);
		return false;
	}
	arm64_emitting_module = NULL;
	return true;
}

bool emit_standalone_arm64_assembly_from_ir_file(const char *input_ir_path, const char *output_assembly_path, compile_error *err) {
	arm64_module *module = NULL;
	FILE *out = NULL;
	error_clear(err);
	if (!input_ir_path || !output_assembly_path) {
		error_set(err, ERR_SEMANTIC, 0, 0, "invalid arm64 standalone assembly backend input");
		return false;
	}
	module = (arm64_module *)calloc(1, sizeof(*module));
	if (!module) {
		error_set(err, ERR_OUT_OF_MEMORY, 0, 0, "out of memory");
		return false;
	}
	if (!arm64_load_ir(input_ir_path, &module->ir, err) || !arm64_analyze_module(module, err)) {
		free(module);
		return false;
	}
	out = fopen(output_assembly_path, "wb");
	if (!out) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed to create arm64 standalone assembly output");
		free(module);
		return false;
	}
	if (!arm64_emit_assembly(out, module, err)) {
		fclose(out);
		free(module);
		return false;
	}
	if (fclose(out) != 0) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed to close arm64 standalone assembly output");
		free(module);
		return false;
	}
	free(module);
	return true;
}

bool emit_standalone_arm64_object_from_ir_file(const char *input_ir_path, const char *output_object_path, compile_error *err) {
	char temp_dir[] = "/tmp/s_standalone_arm64_obj-XXXXXX";
	char asm_path[256];
	const char *assembler = getenv("S_BOOTSTRAP_AS");
	char *as_program[] = {(char *)(assembler && *assembler ? assembler : "as"), "-o", (char *)output_object_path, asm_path, NULL};
	if (!mkdtemp(temp_dir)) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed to create arm64 standalone object temporary directory: %s", strerror(errno));
		return false;
	}
	snprintf(asm_path, sizeof(asm_path), "%s/program.s", temp_dir);
	if (!emit_standalone_arm64_assembly_from_ir_file(input_ir_path, asm_path, err)) {
		unlink(asm_path);
		rmdir(temp_dir);
		return false;
	}
	if (!arm64_run_tool(as_program, err)) {
		unlink(asm_path);
		rmdir(temp_dir);
		return false;
	}
	unlink(asm_path);
	rmdir(temp_dir);
	return true;
}

bool emit_standalone_arm64_from_ir_file(const char *input_ir_path, const char *output_binary_path, compile_error *err) {
	char temp_dir[] = "/tmp/s_standalone_arm64-XXXXXX";
	char asm_path[256];
	char obj_path[256];
	char runtime_obj_path[256];
	char runtime_source[1024];
	const char *root = getenv("S_SOURCE_ROOT");
	const char *assembler = getenv("S_BOOTSTRAP_AS");
	const char *linker = getenv("S_BOOTSTRAP_LD");
	const char *cc = getenv("S_BOOTSTRAP_CC");
	char *as_program[] = {(char *)(assembler && *assembler ? assembler : "as"), "-o", obj_path, asm_path, NULL};
	char *cc_runtime[] = {
		(char *)(cc && *cc ? cc : "cc"),
		"-std=c11",
		"-O2",
		"-fno-stack-protector",
		"-fno-builtin",
		"-ffreestanding",
		"-fno-pic",
		"-c",
		"-o", runtime_obj_path,
		runtime_source,
		NULL
	};
	char *ld_program[] = {(char *)(linker && *linker ? linker : "ld"), "-static", "-nostdlib", "-e", "_start", "-o", (char *)output_binary_path, runtime_obj_path, obj_path, NULL};
	if (!mkdtemp(temp_dir)) {
		error_set(err, ERR_SEMANTIC, 0, 0, "failed to create arm64 standalone temporary directory: %s", strerror(errno));
		return false;
	}
	if (!root || !*root) root = ".";
	snprintf(asm_path, sizeof(asm_path), "%s/program.s", temp_dir);
	snprintf(obj_path, sizeof(obj_path), "%s/program.o", temp_dir);
	snprintf(runtime_obj_path, sizeof(runtime_obj_path), "%s/runtime.o", temp_dir);
	snprintf(runtime_source, sizeof(runtime_source), "%s/src/runtime/selfhost_linux_arm64_runtime.c", root);
	if (!emit_standalone_arm64_assembly_from_ir_file(input_ir_path, asm_path, err)) {
		unlink(asm_path);
		unlink(obj_path);
		unlink(runtime_obj_path);
		rmdir(temp_dir);
		return false;
	}
	if (!arm64_run_tool(cc_runtime, err) || !arm64_run_tool(as_program, err) || !arm64_run_tool(ld_program, err)) {
		unlink(asm_path);
		unlink(obj_path);
		unlink(runtime_obj_path);
		rmdir(temp_dir);
		return false;
	}
	unlink(asm_path);
	unlink(obj_path);
	unlink(runtime_obj_path);
	rmdir(temp_dir);
	return true;
}
