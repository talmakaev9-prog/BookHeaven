package com.sutekihost.bookheaven

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.os.Build
import java.io.BufferedOutputStream
import java.io.FileOutputStream
import java.io.IOException
import java.nio.ByteOrder

/**
 * Decodes compressed audio from a TTS provider (MP3, Opus, AAC, FLAC…) to
 * 16-bit little-endian PCM with the phone's own MediaCodec, so no FFmpeg is
 * needed. Returns (sampleRate, channels); stereo output stays interleaved and
 * is mixed down in Dart.
 */
object AudioDecoder {
    fun decodeFile(inPath: String, outPath: String): Pair<Int, Int> {
        val ex = MediaExtractor()
        ex.setDataSource(inPath)
        var track = -1
        var fmt: MediaFormat? = null
        for (i in 0 until ex.trackCount) {
            val f = ex.getTrackFormat(i)
            if ((f.getString(MediaFormat.KEY_MIME) ?: "").startsWith("audio/")) {
                track = i
                fmt = f
                break
            }
        }
        if (track < 0 || fmt == null) {
            ex.release()
            throw IOException("No audio track found")
        }
        ex.selectTrack(track)
        val mime = fmt.getString(MediaFormat.KEY_MIME)!!
        var rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        var channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        if (Build.VERSION.SDK_INT >= 24) fmt.setInteger(MediaFormat.KEY_PCM_ENCODING, AudioFormat.ENCODING_PCM_16BIT)

        val codec = MediaCodec.createDecoderByType(mime)
        var floatOut = false
        try {
            codec.configure(fmt, null, null, 0)
            codec.start()
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var outputDone = false
            var idle = 0
            BufferedOutputStream(FileOutputStream(outPath)).use { os ->
                while (!outputDone) {
                    if (!inputDone) {
                        val ii = codec.dequeueInputBuffer(10000)
                        if (ii >= 0) {
                            val buf = codec.getInputBuffer(ii)!!
                            val n = ex.readSampleData(buf, 0)
                            if (n < 0) {
                                codec.queueInputBuffer(ii, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                                inputDone = true
                            } else {
                                codec.queueInputBuffer(ii, 0, n, ex.sampleTime, 0)
                                ex.advance()
                            }
                        }
                    }
                    val oi = codec.dequeueOutputBuffer(info, 10000)
                    if (oi >= 0) {
                        idle = 0
                        val ob = codec.getOutputBuffer(oi)!!
                        if (info.size > 0) {
                            ob.position(info.offset)
                            ob.limit(info.offset + info.size)
                            if (floatOut) {
                                val fb = ob.order(ByteOrder.LITTLE_ENDIAN).asFloatBuffer()
                                val bytes = ByteArray(fb.remaining() * 2)
                                var j = 0
                                while (fb.hasRemaining()) {
                                    val s = (fb.get().coerceIn(-1f, 1f) * 32767f).toInt()
                                    bytes[j++] = (s and 0xff).toByte()
                                    bytes[j++] = ((s shr 8) and 0xff).toByte()
                                }
                                os.write(bytes)
                            } else {
                                val bytes = ByteArray(info.size)
                                ob.get(bytes)
                                os.write(bytes)
                            }
                        }
                        codec.releaseOutputBuffer(oi, false)
                        if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) outputDone = true
                    } else if (oi == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val of = codec.outputFormat
                        rate = of.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        channels = of.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        if (Build.VERSION.SDK_INT >= 24 && of.containsKey(MediaFormat.KEY_PCM_ENCODING)) {
                            floatOut = of.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                        }
                    } else if (inputDone) {
                        // Some decoders never flag the end: give up after ~5 s of silence.
                        if (++idle > 500) outputDone = true
                    }
                }
            }
        } finally {
            try { codec.stop() } catch (_: Exception) {}
            codec.release()
            ex.release()
        }
        return Pair(rate, channels)
    }
}
