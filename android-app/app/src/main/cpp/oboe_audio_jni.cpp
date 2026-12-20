#include <jni.h>
#include <oboe/Oboe.h>
#include <android/log.h>

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <memory>
#include <mutex>
#include <vector>

namespace {

constexpr const char* kTag = "WifiCamOboe";
constexpr int32_t kSampleRate = 48000;
constexpr int32_t kFrameSamples10ms = 480;

// Smooth far-field conference / speakerphone conditioning:
//  - 80 Hz high-pass removes desk vibrations and DC offset
//  - Adaptive AGC lifts distant/desk speech smoothly toward -18 dBFS (up to +18 dB)
//    without amplifying dead silence (noise floor gate at -56 dBFS)
//  - Soft-knee tanh limiter prevents clipping if someone speaks close to the phone
class FarFieldMicProcessor {
public:
    void Reset() {
        hp_prev_in_ = 0.0f;
        hp_prev_out_ = 0.0f;
        agc_gain_ = 2.5f; // Start with gentle speakerphone sensitivity (+8 dB)
    }

    void ProcessFrameInPlace(int16_t* pcm, int32_t count, bool far_field_agc) {
        if (count <= 0) return;

        // 1. Convert to float + 80 Hz 1-pole high-pass filter (alpha ~= 0.9896 at 48 kHz)
        constexpr float kHpAlpha = 0.9896f;
        double sum_sq = 0.0;
        if (static_cast<int32_t>(scratch_.size()) < count) {
            scratch_.resize(static_cast<size_t>(count));
        }

        for (int32_t i = 0; i < count; ++i) {
            const float x = static_cast<float>(pcm[i]) / 32768.0f;
            const float y = kHpAlpha * (hp_prev_out_ + x - hp_prev_in_);
            hp_prev_in_ = x;
            hp_prev_out_ = y;
            scratch_[static_cast<size_t>(i)] = y;
            sum_sq += static_cast<double>(y) * static_cast<double>(y);
        }

        if (!far_field_agc) {
            for (int32_t i = 0; i < count; ++i) {
                const float clamped = std::clamp(scratch_[static_cast<size_t>(i)], -1.0f, 1.0f);
                pcm[i] = static_cast<int16_t>(std::lrintf(clamped * 32767.0f));
            }
            return;
        }

        // 2. Far-field speakerphone AGC (10 ms frame update)
        const float rms = static_cast<float>(std::sqrt(sum_sq / static_cast<double>(count)));
        constexpr float kNoiseFloor = 0.0016f;   // ~ -56 dBFS (don't pump pure silence)
        constexpr float kTargetRms = 0.14f;      // ~ -17 dBFS (clear conference level)
        constexpr float kMinGain = 1.0f;         //   0 dB
        constexpr float kMaxGain = 8.0f;         // +18 dB far-field pickup

        float desired_gain = agc_gain_;
        if (rms > kNoiseFloor) {
            desired_gain = std::clamp(kTargetRms / rms, kMinGain, kMaxGain);
        } else {
            // Gently relax toward moderate standby sensitivity (+8 dB) during silence
            desired_gain = 2.5f;
        }

        // Fast gain reduction on loud transients; smooth gain lift on distant voices
        const float coeff = (desired_gain < agc_gain_) ? 0.35f : 0.06f;
        const float start_gain = agc_gain_;
        agc_gain_ += (desired_gain - agc_gain_) * coeff;
        const float gain_step = (agc_gain_ - start_gain) / static_cast<float>(count);

        // 3. Apply interpolated gain + soft-knee limiter
        float g = start_gain;
        for (int32_t i = 0; i < count; ++i) {
            float s = scratch_[static_cast<size_t>(i)] * g;
            g += gain_step;

            // Transparent below 0.80, smooth soft-clipping above 0.80
            const float abs_s = std::fabs(s);
            if (abs_s > 0.80f) {
                const float sign = (s >= 0.0f) ? 1.0f : -1.0f;
                const float excess = (abs_s - 0.80f) / 0.20f;
                s = sign * (0.80f + 0.195f * std::tanh(excess));
            }
            s = std::clamp(s, -0.995f, 0.995f);
            pcm[i] = static_cast<int16_t>(std::lrintf(s * 32767.0f));
        }
    }

private:
    float hp_prev_in_ = 0.0f;
    float hp_prev_out_ = 0.0f;
    float agc_gain_ = 2.5f;
    std::vector<float> scratch_;
};

class OboeCaptureEngine final : public oboe::AudioStreamDataCallback,
                                public oboe::AudioStreamErrorCallback {
public:
    OboeCaptureEngine(JavaVM* jvm, jobject callback_global_ref, jmethodID on_pcm_mid)
        : jvm_(jvm), callback_ref_(callback_global_ref), on_pcm_mid_(on_pcm_mid) {
        accum_.reserve(kFrameSamples10ms * 2);
    }

    ~OboeCaptureEngine() override {
        Stop();
        if (callback_ref_ && jvm_) {
            JNIEnv* env = nullptr;
            bool attached = false;
            if (jvm_->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6) == JNI_EDETACHED) {
                if (jvm_->AttachCurrentThread(&env, nullptr) == JNI_OK) {
                    attached = true;
                }
            }
            if (env) {
                env->DeleteGlobalRef(callback_ref_);
            }
            if (attached) {
                jvm_->DetachCurrentThread();
            }
            callback_ref_ = nullptr;
        }
    }

