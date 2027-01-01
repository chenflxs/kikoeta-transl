package com.kikoeta.kikoeta_transl

import android.content.Context
import android.content.res.AssetFileDescriptor
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileOutputStream
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class AudioDecoderPlugin private constructor(
    private val context: Context,
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val CHANNEL_NAME = "kikoeta_transl/audio_decoder"
        private const val TARGET_SAMPLE_RATE = 16000
        private const val TIMEOUT_US = 10_000L

        fun register(context: Context, flutterEngine: FlutterEngine): AudioDecoderPlugin {
            val plugin = AudioDecoderPlugin(context.applicationContext)
            MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL_NAME)
                .setMethodCallHandler(plugin)
            return plugin
        }
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "decodeTo16kMono") {
            result.notImplemented()
            return
        }
        val path = call.argument<String>("path")?.trim().orEmpty()
        if (path.isEmpty()) {
            result.error("INVALID_ARGS", "Audio path must not be empty", null)
            return
        }
        executor.execute {
            try {
                val outPath = decodeTo16kMonoWav(path)
                mainHandler.post { result.success(outPath) }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error(
                        "DECODE_FAILED",
                        error.message ?: error.javaClass.simpleName,
                        null,
                    )
                }
            }
        }
    }

    fun dispose() {
        executor.shutdown()
    }

    private fun decodeTo16kMonoWav(inputPath: String): String {
        val extractor = MediaExtractor()
        var afd: AssetFileDescriptor? = null
        var codec: MediaCodec? = null
        val outDir = File(context.cacheDir, "kikoeta_decoded").apply { mkdirs() }
        val outFile = File(
            outDir,
            "decoded_${System.currentTimeMillis()}_${UUID.randomUUID()}.wav",
        )
        var outStream: BufferedOutputStream? = null
        var succeeded = false

        try {
            if (inputPath.startsWith("content://")) {
                val descriptor = context.contentResolver.openAssetFileDescriptor(
                    Uri.parse(inputPath),
                    "r",
                ) ?: throw IllegalArgumentException("无法打开音频文件：$inputPath")
                afd = descriptor
                extractor.setDataSource(
                    descriptor.fileDescriptor,
                    descriptor.startOffset,
                    descriptor.length,
                )
            } else {
                extractor.setDataSource(inputPath)
            }

            val trackIndex = findAudioTrackIndex(extractor)
            if (trackIndex < 0) {
                throw IllegalStateException("文件中未找到音轨")
            }
            extractor.selectTrack(trackIndex)
            val inputFormat = extractor.getTrackFormat(trackIndex)
            val mime = inputFormat.getString(MediaFormat.KEY_MIME)
                ?: throw IllegalStateException("音轨缺少 MIME 类型")

            var sampleRate = readInt(inputFormat, MediaFormat.KEY_SAMPLE_RATE, 44100)
            var channelCount = readInt(inputFormat, MediaFormat.KEY_CHANNEL_COUNT, 1)
                .coerceAtLeast(1)
            var pcmEncoding = readInt(
                inputFormat,
                MediaFormat.KEY_PCM_ENCODING,
                AudioFormat.ENCODING_PCM_16BIT,
            )

            codec = MediaCodec.createDecoderByType(mime)
            codec.configure(inputFormat, null, null, 0)
            codec.start()

            outStream = BufferedOutputStream(FileOutputStream(outFile), 64 * 1024)
            // Write placeholder 44-byte RIFF/WAVE header (patched after decoding).
            outStream.write(ByteArray(44))

            val bufferInfo = MediaCodec.BufferInfo()
            val resampler = LinearMonoResampler(TARGET_SAMPLE_RATE)
            var totalPcmBytes = 0L
            var inputDone = false
            var outputDone = false
            var monoScratch = FloatArray(0)
            var pcmOutScratch = ByteArray(0)

            while (!outputDone) {
                if (!inputDone) {
                    val inIndex = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inIndex >= 0) {
                        val inBuffer = codec.getInputBuffer(inIndex)
                        if (inBuffer != null) {
                            inBuffer.clear()
                            val sampleSize = extractor.readSampleData(inBuffer, 0)
                            if (sampleSize < 0) {
                                codec.queueInputBuffer(
                                    inIndex,
                                    0,
                                    0,
                                    0L,
                                    MediaCodec.BUFFER_FLAG_END_OF_STREAM,
                                )
                                inputDone = true
                            } else {
                                codec.queueInputBuffer(
                                    inIndex,
                                    0,
                                    sampleSize,
                                    extractor.sampleTime.coerceAtLeast(0L),
                                    0,
                                )
                                extractor.advance()
                            }
                        }
                    }
                }

                val outIndex = codec.dequeueOutputBuffer(bufferInfo, TIMEOUT_US)
                when {
                    outIndex == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                        val format = codec.outputFormat
                        sampleRate = readInt(format, MediaFormat.KEY_SAMPLE_RATE, sampleRate)
                        channelCount = readInt(format, MediaFormat.KEY_CHANNEL_COUNT, channelCount)
                            .coerceAtLeast(1)
                        pcmEncoding = readInt(
                            format,
                            MediaFormat.KEY_PCM_ENCODING,
                            AudioFormat.ENCODING_PCM_16BIT,
                        )
                    }
                    outIndex == MediaCodec.INFO_TRY_AGAIN_LATER -> Unit
                    outIndex >= 0 -> {
                        val outBuffer = codec.getOutputBuffer(outIndex)
                        if (outBuffer != null && bufferInfo.size > 0) {
                            outBuffer.position(bufferInfo.offset)
                            outBuffer.limit(bufferInfo.offset + bufferInfo.size)
                            val frameCount = extractMonoFloats(
                                buffer = outBuffer,
                                byteSize = bufferInfo.size,
                                channelCount = channelCount,
                                pcmEncoding = pcmEncoding,
                                reuse = monoScratch,
                            ).let { (array, count) ->
                                monoScratch = array
                                count
                            }
                            if (frameCount > 0) {
                                val resampled = resampler.process(
                                    input = monoScratch,
                                    inputCount = frameCount,
                                    sourceSampleRate = sampleRate,
                                )
                                if (resampled.isNotEmpty()) {
                                    val neededBytes = resampled.size * 2
                                    if (pcmOutScratch.size < neededBytes) {
                                        pcmOutScratch = ByteArray(neededBytes)
                                    }
                                    var byteOffset = 0
                                    for (s in resampled) {
                                        val clamped = s.coerceIn(-1f, 1f)
                                        val pcm16 = (clamped * 32767f).roundToInt()
                                            .coerceIn(Short.MIN_VALUE.toInt(), Short.MAX_VALUE.toInt())
                                        pcmOutScratch[byteOffset++] = (pcm16 and 0xFF).toByte()
                                        pcmOutScratch[byteOffset++] = ((pcm16 ushr 8) and 0xFF).toByte()
                                    }
                                    outStream.write(pcmOutScratch, 0, neededBytes)
                                    totalPcmBytes += neededBytes
                                }
                            }
                        }
                        codec.releaseOutputBuffer(outIndex, false)
                        if ((bufferInfo.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                            outputDone = true
                        }
                    }
                }
            }

            outStream.flush()
            outStream.close()
            outStream = null

            writeWavHeader(outFile, totalPcmBytes, TARGET_SAMPLE_RATE)
            succeeded = true
            return outFile.absolutePath
        } finally {
            try {
                outStream?.close()
            } catch (_: Exception) {
            }
            try {
                codec?.stop()
            } catch (_: Exception) {
            }
            try {
                codec?.release()
            } catch (_: Exception) {
            }
            try {
                extractor.release()
            } catch (_: Exception) {
            }
            try {
                afd?.close()
            } catch (_: Exception) {
            }
            if (!succeeded) {
                outFile.delete()
            }
        }
    }

    private fun findAudioTrackIndex(extractor: MediaExtractor): Int {
        for (i in 0 until extractor.trackCount) {
            val format = extractor.getTrackFormat(i)
            val mime = format.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) return i
        }
        return -1
    }

    private fun readInt(format: MediaFormat, key: String, fallback: Int): Int {
        return if (format.containsKey(key)) format.getInteger(key) else fallback
    }

    private fun extractMonoFloats(
        buffer: ByteBuffer,
        byteSize: Int,
        channelCount: Int,
        pcmEncoding: Int,
        reuse: FloatArray,
    ): Pair<FloatArray, Int> {
        val leBuffer = buffer.order(ByteOrder.LITTLE_ENDIAN)
        val bytesPerSample = when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> 4
            AudioFormat.ENCODING_PCM_8BIT -> 1
            else -> 2
        }
        val totalSamples = byteSize / bytesPerSample
        val frameCount = totalSamples / channelCount
        if (frameCount <= 0) return reuse to 0

        val out = if (reuse.size < frameCount) FloatArray(frameCount) else reuse
        val invChannels = 1f / channelCount.toFloat()

        when (pcmEncoding) {
            AudioFormat.ENCODING_PCM_FLOAT -> {
                for (f in 0 until frameCount) {
                    var sum = 0f
                    for (c in 0 until channelCount) {
                        sum += leBuffer.float
                    }
                    out[f] = sum * invChannels
                }
            }
            AudioFormat.ENCODING_PCM_8BIT -> {
                for (f in 0 until frameCount) {
                    var sum = 0f
                    for (c in 0 until channelCount) {
                        val u = leBuffer.get().toInt() and 0xFF
                        sum += (u - 128) / 128f
                    }
                    out[f] = sum * invChannels
                }
            }
            else -> {
                for (f in 0 until frameCount) {
                    var sum = 0f
                    for (c in 0 until channelCount) {
                        sum += leBuffer.short / 32768f
                    }
                    out[f] = sum * invChannels
                }
            }
        }
        return out to frameCount
    }

    private fun writeWavHeader(file: File, pcmDataBytes: Long, sampleRate: Int) {
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        val chunkSize = (36L + pcmDataBytes).coerceAtMost(0xFFFFFFFFL).toInt()
        val dataSize = pcmDataBytes.coerceAtMost(0xFFFFFFFFL).toInt()
        val channels = 1
        val bitsPerSample = 16
        val byteRate = sampleRate * channels * (bitsPerSample / 8)
        val blockAlign = channels * (bitsPerSample / 8)

        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt(chunkSize)
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16)
        header.putShort(1) // PCM
        header.putShort(channels.toShort())
        header.putInt(sampleRate)
        header.putInt(byteRate)
        header.putShort(blockAlign.toShort())
        header.putShort(bitsPerSample.toShort())
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(dataSize)

        RandomAccessFile(file, "rw").use { raf ->
            raf.seek(0)
            raf.write(header.array())
        }
    }

    /**
     * Stateful linear-interpolation resampler preserving fractional phase and
     * the previous mono sample across MediaCodec output buffers.
     */
    private class LinearMonoResampler(private val targetRate: Int) {
        private var hasPrev = false
        private var prevSample = 0f
        private var pos = 0.0
        private var scratch = FloatArray(0)

        fun process(input: FloatArray, inputCount: Int, sourceSampleRate: Int): FloatArray {
            if (inputCount <= 0) return FloatArray(0)
            if (sourceSampleRate <= 0 || sourceSampleRate == targetRate) {
                prevSample = input[inputCount - 1]
                hasPrev = true
                pos = 0.0
                return input.copyOf(inputCount)
            }

            val step = sourceSampleRate.toDouble() / targetRate.toDouble()
            val estimated = ((inputCount + 2) / step).toInt() + 4
            if (scratch.size < estimated) {
                scratch = FloatArray(estimated)
            }
            var outCount = 0
            while (pos < inputCount) {
                val sample = if (pos < 0.0) {
                    val s0 = if (hasPrev) prevSample else input[0]
                    val s1 = input[0]
                    val t = (pos + 1.0).toFloat()
                    s0 + (s1 - s0) * t
                } else {
                    val idx = pos.toInt()
                    if (idx < inputCount - 1) {
                        val t = (pos - idx).toFloat()
                        input[idx] + (input[idx + 1] - input[idx]) * t
                    } else {
                        break
                    }
                }
                if (outCount >= scratch.size) {
                    scratch = scratch.copyOf(scratch.size * 2)
                }
                scratch[outCount++] = sample
                pos += step
            }
            prevSample = input[inputCount - 1]
            hasPrev = true
            pos -= inputCount.toDouble()
            return scratch.copyOf(outCount)
        }
    }
}
