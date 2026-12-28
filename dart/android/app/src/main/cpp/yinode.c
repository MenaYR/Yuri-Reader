// Starts the vendored Node runtime in this process and reports the port the
// tracker service picked. libnode.so is loaded at runtime and entered through
// its own exported node::Start, so this file carries no Node headers and no
// link-time dependency on the library.
#include <jni.h>
#include <android/log.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>

#define TAG "YuriNode"

typedef int (*node_start_fn)(int, char **);

static JavaVM *g_vm;
static jclass g_class;
static jmethodID g_on_ready;
static jmethodID g_on_exit;
static node_start_fn g_start;
static int g_argc;
static char **g_argv;
static int g_stdout[2];
static int g_stderr[2];

// The reader threads are not created by the VM, so they have to attach first.
static JNIEnv *attach(void) {
    JNIEnv *env = NULL;
    if ((*g_vm)->GetEnv(g_vm, (void **)&env, JNI_VERSION_1_6) != JNI_OK) {
        (*g_vm)->AttachCurrentThread(g_vm, (void **)&env, NULL);
    }
    return env;
}

static void *drain_stderr(void *arg) {
    int fd = *(int *)arg;
    char buf[1024];
    ssize_t n;
    while ((n = read(fd, buf, sizeof buf - 1)) > 0) {
        buf[n] = '\0';
        __android_log_write(ANDROID_LOG_WARN, TAG, buf);
    }
    return NULL;
}

// Node writes the handshake as READY:<port> on stdout, which is also the log
// the user can read in logcat.
static void *drain_stdout(void *arg) {
    int fd = *(int *)arg;
    char buf[1024];
    char line[1024];
    size_t used = 0;
    ssize_t n;
    while ((n = read(fd, buf, sizeof buf)) > 0) {
        for (ssize_t i = 0; i < n; i++) {
            char c = buf[i];
            if (c == '\n') {
                line[used] = '\0';
                __android_log_write(ANDROID_LOG_INFO, TAG, line);
                if (strncmp(line, "READY:", 6) == 0) {
                    JNIEnv *env = attach();
                    (*env)->CallStaticVoidMethod(env, g_class, g_on_ready,
                                                 (jint)atoi(line + 6));
                    if ((*env)->ExceptionCheck(env)) {
                        (*env)->ExceptionClear(env);
                    }
                }
                used = 0;
            } else if (used < sizeof line - 1) {
                line[used++] = c;
            }
        }
    }
    return NULL;
}

static void *run_node(void *arg) {
    (void)arg;
    int code = g_start(g_argc, g_argv);
    JNIEnv *env = attach();
    (*env)->CallStaticVoidMethod(env, g_class, g_on_exit, (jint)code);
    return NULL;
}

JNIEXPORT jint JNICALL
Java_com_mena_yurireader_node_NodeRuntime_startNative(
        JNIEnv *env, jobject thiz, jstring script, jstring data_dir) {
    const char *script_str = (*env)->GetStringUTFChars(env, script, NULL);
    const char *dir_str = (*env)->GetStringUTFChars(env, data_dir, NULL);
    jint rc = 0;

    void *lib = dlopen("libnode.so", RTLD_NOW | RTLD_GLOBAL);
    if (lib == NULL) {
        rc = -1;
        goto release;
    }
    g_start = (node_start_fn)dlsym(lib, "_ZN4node5StartEiPPc");
    if (g_start == NULL) {
        rc = -2;
        goto release;
    }
    if (pipe(g_stdout) != 0 || pipe(g_stderr) != 0) {
        rc = -3;
        goto release;
    }

    g_argc = 2;
    g_argv = (char **)calloc(3, sizeof(char *));
    g_argv[0] = strdup("node");
    g_argv[1] = strdup(script_str);

    // The service keeps its state in the directory the caller gave it, and a
    // temp dir inside the app is the only one it can write to.
    setenv("YURISYNC_DATA_DIR", dir_str, 1);
    setenv("HOME", dir_str, 1);
    setenv("TMPDIR", dir_str, 1);
    // In-process Node has no parent-held stdin pipe: stdin hits EOF at once.
    // Tell the server not to treat that as its parent exiting.
    setenv("YURISYNC_IN_PROCESS", "1", 1);

    setvbuf(stdout, NULL, _IONBF, 0);
    setvbuf(stderr, NULL, _IONBF, 0);
    dup2(g_stdout[1], STDOUT_FILENO);
    dup2(g_stderr[1], STDERR_FILENO);
    close(g_stdout[1]);
    close(g_stderr[1]);

    (*env)->GetJavaVM(env, &g_vm);
    g_class = (jclass)(*env)->NewGlobalRef(env, (*env)->GetObjectClass(env, thiz));
    g_on_ready = (*env)->GetStaticMethodID(env, g_class, "onReady", "(I)V");
    g_on_exit = (*env)->GetStaticMethodID(env, g_class, "onExit", "(I)V");

    pthread_t thread;
    pthread_create(&thread, NULL, drain_stdout, &g_stdout[0]);
    pthread_detach(thread);
    pthread_create(&thread, NULL, drain_stderr, &g_stderr[0]);
    pthread_detach(thread);
    pthread_create(&thread, NULL, run_node, NULL);
    pthread_detach(thread);

release:
    (*env)->ReleaseStringUTFChars(env, script, script_str);
    (*env)->ReleaseStringUTFChars(env, data_dir, dir_str);
    return rc;
}
