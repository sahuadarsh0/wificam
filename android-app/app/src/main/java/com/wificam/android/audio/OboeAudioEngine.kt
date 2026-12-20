package com.wificam.android.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.media.audiofx.AutomaticGainControl
import android.os.Process
import android.os.SystemClock
import com.wificam.android.protocol.PacketFlags
import com.wificam.android.protocol.StreamType
import com.wificam.android.protocol.WirePacket
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlin.math.tanh

/**
 * Low-latency 48 kHz far-field speakerphone / multi-mic audio capture engine backed by
 * Google Oboe (Camcorder Stereo -> all active hardware mics summed + smooth far-field AGC),
 * with an automatic Android [AudioRecord] fallback using the exact same multi-mic far-field
 * pipeline so clear room-distance pickup works on every Android device.
 */
class OboeAudioEngine(
    private val onAudioPacket: (WirePacket) -> Unit,
    private val onVuLevelUpdate: (rmsDbfsX10: Int) -> Unit,
) {
    private var nativeHandle: Long = 0L
    private val seqCounter = AtomicInteger(0)
    private val mutedFlag = AtomicBoolean(false)

    private var fallbackRecord: AudioRecord? = null
    private var fallbackAgc: AutomaticGainControl? = null
    private var fallbackThread: Thread? = null
    private val fallbackRunning = AtomicBoolean(false)

    fun start(unprocessedMic: Boolean = false): Boolean {
        val oboeOk = runCatching {
            if (nativeHandle == 0L) {
                nativeHandle = nativeCreate()
            }
            if (nativeHandle != 0L) {
                nativeSetMuted(nativeHandle, mutedFlag.get())
                nativeStart(nativeHandle, unprocessedMic)
            } else {
                false
            }
        }.getOrDefault(false)

        if (oboeOk) {
            return true
        }
        return startAudioRecordFallback(farFieldAgc = !unprocessedMic)
    }

    fun setMuted(muted: Boolean) {
        mutedFlag.set(muted)
        if (nativeHandle != 0L) {
            runCatching { nativeSetMuted(nativeHandle, muted) }
        }
    }

    fun stop() {
        stopAudioRecordFallback()
        if (nativeHandle != 0L) {
            runCatching { nativeStop(nativeHandle) }
        }
    }

    fun release() {
        stopAudioRecordFallback()
        if (nativeHandle != 0L) {
            runCatching { nativeDestroy(nativeHandle) }
            nativeHandle = 0L
        }
    }

    @SuppressLint("MissingPermission")
    private fun startAudioRecordFallback(farFieldAgc: Boolean): Boolean {
        stopAudioRecordFallback()
        val sampleRate = 48_000
        val encoding = AudioFormat.ENCODING_PCM_16BIT

        // Far-field multi-mic cascade: CAMCORDER + STEREO activates both bottom + top/rear
        // hardware microphones without handset near-field voice gating!
        val attempts = listOf(
            MediaRecorder.AudioSource.CAMCORDER to AudioFormat.CHANNEL_IN_STEREO,
            MediaRecorder.AudioSource.CAMCORDER to AudioFormat.CHANNEL_IN_MONO,
            MediaRecorder.AudioSource.VOICE_RECOGNITION to AudioFormat.CHANNEL_IN_STEREO,
            MediaRecorder.AudioSource.VOICE_RECOGNITION to AudioFormat.CHANNEL_IN_MONO,
            MediaRecorder.AudioSource.MIC to AudioFormat.CHANNEL_IN_STEREO,
            MediaRecorder.AudioSource.MIC to AudioFormat.CHANNEL_IN_MONO,
        )

        var rec: AudioRecord? = null
        var channels = 1
        for ((src, channelCfg) in attempts) {
            val ch = if (channelCfg == AudioFormat.CHANNEL_IN_STEREO) 2 else 1
            val minBuf = AudioRecord.getMinBufferSize(sampleRate, channelCfg, encoding)
            if (minBuf <= 0) continue
            val bufBytes = maxOf(minBuf * 2, FRAME_SAMPLES_10MS * ch * 2 * 4)
            val candidate = runCatching {
                AudioRecord(src, sampleRate, channelCfg, encoding, bufBytes)
            }.getOrNull()
            if (candidate != null && candidate.state == AudioRecord.STATE_INITIALIZED) {
                rec = candidate
                channels = ch
                break
            }
            runCatching { candidate?.release() }
        }
        val activeRec = rec ?: return false

        // Enable platform hardware AGC too when available for extra far-field clarity
        if (farFieldAgc && AutomaticGainControl.isAvailable()) {
            fallbackAgc = runCatching {
                AutomaticGainControl.create(activeRec.audioSessionId)?.apply { enabled = true }
            }.getOrNull()
        }

        runCatching { activeRec.startRecording() }.onFailure {
            runCatching { fallbackAgc?.release() }
            fallbackAgc = null
            runCatching { activeRec.release() }
            return false
        }

        fallbackRecord = activeRec
        fallbackRunning.set(true)
        fallbackThread = Thread({
            Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO)
            val readShorts = ShortArray(FRAME_SAMPLES_10MS * channels)
            val floatBuf = FloatArray(FRAME_SAMPLES_10MS)
            val byteBuf = ByteArray(FRAME_SAMPLES_10MS * 2)
            val bb = ByteBuffer.wrap(byteBuf).order(ByteOrder.LITTLE_ENDIAN)

            var hpPrevIn = 0f
            var hpPrevOut = 0f
            var agcGain = 2.5f
            val invSqrtCh = (1.0 / sqrt(channels.toDouble())).toFloat()

            while (fallbackRunning.get()) {
                val read = activeRec.read(readShorts, 0, readShorts.size)
                if (read == readShorts.size) {
                    val isMuted = mutedFlag.get()
                    var sumSqPre = 0.0
                    for (i in 0 until FRAME_SAMPLES_10MS) {
                        val raw = if (isMuted) {
                            0f
                        } else if (channels == 1) {
                            readShorts[i] / 32768f
                        } else {
                            ((readShorts[i * 2].toInt() + readShorts[i * 2 + 1].toInt()) * invSqrtCh / 32768f)
                                .coerceIn(-1f, 1f)
                        }
                        val hp = 0.9896f * (hpPrevOut + raw - hpPrevIn)
                        hpPrevIn = raw
                        hpPrevOut = hp
                        floatBuf[i] = hp
                        sumSqPre += hp * hp
                    }

                    val startGain = agcGain
                    if (farFieldAgc && !isMuted) {
                        val rmsPre = sqrt(sumSqPre / FRAME_SAMPLES_10MS).toFloat()
                        val desired = if (rmsPre > 0.0016f) {
                            (0.14f / rmsPre).coerceIn(1.0f, 8.0f)
                        } else {
                            2.5f
                        }
                        val coeff = if (desired < agcGain) 0.35f else 0.06f
                        agcGain += (desired - agcGain) * coeff
                    } else {
                        agcGain = 1.0f
                    }
                    val gainStep = (agcGain - startGain) / FRAME_SAMPLES_10MS

                    var g = startGain
                    var sumSqOut = 0.0
                    bb.clear()
                    for (i in 0 until FRAME_SAMPLES_10MS) {
                        var s = if (isMuted) 0f else floatBuf[i] * g
                        g += gainStep
                        val a = abs(s)
                        if (a > 0.80f) {
                            val sign = if (s >= 0f) 1f else -1f
                            s = sign * (0.80f + 0.195f * tanh(((a - 0.80f) / 0.20f).toDouble()).toFloat())
                        }
                        s = s.coerceIn(-0.995f, 0.995f)
                        val pcm = (s * 32767f).roundToInt().toShort()
                        bb.putShort(pcm)
                        sumSqOut += s * s
                    }
                    val rmsOut = sqrt(sumSqOut / FRAME_SAMPLES_10MS)
                    val dbX10 = if (rmsOut <= 1e-5) {
                        -960
                    } else {
                        (20.0 * log10(rmsOut) * 10.0).toInt().coerceIn(-960, 0)
                    }
                    onNativePcmFrame(byteBuf.copyOf(), dbX10)
                } else if (read < 0) {
                    break
                }
            }
        }, "wificam-audiorecord").apply { start() }
        return true
    }

    private fun stopAudioRecordFallback() {
        fallbackRunning.set(false)
        runCatching { fallbackRecord?.stop() }
        fallbackThread?.join(300)
        fallbackThread = null
        runCatching { fallbackAgc?.release() }
        fallbackAgc = null
        runCatching { fallbackRecord?.release() }
        fallbackRecord = null
    }

    // Invoked from the native Oboe audio thread (or AudioRecord fallback) every 10 ms (480 samples).
    @Suppress("unused")
    private fun onNativePcmFrame(pcm16LeBytes: ByteArray, rmsDbfsX10: Int) {
        onVuLevelUpdate(rmsDbfsX10)
        val seq = seqCounter.getAndIncrement().toUInt()
        val ptsUs = SystemClock.elapsedRealtimeNanos() / 1_000L
        onAudioPacket(
            WirePacket(
                streamType = StreamType.AudioPcm16,
                flags = PacketFlags.NONE,
                seq = seq,
                ptsUs = ptsUs,
                payload = pcm16LeBytes,
            )
        )
    }

    private external fun nativeCreate(): Long
    private external fun nativeStart(handle: Long, unprocessedPreset: Boolean): Boolean
    private external fun nativeStop(handle: Long)
    private external fun nativeSetMuted(handle: Long, muted: Boolean)
    private external fun nativeDestroy(handle: Long)

    companion object {
        private const val FRAME_SAMPLES_10MS = 480

        init {
            runCatching { System.loadLibrary("wificam_audio") }
        }
    }
}
