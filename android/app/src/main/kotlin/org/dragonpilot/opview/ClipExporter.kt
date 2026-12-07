package org.dragonpilot.opview

// Export to Videos (design: claude/riview-export-to-videos-design.md).
//
// ClipExporter: a "Camera + drive data" clip with its overlay drawn into the video. Dart drives it
// a frame at a time: for each output frame it draws the overlay (DriveReplay into an offscreen
// AugmentedRoadView, clip_export.dart) and hands over the RGBA pixels and where the camera image
// goes. Here, on a thread of our own, the clip is decoded up to that time into a SurfaceTexture,
// and the camera frame and then the overlay (premultiplied alpha) are drawn with GLES into a
// MediaCodec H.264 encoder's input surface, muxed into an mp4 in the cache. Videos then copies it
// into Android's Videos (MediaStore, Movies/RiView) and answers whether an export is still there.

import android.content.ContentValues
import android.content.Context
import android.graphics.SurfaceTexture
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import android.net.Uri
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.provider.MediaStore
import android.util.Log
import android.view.Surface
import org.webrtc.EglBase
import org.webrtc.GlRectDrawer
import java.io.File
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

private const val XTAG = "RiViewExport"

/** where the camera image goes in the output frame, in output pixels from the top left */
data class VideoRect(val x: Int, val y: Int, val w: Int, val h: Int)

