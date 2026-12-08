package com.sutekihost.bookheaven

import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import java.io.BufferedOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

/**
 * PCM (16-bit little-endian, interleaved) -> AAC-LC with the platform MediaCodec encoder.
 * Output is an ADTS stream (.aac): playable on its own (play-while-generating) and
 * easy for the Dart MP4 writer to split back into raw frames.
 */
object AacEncoder {
    private val FREQS = intArrayOf(96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350)

    /** Returns (frameCount, durationMs). */
    fun encodeFile(pcmPath: String, outPath: String, sampleRate: Int, channels: Int, bitrate: Int): Pair<Int, Long> {
        val freqIdx = FREQS.indexOf(sampleRate)
        require(freqIdx >= 0) { "Unsupported sample rate $sampleRate" }

        val format = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, sampleRate, channels)
        format.setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
        format.setInteger(MediaFormat.KEY_BIT_RATE, bitrate)
        format.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16384)

        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        codec.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        codec.start()

        val tmp = File("$outPath.part")
        val input = FileInputStream(File(pcmPath))
        val output = BufferedOutputStream(FileOutputStream(tmp), 1 shl 16)
        val info = MediaCodec.BufferInfo()
        val bytesPerFrame = 2 * channels
        val readBuf = ByteArray(16384)
        var totalSamples = 0L
        var inputDone = false
        var frames = 0
        try {
            while (true) {
                if (!inputDone) {
                    val inIndex = codec.dequeueInputBuffer(10_000)
                    if (inIndex >= 0) {
                        val buf = codec.getInputBuffer(inIndex)!!
                        buf.clear()
                        var want = minOf(buf.capacity(), readBuf.size)
                        want -= want % bytesPerFrame
                        val n = readFully(input, readBuf, want)
                        val pts = totalSamples * 1_000_000L / sampleRate
                        if (n <= 0) {
                            codec.queueInputBuffer(inIndex, 0, 0, pts, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            buf.put(readBuf, 0, n)
                            codec.queueInputBuffer(inIndex, 0, n, pts, 0)
                            totalSamples += n / bytesPerFrame
                        }
                    }
                }
                val outIndex = codec.dequeueOutputBuffer(info, 10_000)
                if (outIndex >= 0) {
                    val isConfig = (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0
                    if (!isConfig && info.size > 0) {
                        val ob = codec.getOutputBuffer(outIndex)!!
                        ob.position(info.offset)
                        ob.limit(info.offset + info.size)
                        val data = ByteArray(info.size)
                        ob.get(data)
                        output.write(adtsHeader(info.size, freqIdx, channels))
                        output.write(data)
                        frames++
                    }
                    codec.releaseOutputBuffer(outIndex, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) break
                }
            }
        } finally {
            try { codec.stop() } catch (_: Exception) {}
            codec.release()
            input.close()
            output.flush()
            output.close()
        }
        val outFile = File(outPath)
        if (outFile.exists()) outFile.delete()
        if (!tmp.renameTo(outFile)) throw IllegalStateException("Could not write $outPath")
        val durationMs = frames.toLong() * 1024L * 1000L / sampleRate
        return Pair(frames, durationMs)
    }

    private fun readFully(input: FileInputStream, buf: ByteArray, len: Int): Int {
        var off = 0
        while (off < len) {
            val r = input.read(buf, off, len - off)
            if (r < 0) break
            off += r
        }
        return off
    }

    private fun adtsHeader(payloadLen: Int, freqIdx: Int, channels: Int): ByteArray {
        val fullLen = payloadLen + 7
        val profile = 2 // AAC LC
        val h = ByteArray(7)
        h[0] = 0xFF.toByte()
        h[1] = 0xF1.toByte() // MPEG-4, layer 0, no CRC
        h[2] = (((profile - 1) shl 6) or (freqIdx shl 2) or (channels shr 2)).toByte()
        h[3] = (((channels and 3) shl 6) or (fullLen shr 11)).toByte()
        h[4] = ((fullLen and 0x7FF) shr 3).toByte()
        h[5] = (((fullLen and 7) shl 5) or 0x1F).toByte()
        h[6] = 0xFC.toByte()
        return h
    }
}
