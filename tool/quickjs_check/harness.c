#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "quickjs.h"
// The android-js-runtimes 0.3.6 header, used for the old engine, maps printf to the Android log.
#undef printf

static char *read_file(const char *path, size_t *len) {
    FILE *f = fopen(path, "rb");
    if (!f) { perror(path); exit(2); }
    fseek(f, 0, SEEK_END);
    *len = (size_t)ftell(f);
    fseek(f, 0, SEEK_SET);
    char *buf = malloc(*len + 1);
    fread(buf, 1, *len, f);
    buf[*len] = 0;
    fclose(f);
    return buf;
}

static void print_exception(JSContext *ctx, const char *label, const char *path) {
    JSValue ex = JS_GetException(ctx);
    const char *s = JS_ToCString(ctx, ex);
    printf("%s %s: %s\n", label, path, s ? s : "(no message)");
    if (s) JS_FreeCString(ctx, s);
    JS_FreeValue(ctx, ex);
}

static int run_corpus(const char *path) {
    size_t len;
    char *buf = read_file(path, &len);
    int total = 0, failed = 0, shown = 0;
    for (char *line = strtok(buf, "\n"); line; line = strtok(NULL, "\n")) {
        size_t n = strlen(line);
        if (n && line[n - 1] == '\r') line[--n] = 0;
        if (!n) continue;
        JSRuntime *rt = JS_NewRuntime();
        JSContext *ctx = JS_NewContext(rt);
        JSValue v = JS_Eval(ctx, line, n, "corpus.js", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_COMPILE_ONLY);
        total++;
        if (JS_IsException(v)) {
            failed++;
            if (shown++ < 3) print_exception(ctx, "  compile error", path);
        } else {
            JS_FreeValue(ctx, v);
        }
        JS_FreeContext(ctx);
        JS_FreeRuntime(rt);
    }
    printf("corpus %s: %d scripts, %d fail to compile\n", path, total, failed);
    free(buf);
    return 0;
}

static int run_compile(const char *path) {
    size_t len;
    char *buf = read_file(path, &len);
    JSRuntime *rt = JS_NewRuntime();
    JSContext *ctx = JS_NewContext(rt);
    JSValue v = JS_Eval(ctx, buf, len, path, JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_COMPILE_ONLY);
    if (JS_IsException(v)) {
        print_exception(ctx, "compile", path);
    } else {
        printf("compile %s: ok (%zu bytes)\n", path, len);
        JS_FreeValue(ctx, v);
    }
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    free(buf);
    return 0;
}

static int run_script(const char *path) {
    size_t len;
    char *buf = read_file(path, &len);
    JSRuntime *rt = JS_NewRuntime();
    JSContext *ctx = JS_NewContext(rt);
    JSValue v = JS_Eval(ctx, buf, len, path, JS_EVAL_TYPE_GLOBAL);
    if (JS_IsException(v)) {
        print_exception(ctx, "script", path);
    } else {
        JS_FreeValue(ctx, v);
        JSContext *job_ctx;
        while (JS_ExecutePendingJob(rt, &job_ctx) > 0) {}
        JSValue global = JS_GetGlobalObject(ctx);
        JSValue result = JS_GetPropertyStr(ctx, global, "result");
        const char *s = JS_ToCString(ctx, result);
        printf("script %s: result = %s\n", path, s ? s : "(null)");
        if (s) JS_FreeCString(ctx, s);
        JS_FreeValue(ctx, result);
        JS_FreeValue(ctx, global);
    }
    JS_FreeContext(ctx);
    JS_FreeRuntime(rt);
    free(buf);
    return 0;
}

int main(int argc, char **argv) {
    for (int i = 1; i + 1 < argc; i += 2) {
        if (!strcmp(argv[i], "--corpus")) run_corpus(argv[i + 1]);
        else if (!strcmp(argv[i], "--script")) run_script(argv[i + 1]);
        else if (!strcmp(argv[i], "--compile")) run_compile(argv[i + 1]);
    }
    return 0;
}