class ClipExporter(
    private val src: File,
    private val out: File,
    private val outW: Int,
    private val outH: Int,
    private val fps: Int,
) {
    private val thread = HandlerThread("RiViewExport").apply { start() }
    private val handler = Handler(thread.looper)
    // the decoder's "frame ready" arrives here, while the export thread waits for it
    private val frames = HandlerThread("RiViewExportFrames").apply { start() }

    private var extractor: MediaExtractor? = null
    private var decoder: MediaCodec? = null
    private var encoder: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var muxTrack = -1
    private var muxStarted = false
    private var egl: EglBase? = null
    private var drawer: GlRectDrawer? = null
    private var oesTex = 0
    private var overlayTex = 0
    private var overlayW = 0
    private var overlayH = 0
    private var overlayBuf: ByteBuffer? = null
    private var surfaceTexture: SurfaceTexture? = null
    private var decoderSurface: Surface? = null
    private val texMatrix = FloatArray(16)
    private var srcW = 0
    private var srcH = 0

    private val frameLock = Object()
    private var frameReady = false

    // the decoder's output not yet shown (its time is after the frame being drawn)
    private var heldIndex = -1
    private var heldPtsUs = 0L
    private var firstPtsUs = -1L
    private var inputDone = false
    private var decoderDone = false
    private var haveTex = false
    private var lastPtsNs = -1L

    // texture rows come top first; GL's t runs bottom up
    private val flip = floatArrayOf(1f, 0f, 0f, 0f, 0f, -1f, 0f, 0f, 0f, 0f, 1f, 0f, 0f, 1f, 0f, 1f)

    /** run [block] on the export thread, then [done] with what it returned or threw */
    fun <T> post(block: () -> T, done: (Result<T>) -> Unit) {
        handler.post { done(runCatching(block)) }
    }

    fun begin() {
        val ex = MediaExtractor()
        extractor = ex
        ex.setDataSource(src.absolutePath)
        var track = -1
        for (i in 0 until ex.trackCount) {
            val mime = ex.getTrackFormat(i).getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("video/")) {
                track = i
                break
            }
        }
        if (track < 0) throw IOException("no video in ${src.name}")
        ex.selectTrack(track)
        val inFormat = ex.getTrackFormat(track)
        srcW = inFormat.getInteger(MediaFormat.KEY_WIDTH)
        srcH = inFormat.getInteger(MediaFormat.KEY_HEIGHT)

        val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, outW, outH).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, if (outH > 720) 10_000_000 else 6_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, fps)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
        }
        val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        enc.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        val input = enc.createInputSurface()
        enc.start()
        encoder = enc

        val e = EglBase.create(null, EglBase.CONFIG_RECORDABLE)
        e.createSurface(input)
        e.makeCurrent()
        egl = e
        drawer = GlRectDrawer()

        val ids = IntArray(2)
        GLES20.glGenTextures(2, ids, 0)
        oesTex = ids[0]
        overlayTex = ids[1]
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTex)
        texParams(GLES11Ext.GL_TEXTURE_EXTERNAL_OES)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, overlayTex)
        texParams(GLES20.GL_TEXTURE_2D)

        val st = SurfaceTexture(oesTex)
        st.setOnFrameAvailableListener({
            synchronized(frameLock) {
                frameReady = true
                frameLock.notifyAll()
            }
        }, Handler(frames.looper))
        surfaceTexture = st
        val s = Surface(st)
        decoderSurface = s
        val dec = MediaCodec.createDecoderByType(inFormat.getString(MediaFormat.KEY_MIME)!!)
        dec.configure(inFormat, s, null, 0)
        dec.start()
        decoder = dec

        out.parentFile?.mkdirs()
        if (out.exists()) out.delete()
        muxer = MediaMuxer(out.absolutePath, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        Log.i(XTAG, "export ${src.name} ${srcW}x$srcH -> ${outW}x$outH @$fps")
    }

    private fun texParams(target: Int) {
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(target, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
    }

    /** one output frame at [tUs] from the clip's start: the camera into [rect], [rgba] over it */
    fun frame(tUs: Long, rect: VideoRect, rgba: ByteArray?, w: Int, h: Int) {
        advanceTo(tUs)
        GLES20.glViewport(0, 0, outW, outH)
        GLES20.glClearColor(0f, 0f, 0f, 1f)
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        val d = drawer!!
        if (haveTex && rect.w > 0 && rect.h > 0) {
            d.drawOes(oesTex, texMatrix, srcW, srcH, rect.x, outH - rect.y - rect.h, rect.w, rect.h)
        }
        if (rgba != null && w > 0 && h > 0 && rgba.size >= w * h * 4) {
            uploadOverlay(rgba, w, h)
            GLES20.glViewport(0, 0, outW, outH)
            GLES20.glEnable(GLES20.GL_BLEND)
            GLES20.glBlendFunc(GLES20.GL_ONE, GLES20.GL_ONE_MINUS_SRC_ALPHA)
            d.drawRgb(overlayTex, flip, w, h, 0, 0, outW, outH)
            GLES20.glDisable(GLES20.GL_BLEND)
        }
        val pts = maxOf(tUs * 1000, lastPtsNs + 1_000_000)
        egl!!.swapBuffers(pts)
        lastPtsNs = pts
        drain(false)
    }

    private fun uploadOverlay(rgba: ByteArray, w: Int, h: Int) {
        var buf = overlayBuf
        if (buf == null || buf.capacity() < w * h * 4) {
            buf = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.nativeOrder())
            overlayBuf = buf
        }
        buf!!.clear()
        buf.put(rgba, 0, w * h * 4)
        buf.position(0)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, overlayTex)
        GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
        if (w != overlayW || h != overlayH) {
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, w, h, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
            overlayW = w
            overlayH = h
        } else {
            GLES20.glTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, w, h, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
        }
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
    }

    /** decode until the frame shown is the last one at or before [tUs] (half a frame of slack) */
    private fun advanceTo(tUs: Long) {
        val dec = decoder ?: return
        val info = MediaCodec.BufferInfo()
        val slack = 500_000L / fps
        var idle = 0
        while (true) {
            if (heldIndex >= 0) {
                if (haveTex && heldPtsUs > tUs + slack) return
                show(dec, heldIndex)
                heldIndex = -1
                continue
            }
            if (decoderDone) return
            feed(dec)
            val i = dec.dequeueOutputBuffer(info, 10_000)
            if (i >= 0) {
                idle = 0
                val eos = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (info.size > 0) {
                    if (firstPtsUs < 0) firstPtsUs = info.presentationTimeUs
                    heldIndex = i
                    heldPtsUs = info.presentationTimeUs - firstPtsUs
                } else {
                    dec.releaseOutputBuffer(i, false)
                }
                if (eos) decoderDone = true
            } else if (++idle > 300) {
                throw IOException("the clip stopped decoding")  // about 3 s with nothing
            }
        }
    }

    private fun feed(dec: MediaCodec) {
        if (inputDone) return
        val ex = extractor ?: return
        val i = dec.dequeueInputBuffer(0)
        if (i < 0) return
        val buf = dec.getInputBuffer(i) ?: return
        val n = ex.readSampleData(buf, 0)
        if (n < 0) {
            dec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            inputDone = true
        } else {
            dec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
            ex.advance()
        }
    }

    /** render decoder output [index] into our texture and wait for it */
    private fun show(dec: MediaCodec, index: Int) {
        synchronized(frameLock) { frameReady = false }
        dec.releaseOutputBuffer(index, true)
        synchronized(frameLock) {
            val until = System.currentTimeMillis() + 2500
            while (!frameReady) {
                val left = until - System.currentTimeMillis()
                if (left <= 0) throw IOException("no frame from the decoder")
                frameLock.wait(left)
            }
        }
        val st = surfaceTexture!!
        st.updateTexImage()
        st.getTransformMatrix(texMatrix)
        haveTex = true
    }

    private fun drain(end: Boolean) {
        val enc = encoder ?: return
        val info = MediaCodec.BufferInfo()
        var waited = 0
        while (true) {
            val i = enc.dequeueOutputBuffer(info, if (end) 10_000 else 0)
            when {
                i == MediaCodec.INFO_TRY_AGAIN_LATER -> {
                    if (!end || ++waited > 500) return
                }
                i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> {
                    val m = muxer!!
                    muxTrack = m.addTrack(enc.outputFormat)
                    m.start()
                    muxStarted = true
                }
                i >= 0 -> {
                    val buf = enc.getOutputBuffer(i)
                    val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                    if (buf != null && !config && info.size > 0 && muxStarted) {
                        buf.position(info.offset)
                        buf.limit(info.offset + info.size)
                        muxer!!.writeSampleData(muxTrack, buf, info)
                    }
                    enc.releaseOutputBuffer(i, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
            }
        }
    }

    /** finish the mp4; false when no frame made it in */
    fun finish(): Boolean {
        val enc = encoder ?: return false
        enc.signalEndOfInputStream()
        drain(true)
        val ok = muxStarted
        release()
        return ok
    }

    /** stop and let go of everything (also after a failure or Cancel) */
    fun release() {
        try { decoder?.stop() } catch (_: Exception) {}
        try { decoder?.release() } catch (_: Exception) {}
        decoder = null
        try { encoder?.stop() } catch (_: Exception) {}
        try { encoder?.release() } catch (_: Exception) {}
        encoder = null
        try { if (muxStarted) muxer?.stop() } catch (_: Exception) {}
        try { muxer?.release() } catch (_: Exception) {}
        muxer = null
        muxStarted = false
        try { extractor?.release() } catch (_: Exception) {}
        extractor = null
        try { drawer?.release() } catch (_: Exception) {}
        drawer = null
        try {
            if (oesTex != 0 || overlayTex != 0) GLES20.glDeleteTextures(2, intArrayOf(oesTex, overlayTex), 0)
        } catch (_: Exception) {}
        oesTex = 0
        overlayTex = 0
        try { decoderSurface?.release() } catch (_: Exception) {}
        decoderSurface = null
        try { surfaceTexture?.release() } catch (_: Exception) {}
        surfaceTexture = null
        try { egl?.release() } catch (_: Exception) {}
        egl = null
    }

    /** after release(): stop the threads */
    fun quit() {
        thread.quitSafely()
        frames.quitSafely()
    }
}

/** Android's Videos: Movies/RiView through MediaStore */
object Videos {
    const val FOLDER = "RiView"

    /** whether saving needs WRITE_EXTERNAL_STORAGE (Android 9 and older) */
    val needsPermission: Boolean get() = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q

    /** copy [src] into Videos as [name] (an .mp4); returns its content uri */
    fun save(ctx: Context, src: File, name: String): Uri {
        val cr = ctx.contentResolver
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
                put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_MOVIES}/$FOLDER")
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val uri = cr.insert(MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values)
                ?: throw IOException("Videos refused the file")
            try {
                (cr.openOutputStream(uri) ?: throw IOException("can't write to Videos")).use { o ->
                    src.inputStream().use { it.copyTo(o, 1 shl 16) }
                }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                cr.update(uri, values, null, null)
            } catch (e: Exception) {
                try { cr.delete(uri, null, null) } catch (_: Exception) {}
                throw e
            }
            return uri
        }
        @Suppress("DEPRECATION")
        val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_MOVIES), FOLDER)
        dir.mkdirs()
        val base = name.removeSuffix(".mp4")
        var f = File(dir, "$base.mp4")
        var n = 1
        while (f.exists()) f = File(dir, "$base (${n++}).mp4")
        src.copyTo(f)
        val values = ContentValues().apply {
            @Suppress("DEPRECATION")
            put(MediaStore.MediaColumns.DATA, f.absolutePath)
            put(MediaStore.MediaColumns.DISPLAY_NAME, f.name)
            put(MediaStore.MediaColumns.TITLE, f.nameWithoutExtension)
            put(MediaStore.MediaColumns.MIME_TYPE, "video/mp4")
        }
        return cr.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)
            ?: Uri.fromFile(f)
    }

    /** whether [uri] (from save) is still in Videos: deleted from the Gallery app, it isn't */
    fun exists(ctx: Context, uri: String): Boolean = try {
        val u = Uri.parse(uri)
        if (u.scheme == "file") {
            File(u.path ?: "").exists()
        } else {
            ctx.contentResolver.query(u, arrayOf(MediaStore.MediaColumns._ID), null, null, null)?.use { it.count > 0 } ?: false
        }
    } catch (e: Exception) {
        false
    }
}