    bool Start(bool unprocessed_preset) {
        std::lock_guard lock(stream_lock_);
        if (stream_) {
            return true;
        }

        far_field_mode_.store(!unprocessed_preset, std::memory_order_relaxed);
        processor_.Reset();
        accum_.clear();

        // Speakerphone / All-Mics far-field cascade:
        // Avoid VoiceCommunication (which enables handset near-field suppression and
        // treats anything >15 cm away as background noise!).
        // Prefer Camcorder + Stereo (2 channels) so Android activates BOTH primary +
        // top/rear hardware mics omnidirectionally like speakerphone / video recording.
        struct OpenAttempt {
            oboe::InputPreset preset;
            int32_t channels;
            oboe::SharingMode sharing;
            const char* label;
        };

        const std::vector<OpenAttempt> attempts = unprocessed_preset
            ? std::vector<OpenAttempt>{
                  {oboe::InputPreset::Unprocessed, 2, oboe::SharingMode::Shared, "Unprocessed Stereo"},
                  {oboe::InputPreset::Unprocessed, 1, oboe::SharingMode::Shared, "Unprocessed Mono"},
                  {oboe::InputPreset::Generic, 1, oboe::SharingMode::Shared, "Generic Mono"},
              }
            : std::vector<OpenAttempt>{
                  {oboe::InputPreset::Camcorder, 2, oboe::SharingMode::Shared, "Camcorder Stereo (All Mics)"},
                  {oboe::InputPreset::Camcorder, 1, oboe::SharingMode::Shared, "Camcorder Mono (Far-Field)"},
                  {oboe::InputPreset::VoiceRecognition, 2, oboe::SharingMode::Shared, "VoiceRec Stereo (All Mics)"},
                  {oboe::InputPreset::VoiceRecognition, 1, oboe::SharingMode::Shared, "VoiceRec Mono"},
                  {oboe::InputPreset::Generic, 2, oboe::SharingMode::Shared, "Generic Stereo (All Mics)"},
                  {oboe::InputPreset::Generic, 1, oboe::SharingMode::Shared, "Generic Mono"},
              };

        oboe::Result res = oboe::Result::ErrorInternal;
        for (const auto& attempt : attempts) {
            oboe::AudioStreamBuilder builder;
            builder.setDirection(oboe::Direction::Input)
                ->setPerformanceMode(oboe::PerformanceMode::LowLatency)
                ->setSharingMode(attempt.sharing)
                ->setFormat(oboe::AudioFormat::I16)
                ->setChannelCount(attempt.channels)
                ->setSampleRate(kSampleRate)
                ->setInputPreset(attempt.preset)
                ->setDataCallback(this)
                ->setErrorCallback(this);

            res = builder.openStream(stream_);
            if (res == oboe::Result::OK && stream_) {
                active_channels_ = std::max<int32_t>(1, stream_->getChannelCount());
                __android_log_print(
                    ANDROID_LOG_INFO,
                    kTag,
                    "Opened Oboe input: %s (actual ch=%d, sr=%d)",
                    attempt.label,
                    active_channels_,
                    stream_->getSampleRate());
                break;
            }
            stream_.reset();
        }

        if (!stream_) {
            __android_log_print(
                ANDROID_LOG_ERROR,
                kTag,
                "Failed to open any Oboe far-field input stream: %s",
                oboe::convertToText(res));
            return false;
        }

        running_.store(true, std::memory_order_release);
        res = stream_->requestStart();
        if (res != oboe::Result::OK) {
            __android_log_print(
                ANDROID_LOG_ERROR,
                kTag,
                "Oboe requestStart failed: %s",
                oboe::convertToText(res));
            stream_->close();
            stream_.reset();
            running_.store(false, std::memory_order_release);
            return false;
        }
        return true;
    }

