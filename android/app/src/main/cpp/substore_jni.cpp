#include <jni.h>
#include <android/log.h>
#include <node.h>

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <pthread.h>
#include <string>
#include <unistd.h>
#include <vector>

namespace {

constexpr const char* kLogTag = "MeridianSubStore";

struct PipeReaderArgs {
    int read_fd;
    std::string log_path;
};

void* LogPipeThread(void* raw_arg) {
    auto* args = static_cast<PipeReaderArgs*>(raw_arg);
    const int fd = args->read_fd;
    const std::string log_path = args->log_path;
    delete args;

    FILE* fp = nullptr;
    if (!log_path.empty()) {
        fp = std::fopen(log_path.c_str(), "a");
    }

    char buf[4096];
    std::string pending;
    ssize_t n = 0;
    while ((n = read(fd, buf, sizeof(buf))) > 0) {
        pending.append(buf, static_cast<size_t>(n));
        size_t nl = std::string::npos;
        while ((nl = pending.find('\n')) != std::string::npos) {
            std::string line = pending.substr(0, nl);
            pending.erase(0, nl + 1);
            if (!line.empty() && line.back() == '\r') {
                line.pop_back();
            }
            if (!line.empty()) {
                __android_log_print(ANDROID_LOG_INFO, kLogTag, "%s", line.c_str());
                if (fp != nullptr) {
                    std::fwrite(line.data(), 1, line.size(), fp);
                    std::fputc('\n', fp);
                    std::fflush(fp);
                }
            }
        }
    }
    if (!pending.empty()) {
        __android_log_print(ANDROID_LOG_INFO, kLogTag, "%s", pending.c_str());
        if (fp != nullptr) {
            std::fwrite(pending.data(), 1, pending.size(), fp);
            std::fputc('\n', fp);
            std::fflush(fp);
        }
    }
    if (fp != nullptr) {
        std::fclose(fp);
    }
    close(fd);
    return nullptr;
}

void RedirectStdioToLog(const std::string& log_path) {
    int pipe_fds[2] = {-1, -1};
    if (pipe(pipe_fds) != 0) {
        return;
    }
    setvbuf(stdout, nullptr, _IONBF, 0);
    setvbuf(stderr, nullptr, _IONBF, 0);
    dup2(pipe_fds[1], STDOUT_FILENO);
    dup2(pipe_fds[1], STDERR_FILENO);
    close(pipe_fds[1]);

    auto* thread_args = new PipeReaderArgs{pipe_fds[0], log_path};
    pthread_t tid;
    if (pthread_create(&tid, nullptr, LogPipeThread, thread_args) == 0) {
        pthread_detach(tid);
    } else {
        close(pipe_fds[0]);
        delete thread_args;
    }
}

}  // namespace

extern "C" JNIEXPORT jboolean JNICALL
Java_dev_meridian_singbox_merdian_SubStoreNative_nativeAvailable(
    JNIEnv* /*env*/,
    jobject /*thiz*/) {
    return JNI_TRUE;
}

extern "C" JNIEXPORT jint JNICALL
Java_dev_meridian_singbox_merdian_SubStoreNative_startNodeWithArguments(
    JNIEnv* env,
    jobject /*thiz*/,
    jobjectArray arguments,
    jobjectArray env_keys,
    jobjectArray env_values,
    jstring log_file_path) {
    // 1. 注入环境变量（必须在 node::Start 之前设置）。
    if (env_keys != nullptr && env_values != nullptr) {
        const jsize key_count = env->GetArrayLength(env_keys);
        const jsize val_count = env->GetArrayLength(env_values);
        const jsize count = key_count < val_count ? key_count : val_count;
        for (jsize i = 0; i < count; ++i) {
            auto jkey = static_cast<jstring>(env->GetObjectArrayElement(env_keys, i));
            auto jval = static_cast<jstring>(env->GetObjectArrayElement(env_values, i));
            if (jkey != nullptr && jval != nullptr) {
                const char* key = env->GetStringUTFChars(jkey, nullptr);
                const char* val = env->GetStringUTFChars(jval, nullptr);
                if (key != nullptr && val != nullptr) {
                    setenv(key, val, 1);
                }
                if (key != nullptr) env->ReleaseStringUTFChars(jkey, key);
                if (val != nullptr) env->ReleaseStringUTFChars(jval, val);
            }
            if (jkey != nullptr) env->DeleteLocalRef(jkey);
            if (jval != nullptr) env->DeleteLocalRef(jval);
        }
    }

    // 2. 重定向 stdout / stderr 到日志文件与 logcat，方便主进程读取 Sub-Store 日志。
    std::string log_path;
    if (log_file_path != nullptr) {
        const char* raw_path = env->GetStringUTFChars(log_file_path, nullptr);
        if (raw_path != nullptr) {
            log_path = raw_path;
            env->ReleaseStringUTFChars(log_file_path, raw_path);
        }
    }
    RedirectStdioToLog(log_path);

    // 3. 按 libuv/uv_setup_args 要求把 argv 铺在一段连续内存里。
    const jsize argc = arguments != nullptr ? env->GetArrayLength(arguments) : 0;
    if (argc <= 0) {
        return -1;
    }

    std::vector<std::string> arg_strings;
    arg_strings.reserve(static_cast<size_t>(argc));
    size_t total_bytes = 0;
    for (jsize i = 0; i < argc; ++i) {
        auto jarg = static_cast<jstring>(env->GetObjectArrayElement(arguments, i));
        std::string item;
        if (jarg != nullptr) {
            const char* utf = env->GetStringUTFChars(jarg, nullptr);
            if (utf != nullptr) {
                item = utf;
                env->ReleaseStringUTFChars(jarg, utf);
            }
            env->DeleteLocalRef(jarg);
        }
        total_bytes += item.size() + 1;
        arg_strings.push_back(std::move(item));
    }

    std::vector<char> contiguous_buf(total_bytes);
    std::vector<char*> argv(static_cast<size_t>(argc) + 1, nullptr);
    char* cursor = contiguous_buf.data();
    for (jsize i = 0; i < argc; ++i) {
        const std::string& s = arg_strings[static_cast<size_t>(i)];
        argv[static_cast<size_t>(i)] = cursor;
        std::memcpy(cursor, s.c_str(), s.size() + 1);
        cursor += s.size() + 1;
    }

    return static_cast<jint>(node::Start(static_cast<int>(argc), argv.data()));
}
