#include <jni.h>
#include <time.h>
#include <stdlib.h>
#include <string.h>
#include "quickjs/quickjs.h"

static int64_t millis(void) {
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int expired(JSRuntime *rt, void *deadline) {
    return millis() >= *(int64_t *)deadline;
}

// No quickjs-libc, loader or host callbacks. A fresh runtime owns a single task.
JNIEXPORT jbyteArray JNICALL
Java_site_polylife_app_science_ScienceService_evaluate(JNIEnv *env, jobject self, jbyteArray input) {
    jsize n = (*env)->GetArrayLength(env, input);
    if (n < 1 || n > 65536) return NULL;
    char *source = malloc(n + 1);
    if (!source) return NULL;
    (*env)->GetByteArrayRegion(env, input, 0, n, (jbyte *)source);
    source[n] = 0;
    jbyteArray out = NULL;
    JSRuntime *rt = JS_NewRuntime();
    if (!rt) goto done;
    JS_SetMemoryLimit(rt, 16 * 1024 * 1024);
    JS_SetMaxStackSize(rt, 512 * 1024);
    JS_SetCanBlock(rt, 0);
    int64_t deadline = millis() + 5000;
    JS_SetInterruptHandler(rt, expired, &deadline);
    JSContext *ctx = JS_NewContext(rt);
    if (ctx) {
        JSValue v = JS_Eval(ctx, source, n, "science.js", JS_EVAL_TYPE_GLOBAL | JS_EVAL_FLAG_STRICT);
        if (JS_IsString(v) && !expired(rt, &deadline)) {
            size_t length;
            const char *json = JS_ToCStringLen(ctx, &length, v);
            if (json && length <= 16384) {
                out = (*env)->NewByteArray(env, (jsize)length);
                if (out) (*env)->SetByteArrayRegion(env, out, 0, (jsize)length, (const jbyte *)json);
            }
            if (json) JS_FreeCString(ctx, json);
        }
        JS_FreeValue(ctx, v);
        JS_FreeContext(ctx);
    }
    JS_FreeRuntime(rt);
done:
    free(source);
    return out;
}