    void Stop() {
        running_.store(false, std::memory_order_release);
        std::lock_guard lock(stream_lock_);
        if (stream_) {
            stream_->requestStop();
            stream_->close();
            stream_.reset();
        }
    }

    void SetMuted(bool muted) {
        muted_.store(muted, std::memory_order_relaxed);
    }

    int32_t RmsDbfsX10() const {
        return rms_dbfs_x10_.load(std::memory_order_relaxed);
    }

    oboe::DataCallbackResult onAudioReady(
        oboe::AudioStream* /*stream*/,
        void* audio_data,
        int32_t num_frames) override {
        if (!running_.load(std::memory_order_acquire) || !audio_data || num_frames <= 0) {
            return oboe::DataCallbackResult::Continue;
        }

        const auto* samples = static_cast<const int16_t*>(audio_data);
        const bool is_muted = muted_.load(std::memory_order_relaxed);
        const int32_t ch = active_channels_;

        for (int32_t i = 0; i < num_frames; ++i) {
            int16_t mono_sample = 0;
            if (!is_muted) {
                if (ch == 1) {
                    mono_sample = samples[i];
                } else {
                    // Combine all captured microphones (e.g. bottom + top/rear) with
                    // +3 dB omnidirectional summation (0.7071 scaling avoids phase loss
                    // when speech arrives closer to one mic while keeping full room pickup).
                    int32_t sum = 0;
                    const int32_t base = i * ch;
                    for (int32_t c = 0; c < ch; ++c) {
                        sum += samples[base + c];
                    }
                    const float mixed = (static_cast<float>(sum) / std::sqrt(static_cast<float>(ch)));
                    mono_sample = static_cast<int16_t>(std::clamp(mixed, -32768.0f, 32767.0f));
                }
            }

            accum_.push_back(mono_sample);
            if (static_cast<int32_t>(accum_.size()) >= kFrameSamples10ms) {
                if (!is_muted) {
                    processor_.ProcessFrameInPlace(
                        accum_.data(),
                        kFrameSamples10ms,
                        far_field_mode_.load(std::memory_order_relaxed));
                }
                EmitFrame10ms(accum_.data());
                accum_.erase(accum_.begin(), accum_.begin() + kFrameSamples10ms);
            }
        }
        return oboe::DataCallbackResult::Continue;
    }

