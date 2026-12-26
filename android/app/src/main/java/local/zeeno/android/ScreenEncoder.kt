package local.zeeno.android

import android.content.Context
import android.graphics.SurfaceTexture
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.opengl.EGL14
import android.opengl.EGLExt
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.GLSurfaceView
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.util.DisplayMetrics
import android.view.Surface
import android.view.WindowManager
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.ArrayDeque
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean

class EncodedFrame(val data: ByteArray, val keyframe: Boolean)

class EncoderStats(val framesSent: Long, val bytesSent: Long, val lastFrameAgeMs: Long)

interface FrameSource {
    fun configure(width: Int, height: Int, fps: Int, bitrate: Int)
    fun start()
    fun isStarted(): Boolean
    fun pollFrame(timeoutMs: Long): EncodedFrame?
    fun requestKeyFrame()
    fun release()
}

class ScreenEncoder(
    private val context: Context,
    private val projection: MediaProjection,
    private val outWidth: Int,
    private val outHeight: Int,
    private val log: (String) -> Unit,
    private val onFatal: (String) -> Unit = {}
) : FrameSource {

    @Volatile private var targetFps: Int = 30
    @Volatile private var targetBitrate: Int = 2_500_000
    @Volatile private var running: Boolean = false
    @Volatile private var drawingEnabled: Boolean = false
    @Volatile private var fatalReported: AtomicBoolean = AtomicBoolean(false)
    @Volatile private var sps: ByteArray = ByteArray(0)
    @Volatile private var pps: ByteArray = ByteArray(0)

    private val queueLock = Object()
    private val queue = ArrayDeque<EncodedFrame>()
    private val framesSent = AtomicBoolean(false)
    @Volatile private var sentCount: Long = 0
    @Volatile private var bytesCount: Long = 0
    @Volatile private var lastFrameAt: Long = 0

    private var codec: MediaCodec? = null
    private var inputSurface: Surface? = null
    private var virtualDisplay: VirtualDisplay? = null
    private var renderer: GlRenderer? = null
    private var outputThread: Thread? = null
    private var renderThread: Thread? = null
    private var captureWidth = 1280
    private var captureHeight = 576

    override fun configure(width: Int, height: Int, fps: Int, bitrate: Int) {
        if (running) return
        targetFps = fps.coerceIn(15, 30)
        targetBitrate = bitrate.coerceIn(1_000_000, 4_000_000)
        log("编码计划：$outWidth×$outHeight · $targetFps FPS · ${targetBitrate / 1000} kbps")
    }

    override fun isStarted(): Boolean = running

    @Synchronized
    override fun start() {
        if (running) return
        fatalReported.set(false)
        val metrics = DisplayMetrics()
        val windowManager = context.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        @Suppress("DEPRECATION")
        windowManager.defaultDisplay.getRealMetrics(metrics)
        val realW = metrics.widthPixels.coerceAtLeast(1)
        val realH = metrics.heightPixels.coerceAtLeast(1)
        if (realW >= realH) {
            captureWidth = 1280
            captureHeight = align16((captureWidth.toLong() * realH / realW).toInt()).coerceAtLeast(360)
        } else {
            captureHeight = 1280
            captureWidth = align16((captureHeight.toLong() * realW / realH).toInt()).coerceAtLeast(360)
        }

        var createdCodec: MediaCodec? = null
        try {
            createdCodec = tryCreateCodec(withProfile = true)
            if (createdCodec == null) {
                createdCodec = tryCreateCodec(withProfile = false)
            }
            val encoderCodec = createdCodec ?: throw IllegalStateException("没有可用的 H.264 编码器")
            val surface = encoderCodec.createInputSurface()
            encoderCodec.start()
            codec = encoderCodec
            inputSurface = surface

            synchronized(queueLock) {
                queue.clear()
                framesSent.set(false)
                sentCount = 0
                bytesCount = 0
                lastFrameAt = 0
            }
            running = true

            val glReady = CountDownLatch(1)
            var glFailure: Throwable? = null
            renderThread = Thread({
                try {
                    val r = GlRenderer(surface, captureWidth, captureHeight, outWidth, outHeight) { log(it) }
                    renderer = r
                    glReady.countDown()
                    while (running && !drawingEnabled) SystemClock.sleep(2)
                    if (!running) return@Thread
                    var next = System.nanoTime()
                    while (running) {
                        val now = System.nanoTime()
                        if (now < next) {
                            SystemClock.sleep(1)
                            continue
                        }
                        try {
                            r.drawFrame(now)
                        } catch (t: Throwable) {
                            if (running) fail("GL 渲染失败：${t.message ?: t.javaClass.simpleName}")
                            break
                        }
                        next += 33_333_333L
                        if (next < now) next = now + 33_333_333L
                    }
                } catch (t: Throwable) {
                    glFailure = t
                    glReady.countDown()
                    if (running) fail("GL 初始化失败：${t.message ?: t.javaClass.simpleName}")
                }
            }, "ZeenoGl").apply { start() }

            if (!glReady.await(3, TimeUnit.SECONDS)) {
                throw IllegalStateException("GL 初始化超时")
            }
            val preparedRenderer = renderer ?: throw IllegalStateException(
                "GL 初始化失败：${glFailure?.message ?: "unknown"}"
            )

            outputThread = Thread({ codecOutputLoop(encoderCodec) }, "ZeenoEnc").apply { start() }

            virtualDisplay = projection.createVirtualDisplay(
                "ZeenoCastCapture",
                captureWidth,
                captureHeight,
                160,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                preparedRenderer.creatorSurface,
                null,
                null
            ) ?: throw IllegalStateException("createVirtualDisplay 返回 null")
            drawingEnabled = true
            log("采集 ${captureWidth}×$captureHeight → 编码 ${outWidth}×$outHeight · ${targetFps} FPS · ${targetBitrate / 1000} kbps")
            CastStatus.log("屏幕采集已启动")
        } catch (t: Throwable) {
            running = false
            drawingEnabled = false
            releaseInternal()
            throw t
        }
    }

    private fun tryCreateCodec(withProfile: Boolean): MediaCodec? {
        var c: MediaCodec? = null
        return try {
            c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            val format = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, outWidth, outHeight)
            format.setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            format.setInteger(MediaFormat.KEY_BIT_RATE, targetBitrate)
            format.setInteger(MediaFormat.KEY_FRAME_RATE, targetFps)
            format.setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            if (withProfile) {
                format.setInteger(MediaFormat.KEY_PROFILE, MediaCodecInfo.CodecProfileLevel.AVCProfileBaseline)
                format.setInteger(MediaFormat.KEY_LEVEL, MediaCodecInfo.CodecProfileLevel.AVCLevel31)
            }
            if (Build.VERSION.SDK_INT >= 29) {
                format.setInteger("prepend-sps-pps-to-idr-frames", 1)
            }
            c.configure(format, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            c
        } catch (t: Throwable) {
            log("编码器配置${if (withProfile) "(Baseline)" else "(默认)"}失败：${t.message ?: t.javaClass.simpleName}")
            try { c?.release() } catch (_: Throwable) {}
            null
        }
    }

    private fun codecOutputLoop(c: MediaCodec) {
        val info = MediaCodec.BufferInfo()
        while (running) {
            val index = try {
                c.dequeueOutputBuffer(info, 10_000)
            } catch (t: Throwable) {
                if (running) fail("编码器输出异常：${t.message ?: t.javaClass.simpleName}")
                break
            }
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                cacheFormatParameterSets(c.outputFormat)
                continue
            }
            if (index == MediaCodec.INFO_TRY_AGAIN_LATER || index == MediaCodec.INFO_OUTPUT_BUFFERS_CHANGED || index < 0) {
                continue
            }
            try {
                val buffer = c.getOutputBuffer(index)
                if (buffer != null && info.size > 0) {
                    buffer.position(info.offset)
                    buffer.limit(info.offset + info.size)
                    val raw = ByteArray(info.size)
                    buffer.get(raw)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG) != 0) {
                        cacheParameterSets(normalizeAnnexB(raw))
                    } else {
                        val annexB = normalizeAnnexB(raw)
                        if (annexB.isNotEmpty()) {
                            val hasSps = containsNalType(annexB, 7)
                            val hasPps = containsNalType(annexB, 8)
                            if (hasSps || hasPps) cacheParameterSets(annexB)
                            val isKey = (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME) != 0 || containsNalType(annexB, 5)
                            val payload = if (isKey && !(hasSps && hasPps)) {
                                prependParameterSets(annexB)
                            } else {
                                annexB
                            }
                            if (isKey && !containsNalType(payload, 7)) {
                                log("关键帧缺少 SPS，仪表可能无法解码")
                            }
                            enqueueFrame(EncodedFrame(payload, isKey))
                        }
                    }
                }
            } catch (t: Throwable) {
                if (running) log("读取编码帧失败：${t.message ?: t.javaClass.simpleName}")
            } finally {
                try { c.releaseOutputBuffer(index, false) } catch (_: Throwable) {}
            }
        }
    }

    private fun cacheFormatParameterSets(format: MediaFormat) {
        for (key in listOf("csd-0", "csd-1")) {
            val buffer = format.getByteBuffer(key) ?: continue
            val bytes = ByteArray(buffer.remaining())
            buffer.get(bytes)
            cacheParameterSets(normalizeAnnexB(bytes))
        }
    }

    private fun cacheParameterSets(data: ByteArray) {
        for ((start, end, type) in nalRanges(data)) {
            if (type == 7 && end > start) {
                sps = byteArrayOf(0, 0, 0, 1) + data.copyOfRange(start, end)
            } else if (type == 8 && end > start) {
                pps = byteArrayOf(0, 0, 0, 1) + data.copyOfRange(start, end)
            }
        }
    }

    private fun prependParameterSets(data: ByteArray): ByteArray {
        val parameterSets = sps + pps
        if (parameterSets.isEmpty()) return data
        return parameterSets + data
    }

    private fun enqueueFrame(frame: EncodedFrame) {
        synchronized(queueLock) {
            if (!running) return
            while (queue.size >= 6) queue.removeFirst()
            queue.addLast(frame)
            queueLock.notifyAll()
        }
    }

    override fun pollFrame(timeoutMs: Long): EncodedFrame? {
        synchronized(queueLock) {
            val deadline = SystemClock.uptimeMillis() + timeoutMs
            while (queue.isEmpty() && running) {
                val remaining = deadline - SystemClock.uptimeMillis()
                if (remaining <= 0) break
                try {
                    queueLock.wait(remaining)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    break
                }
            }
            if (queue.isEmpty()) return null
            val frame = queue.removeFirst()
            sentCount++
            bytesCount += frame.data.size
            lastFrameAt = SystemClock.uptimeMillis()
            return frame
        }
    }

    override fun requestKeyFrame() {
        val c = codec ?: return
        if (!running) return
        try {
            val params = Bundle()
            params.putInt(MediaCodec.PARAMETER_KEY_REQUEST_SYNC_FRAME, 0)
            c.setParameters(params)
        } catch (_: Throwable) {
        }
    }

    override fun release() {
        running = false
        drawingEnabled = false
        synchronized(queueLock) {
            queue.clear()
            queueLock.notifyAll()
        }
        releaseInternal()
    }

    @Synchronized
    private fun releaseInternal() {
        val render = renderThread
        renderThread = null
        val output = outputThread
        outputThread = null
        try { virtualDisplay?.release() } catch (_: Throwable) {}
        virtualDisplay = null
        try { renderer?.release() } catch (_: Throwable) {}
        renderer = null
        try { inputSurface?.release() } catch (_: Throwable) {}
        inputSurface = null
        try { codec?.stop() } catch (_: Throwable) {}
        try { codec?.release() } catch (_: Throwable) {}
        codec = null
        try { output?.join(400) } catch (_: Throwable) {}
        try { render?.join(400) } catch (_: Throwable) {}
    }

    private fun fail(message: String) {
        if (fatalReported.compareAndSet(false, true)) {
            log(message)
            onFatal(message)
        }
    }

    private fun align16(value: Int): Int = ((value + 8) / 16) * 16

    // ---------------- H.264 Annex B helpers ----------------

    private fun normalizeAnnexB(data: ByteArray): ByteArray {
        if (data.isEmpty()) return data
        if (data.size >= 4 && data[0] == 0.toByte() && data[1] == 0.toByte() &&
            (data[2] == 1.toByte() || (data[2] == 0.toByte() && data[3] == 1.toByte()))
        ) {
            return data
        }
        return try {
            val out = ByteArrayOutputStream()
            var i = 0
            var ok = true
            while (i + 4 <= data.size) {
                val length = ((data[i].toInt() and 0xFF) shl 24) or
                    ((data[i + 1].toInt() and 0xFF) shl 16) or
                    ((data[i + 2].toInt() and 0xFF) shl 8) or
                    (data[i + 3].toInt() and 0xFF)
                if (length <= 0 || i + 4 + length > data.size) {
                    ok = false
                    break
                }
                out.write(byteArrayOf(0, 0, 0, 1))
                out.write(data, i + 4, length)
                i += 4 + length
            }
            if (ok && i == data.size && out.size() > 0) out.toByteArray() else data
        } catch (_: Throwable) {
            data
        }
    }

    /** 返回每个 NAL 的 (payloadStart, payloadEnd, nalType)。 */
    private fun nalRanges(data: ByteArray): List<Triple<Int, Int, Int>> {
        val result = ArrayList<Triple<Int, Int, Int>>()
        var i = 0
        var currentStart = -1
        var currentType = 0
        while (i + 2 < data.size) {
            if (data[i] == 0.toByte() && data[i + 1] == 0.toByte() && data[i + 2] == 1.toByte()) {
                val header = i + 3
                if (currentStart >= 0 && header > currentStart) {
                    result.add(Triple(currentStart, i, currentType))
                }
                if (header < data.size) {
                    currentStart = header
                    currentType = data[header].toInt() and 0x1F
                } else {
                    currentStart = -1
                }
                i = header + 1
            } else {
                i++
            }
        }
        if (currentStart >= 0 && currentStart < data.size) {
            result.add(Triple(currentStart, data.size, currentType))
        }
        return result
    }

    private fun containsNalType(data: ByteArray, type: Int): Boolean {
        return nalRanges(data).any { it.third == type }
    }

    // ---------------- OpenGL ES 等比缩放 ----------------

    private class GlRenderer(
        encoderSurface: Surface,
        private val srcWidth: Int,
        private val srcHeight: Int,
        private val dstWidth: Int,
        private val dstHeight: Int,
        private val log: (String) -> Unit
    ) {
        private var eglDisplay: android.opengl.EGLDisplay = EGL14.EGL_NO_DISPLAY
        private var eglContext: android.opengl.EGLContext = EGL14.EGL_NO_CONTEXT
        private var eglSurface: android.opengl.EGLSurface = EGL14.EGL_NO_SURFACE
        private val surfaceTexture: SurfaceTexture
        val creatorSurface: Surface
        private val textureId: Int
        private val program: Int
        private val positionLocation: Int
        private val texCoordLocation: Int
        private val stMatrixLocation: Int
        private val positionBuffer: FloatBuffer
        private val texCoordBuffer: FloatBuffer
        private val stMatrix = FloatArray(16)

        init {
            eglDisplay = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            if (eglDisplay == EGL14.EGL_NO_DISPLAY) throw IllegalStateException("eglGetDisplay 失败")
            val version = IntArray(2)
            if (!EGL14.eglInitialize(eglDisplay, version, 0, version, 1)) {
                throw IllegalStateException("eglInitialize 失败")
            }
            val configAttribs = intArrayOf(
                EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                EGL14.EGL_RED_SIZE, 8,
                EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8,
                EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT,
                EGL14.EGL_NONE
            )
            val configs = arrayOfNulls<android.opengl.EGLConfig>(1)
            val numConfigs = IntArray(1)
            if (!EGL14.eglChooseConfig(eglDisplay, configAttribs, 0, configs, 0, 1, numConfigs, 0) || numConfigs[0] <= 0) {
                throw IllegalStateException("eglChooseConfig 失败")
            }
            val config = configs[0] ?: throw IllegalStateException("eglChooseConfig 无配置")
            eglContext = EGL14.eglCreateContext(
                eglDisplay, config, EGL14.EGL_NO_CONTEXT,
                intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE), 0
            )
            if (eglContext == EGL14.EGL_NO_CONTEXT) throw IllegalStateException("eglCreateContext 失败")
            eglSurface = EGL14.eglCreateWindowSurface(
                eglDisplay, config, encoderSurface,
                intArrayOf(EGL14.EGL_NONE), 0
            )
            if (eglSurface == EGL14.EGL_NO_SURFACE) throw IllegalStateException("eglCreateWindowSurface 失败")
            if (!EGL14.eglMakeCurrent(eglDisplay, eglSurface, eglSurface, eglContext)) {
                throw IllegalStateException("eglMakeCurrent 失败")
            }

            val textures = IntArray(1)
            GLES20.glGenTextures(1, textures, 0)
            textureId = textures[0]
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)

            surfaceTexture = SurfaceTexture(textureId)
            surfaceTexture.setDefaultBufferSize(srcWidth, srcHeight)
            creatorSurface = Surface(surfaceTexture)

            val vertexShader = compileShader(
                GLES20.GL_VERTEX_SHADER,
                """
                attribute vec4 aPosition;
                attribute vec4 aTexCoord;
                uniform mat4 uSTMatrix;
                varying vec2 vTexCoord;
                void main() {
                    gl_Position = aPosition;
                    vTexCoord = (uSTMatrix * aTexCoord).xy;
                }
                """.trimIndent()
            )
            val fragmentShader = compileShader(
                GLES20.GL_FRAGMENT_SHADER,
                """
                #extension GL_OES_EGL_image_external : require
                precision mediump float;
                varying vec2 vTexCoord;
                uniform samplerExternalOES sTexture;
                void main() {
                    gl_FragColor = texture2D(sTexture, vTexCoord);
                }
                """.trimIndent()
            )
            program = GLES20.glCreateProgram()
            GLES20.glAttachShader(program, vertexShader)
            GLES20.glAttachShader(program, fragmentShader)
            GLES20.glLinkProgram(program)
            val linked = IntArray(1)
            GLES20.glGetProgramiv(program, GLES20.GL_LINK_STATUS, linked, 0)
            if (linked[0] == 0) {
                throw IllegalStateException("GL program 链接失败：${GLES20.glGetProgramInfoLog(program)}")
            }
            GLES20.glDeleteShader(vertexShader)
            GLES20.glDeleteShader(fragmentShader)

            positionLocation = GLES20.glGetAttribLocation(program, "aPosition")
            texCoordLocation = GLES20.glGetAttribLocation(program, "aTexCoord")
            stMatrixLocation = GLES20.glGetUniformLocation(program, "uSTMatrix")
            val texUniform = GLES20.glGetUniformLocation(program, "sTexture")
            if (positionLocation < 0 || texCoordLocation < 0 || stMatrixLocation < 0 || texUniform < 0) {
                throw IllegalStateException("GL shader 属性/Uniform 获取失败")
            }

            val srcAspect = srcWidth.toFloat() / srcHeight.toFloat()
            val dstAspect = dstWidth.toFloat() / dstHeight.toFloat()
            val scaleX: Float
            val scaleY: Float
            if (srcAspect > dstAspect) {
                scaleX = 1f
                scaleY = dstAspect / srcAspect
            } else {
                scaleX = srcAspect / dstAspect
                scaleY = 1f
            }
            val positions = floatArrayOf(
                -scaleX, -scaleY,
                scaleX, -scaleY,
                -scaleX, scaleY,
                scaleX, scaleY
            )
            val texCoords = floatArrayOf(
                0f, 0f,
                1f, 0f,
                0f, 1f,
                1f, 1f
            )
            positionBuffer = ByteBuffer.allocateDirect(positions.size * 4)
                .order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(positions); position(0) }
            texCoordBuffer = ByteBuffer.allocateDirect(texCoords.size * 4)
                .order(ByteOrder.nativeOrder()).asFloatBuffer().apply { put(texCoords); position(0) }
            GLES20.glUseProgram(program)
            GLES20.glUniform1i(texUniform, 0)
            GLES20.glViewport(0, 0, dstWidth, dstHeight)
            log("GL 等比渲染 ${srcWidth}×${srcHeight} → ${dstWidth}×${dstHeight}")
        }

        fun drawFrame(presentationTimeNanos: Long) {
            surfaceTexture.updateTexImage()
            surfaceTexture.getTransformMatrix(stMatrix)
            GLES20.glViewport(0, 0, dstWidth, dstHeight)
            GLES20.glClearColor(0f, 0f, 0f, 1f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
            GLES20.glUseProgram(program)

            positionBuffer.position(0)
            GLES20.glEnableVertexAttribArray(positionLocation)
            GLES20.glVertexAttribPointer(positionLocation, 2, GLES20.GL_FLOAT, false, 0, positionBuffer)

            texCoordBuffer.position(0)
            GLES20.glEnableVertexAttribArray(texCoordLocation)
            GLES20.glVertexAttribPointer(texCoordLocation, 2, GLES20.GL_FLOAT, false, 0, texCoordBuffer)

            GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, textureId)
            GLES20.glUniformMatrix4fv(stMatrixLocation, 1, false, stMatrix, 0)
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GLES20.glDisableVertexAttribArray(positionLocation)
            GLES20.glDisableVertexAttribArray(texCoordLocation)

            EGLExt.eglPresentationTimeANDROID(eglDisplay, eglSurface, presentationTimeNanos)
            if (!EGL14.eglSwapBuffers(eglDisplay, eglSurface)) {
                val err = EGL14.eglGetError()
                throw IllegalStateException("eglSwapBuffers 失败：0x${Integer.toHexString(err)}")
            }
        }

        fun release() {
            try {
                EGL14.eglMakeCurrent(eglDisplay, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_SURFACE, EGL14.EGL_NO_CONTEXT)
                EGL14.eglDestroySurface(eglDisplay, eglSurface)
                EGL14.eglDestroyContext(eglDisplay, eglContext)
                EGL14.eglTerminate(eglDisplay)
            } catch (_: Throwable) {
            }
            try { surfaceTexture.release() } catch (_: Throwable) {}
            try { creatorSurface.release() } catch (_: Throwable) {}
        }

        private fun compileShader(type: Int, source: String): Int {
            val shader = GLES20.glCreateShader(type)
            if (shader == 0) throw IllegalStateException("glCreateShader 失败")
            GLES20.glShaderSource(shader, source)
            GLES20.glCompileShader(shader)
            val compiled = IntArray(1)
            GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, compiled, 0)
            if (compiled[0] == 0) {
                val info = GLES20.glGetShaderInfoLog(shader)
                GLES20.glDeleteShader(shader)
                throw IllegalStateException("shader 编译失败：$info")
            }
            return shader
        }
    }
}