#include <jni.h>
#include <stdint.h>

extern int32_t fm1_android_render(const char *, uint8_t *);
extern void fm1_android_cancel(void);

JNIEXPORT jstring JNICALL
Java_com_example_fm1_1mobile_RenderService_render(JNIEnv *env, jobject self, jstring dir) {
    const char *path = (*env)->GetStringUTFChars(env, dir, NULL);
    if (!path) return NULL;
    uint8_t name[69];
    int32_t status = fm1_android_render(path, name);
    (*env)->ReleaseStringUTFChars(env, dir, path);
    return status ? NULL : (*env)->NewStringUTF(env, (char *)name);
}

JNIEXPORT void JNICALL
Java_com_example_fm1_1mobile_RenderService_cancelNative(JNIEnv *env, jobject self) {
    fm1_android_cancel();
}