    void onErrorAfterClose(oboe::AudioStream* /*stream*/, oboe::Result error) override {
        __android_log_print(
            ANDROID_LOG_WARN,
            kTag,
            "Oboe stream disconnected (%s); waiting for host restart",
            oboe::convertToText(error));
    }

private:
    void EmitFrame10ms(const int16_t* frame) {
        double sum_sq = 0.0;
        for (int i = 0; i < kFrameSamples10ms; ++i) {
            const double norm = static_cast<double>(frame[i]) / 32768.0;
            sum_sq += norm * norm;
        }
        const double rms = std::sqrt(sum_sq / kFrameSamples10ms);
        const int32_t db_x10 = (rms <= 1e-5)
            ? -960
            : static_cast<int32_t>(std::clamp(20.0 * std::log10(rms) * 10.0, -960.0, 0.0));
        rms_dbfs_x10_.store(db_x10, std::memory_order_relaxed);

        if (!jvm_ || !callback_ref_ || !on_pcm_mid_) {
            return;
        }

        JNIEnv* env = nullptr;
        bool attached = false;
        const jint get_res = jvm_->GetEnv(reinterpret_cast<void**>(&env), JNI_VERSION_1_6);
        if (get_res == JNI_EDETACHED) {
            if (jvm_->AttachCurrentThread(&env, nullptr) != JNI_OK || !env) {
                return;
            }
            attached = true;
        } else if (get_res != JNI_OK || !env) {
            return;
        }

        const jsize byte_len = kFrameSamples10ms * 2;
        jbyteArray arr = env->NewByteArray(byte_len);
        if (arr) {
            env->SetByteArrayRegion(
                arr, 0, byte_len, reinterpret_cast<const jbyte*>(frame));
            env->CallVoidMethod(callback_ref_, on_pcm_mid_, arr, db_x10);
            env->DeleteLocalRef(arr);
        }

        if (attached) {
            jvm_->DetachCurrentThread();
        }
    }

    JavaVM* jvm_ = nullptr;
    jobject callback_ref_ = nullptr;
    jmethodID on_pcm_mid_ = nullptr;

    std::mutex stream_lock_;
    std::shared_ptr<oboe::AudioStream> stream_;
    int32_t active_channels_ = 1;
    std::vector<int16_t> accum_;
    FarFieldMicProcessor processor_;
    std::atomic<bool> far_field_mode_{true};
    std::atomic<bool> running_{false};
    std::atomic<bool> muted_{false};
    std::atomic<int32_t> rms_dbfs_x10_{-960};
};

} // namespace

extern "C" {

JNIEXPORT jlong JNICALL
Java_com_wificam_android_audio_OboeAudioEngine_nativeCreate(
    JNIEnv* env,
    jobject thiz) {
    JavaVM* jvm = nullptr;
    if (env->GetJavaVM(&jvm) != JNI_OK || !jvm) {
        return 0;
    }
    jclass cls = env->GetObjectClass(thiz);
    jmethodID mid = env->GetMethodID(cls, "onNativePcmFrame", "([BI)V");
    if (!mid) {
        return 0;
    }
    jobject global_ref = env->NewGlobalRef(thiz);
    auto* engine = new OboeCaptureEngine(jvm, global_ref, mid);
    return reinterpret_cast<jlong>(engine);
}

JNIEXPORT jboolean JNICALL
Java_com_wificam_android_audio_OboeAudioEngine_nativeStart(
    JNIEnv* /*env*/,
    jobject /*thiz*/,
    jlong handle,
    jboolean unprocessed_preset) {
    auto* engine = reinterpret_cast<OboeCaptureEngine*>(handle);
    if (!engine) return JNI_FALSE;
    return engine->Start(unprocessed_preset == JNI_TRUE) ? JNI_TRUE : JNI_FALSE;
}

JNIEXPORT void JNICALL
Java_com_wificam_android_audio_OboeAudioEngine_nativeStop(
    JNIEnv* /*env*/,
    jobject /*thiz*/,
    jlong handle) {
    auto* engine = reinterpret_cast<OboeCaptureEngine*>(handle);
    if (engine) engine->Stop();
}

JNIEXPORT void JNICALL
Java_com_wificam_android_audio_OboeAudioEngine_nativeSetMuted(
    JNIEnv* /*env*/,
    jobject /*thiz*/,
    jlong handle,
    jboolean muted) {
    auto* engine = reinterpret_cast<OboeCaptureEngine*>(handle);
    if (engine) engine->SetMuted(muted == JNI_TRUE);
}

JNIEXPORT void JNICALL
Java_com_wificam_android_audio_OboeAudioEngine_nativeDestroy(
    JNIEnv* /*env*/,
    jobject /*thiz*/,
    jlong handle) {
    auto* engine = reinterpret_cast<OboeCaptureEngine*>(handle);
    delete engine;
}

} // extern "C"
