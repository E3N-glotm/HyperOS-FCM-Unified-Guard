#pragma once
#include <jni.h>
namespace fcmu::gms {
using Original = jobjectArray (*)(JNIEnv*, jobject, jstring, jobject, jint);
extern Original original_getaddrinfo;
jobjectArray resolve(JNIEnv*, jobject, jstring, jobject, jint);
}
