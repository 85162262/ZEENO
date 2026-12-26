package local.zeeno.android

import android.content.Context
import android.os.Build
import android.os.SystemClock
import android.util.Base64
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.EOFException
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.math.BigInteger
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.net.SocketException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.PrivateKey
import java.security.interfaces.RSAPrivateKey
import java.util.UUID
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import javax.crypto.Cipher

/**
 * 极核 Android PXC 投屏会话：
 * 10930 探针 → 仪表回连 10922 控制 / 10921 媒体 / 10920 帧通道。
 * 帧通道由仪表发 0x72 拉帧，App 回 4 字节小端长度 + H.264 Annex-B 数据。
 */
class ZeehoClient(
    private val context: Context,
    private val targetIp: String,
    private val encoder: FrameSource,
    private val log: (String) -> Unit,
    private val onStatus: (String) -> Unit,
    private val onStartCast: () -> Unit,
    private val onSessionEnded: (String) -> Unit
) {
    companion object {
        const val PORT_FRAME = 10920
        const val PORT_MEDIA = 10921
        const val PORT_CONTROL = 10922
        const val PORT_PROBE = 10930

        const val CMD_PROBE_REQUEST = 0x70000010
        const val CMD_PROBE_RESPONSE = 0x70000011
        const val CMD_CLIENT_INFO_REQUEST = 0x10010
        const val CMD_CLIENT_INFO_RESPONSE = 0x10011
        const val CMD_SERIAL_CHECK_REQUEST = 0x103e0
        const val CMD_SERIAL_CHECK_ACK = 0x103e1
        const val CMD_SERIAL_CHECK_RESULT = 0x20200
        const val CMD_UNSUPPORTED = 0x80000010.toInt()
        const val CMD_START_CAST_SIGNAL = 0x30020

        const val CMD_MEDIA_CONFIG_REQUEST = 0x10
        const val CMD_MEDIA_CONFIG_RESPONSE = 0x11
        const val CMD_MEDIA_START_REQUEST = 0x70
        const val CMD_MEDIA_START_RESPONSE = 0x71
        const val CMD_MEDIA_FRAME_REQUEST = 0x72
        const val CMD_MEDIA_INFO_REQUEST = 0x30
        const val CMD_MEDIA_INFO_RESPONSE = 0x31
        const val CMD_MEDIA_FEATURE_REQUEST = 0x60
        const val CMD_MEDIA_FEATURE_RESPONSE = 0x61
        const val CMD_MEDIA_PING = 0x40
        const val CMD_MEDIA_PONG = 0x41
    }

    private data class ControlFrame(val command: Int, val identifier: Int, val payload: ByteArray)
    private data class AuxFrame(val command: Int, val token: Int, val payload: ByteArray)

    private val running = AtomicBoolean(false)
    private val sessionLock = Object()
    private val pool = Executors.newCachedThreadPool()

    @Volatile private var endReason: String? = null
    private val servers = CopyOnWriteArrayList<ServerSocket>()

    @Volatile private var controlSocket: Socket? = null
    @Volatile private var mediaSocket: Socket? = null
    @Volatile private var frameSocket: Socket? = null

    @Volatile private var keyPair: KeyPair? = null
    private val phoneUuid: String = UUID.randomUUID().toString()

    @Volatile private var configured = false
    @Volatile private var mediaStarted = false
    @Volatile private var planFps = 30
    @Volatile private var totalFrames = 0L

    fun start() {
        if (!running.compareAndSet(false, true)) return
        pool.execute {
            var reason: String
            try {
                keyPair = generateRsaKeyPair()
                startListeners()
                probe()
                reason = waitForSession()
            } catch (t: Throwable) {
                reason = "连接失败：${t.message ?: t.javaClass.simpleName}"
                closeSessionSockets()
            }
            if (!running.get()) return@execute
            val finalReason = synchronized(sessionLock) { endReason ?: reason }.also { endReason = it }
            closeSessionSockets()
            log("会话结束：$finalReason")
            onSessionEnded(finalReason)
        }
    }

    fun close() {
        running.set(false)
        synchronized(sessionLock) {
            if (endReason == null) endReason = "已停止"
            sessionLock.notifyAll()
        }
        closeSessionSockets()
        pool.shutdownNow()
    }

    private fun startListeners() {
        for ((port, name) in listOf(
            PORT_CONTROL to "控制",
            PORT_MEDIA to "媒体",
            PORT_FRAME to "帧"
        )) {
            val server = ServerSocket()
            server.reuseAddress = true
            server.bind(InetSocketAddress(port))
            servers.add(server)
            pool.execute { acceptLoop(server, port, name) }
        }
        log("TCP 已监听 $PORT_CONTROL / $PORT_MEDIA / $PORT_FRAME，等待仪表回连")
    }

    private fun acceptLoop(server: ServerSocket, port: Int, name: String) {
        try {
            while (running.get() && endReason == null && !server.isClosed) {
                val socket = server.accept()
                try {
                    socket.tcpNoDelay = true
                } catch (_: Throwable) {
                }
                log("仪表已回连${name}通道 TCP$port")
                when (port) {
                    PORT_CONTROL -> {
                        val old = controlSocket
                        controlSocket = socket
                        closeQuietly(old)
                        onStatus("控制通道已连接，等待身份校验…")
                        pool.execute { controlLoop(socket) }
                    }
                    PORT_MEDIA -> {
                        val old = mediaSocket
                        mediaSocket = socket
                        closeQuietly(old)
                        onStatus("媒体通道已连接，等待配置…")
                        pool.execute { mediaLoop(socket) }
                    }
                    PORT_FRAME -> {
                        val old = frameSocket
                        frameSocket = socket
                        closeQuietly(old)
                        pool.execute { frameLoop(socket) }
                    }
                }
            }
        } catch (t: Throwable) {
            if (running.get() && endReason == null && !server.isClosed) {
                markEnded("监听 ${name}通道失败：${t.message ?: t.javaClass.simpleName}")
            }
        }
    }

    private fun probe() {
        val socket = Socket()
        try {
            socket.tcpNoDelay = true
            socket.connect(InetSocketAddress(targetIp, PORT_PROBE), 4000)
            socket.soTimeout = 4000
            val out = BufferedOutputStream(socket.getOutputStream())
            val input = BufferedInputStream(socket.getInputStream())
            val payload = JSONObject().apply {
                put("phoneType", "Android")
                put("packageName", context.packageName)
            }.toString().toByteArray(Charsets.UTF_8)
            writeControl(out, CMD_PROBE_REQUEST, 0, payload)
            val reply = readControl(input) ?: throw IOException("仪表在应答前关闭了探针连接")
            if (reply.command != CMD_PROBE_RESPONSE) {
                throw IOException(String.format("探针应答命令 0x%08x 不是 0x70000011", reply.command))
            }
            val text = String(reply.payload, Charsets.UTF_8).trimEnd('\u0000')
            val accepted = try {
                JSONObject(text).optBoolean("status", false)
            } catch (_: Throwable) {
                false
            }
            if (!accepted) {
                if (reply.payload.isNotEmpty() && reply.payload.all { it == 0.toByte() }) {
                    throw IOException("仪表返回 16 字节 0（模拟器可能处于 Soft_Motor 模式）")
                }
                throw IOException("仪表未接受安卓投屏请求：${text.take(100)}")
            }
            log("仪表探针应答正常（$targetIp:$PORT_PROBE）")
        } finally {
            closeQuietly(socket)
        }
    }

    private fun waitForSession(): String {
        onStatus("仪表已连接，等待回连…")
        val deadline = SystemClock.elapsedRealtime() + 20_000
        synchronized(sessionLock) {
            while (running.get() && endReason == null) {
                val ready = controlSocket != null && mediaSocket != null &&
                    frameSocket != null && mediaStarted
                if (!ready && SystemClock.elapsedRealtime() > deadline) {
                    endReason = "等待仪表回连超时，请确认仪表已打开投屏页面"
                    sessionLock.notifyAll()
                    break
                }
                try {
                    sessionLock.wait(200)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    break
                }
            }
            return endReason ?: "已停止"
        }
    }

    private fun markEnded(reason: String) {
        var first = false
        synchronized(sessionLock) {
            if (endReason == null) {
                endReason = reason
                first = true
            }
            sessionLock.notifyAll()
        }
        if (first) {
            closeSessionSockets()
            onStatus(reason)
        }
    }

    private fun closeSessionSockets() {
        for (server in servers) closeQuietly(server)
        servers.clear()
        closeQuietly(controlSocket)
        controlSocket = null
        closeQuietly(mediaSocket)
        mediaSocket = null
        closeQuietly(frameSocket)
        frameSocket = null
    }

    // ---------------- 10922 控制通道 ----------------

    private fun controlLoop(socket: Socket) {
        try {
            val input = BufferedInputStream(socket.getInputStream())
            val out = BufferedOutputStream(socket.getOutputStream())
            while (running.get() && endReason == null) {
                val frame = readControl(input) ?: throw EOFException("对端关闭")
                handleControl(frame, out)
            }
        } catch (t: Throwable) {
            if (controlSocket === socket && running.get() && endReason == null) {
                markEnded("控制通道断开：${t.message ?: t.javaClass.simpleName}")
            }
        } finally {
            closeQuietly(socket)
            if (controlSocket === socket) controlSocket = null
        }
    }

    private fun handleControl(frame: ControlFrame, out: OutputStream) {
        when (frame.command) {
            0x10010 -> {
                val objectPayload = parseJson(frame.payload)
                val huid = objectPayload.optString("HUID", objectPayload.optString("huid", ""))
                if (huid.isEmpty()) throw IOException("仪表身份请求缺少 HUID")
                val identity = buildIdentityJson(huid)
                writeControl(
                    out, CMD_CLIENT_INFO_RESPONSE, frame.identifier,
                    identity.toString().toByteArray(Charsets.UTF_8)
                )
                log("已回应安卓 RSA1024 设备身份（HUID ${huid.take(8)}…）")
            }
            0x103e0 -> {
                var sn = ""
                var clientSet = "vehicle_cast"
                try {
                    val objectPayload = parseJson(frame.payload)
                    sn = objectPayload.optString("sn", "")
                    clientSet = objectPayload.optString("client_set", "vehicle_cast")
                } catch (_: Throwable) {
                }
                writeControl(out, CMD_SERIAL_CHECK_ACK, frame.identifier, ByteArray(0))
                val ack = JSONObject().apply {
                    put("isOk", true)
                    put("errCode", 0)
                    put("errMsg", "")
                    put("id", sn)
                    put("sn", sn)
                    put("client_set", clientSet)
                }
                writeControl(
                    out, CMD_SERIAL_CHECK_RESULT, frame.identifier,
                    ack.toString().toByteArray(Charsets.UTF_8)
                )
                log("已回应序列号校验")
            }
            0x10740 -> {
                writeControl(out, 0x10741, frame.identifier, ByteArray(0))
            }
            CMD_START_CAST_SIGNAL -> {
                log("收到仪表开始投屏信号（0x30020）")
                pool.execute { onStartCast() }
            }
            0x10000, 0x20000, 0x10690, 0x10780, 0x70000000 -> {
                writeControl(out, frame.command + 1, frame.identifier, ByteArray(0))
            }
            CMD_UNSUPPORTED -> {
                log("仪表报告某项控制命令不支持")
            }
            else -> {
                log(String.format("控制通道收到未知命令 0x%08x（已忽略）", frame.command))
            }
        }
    }

    private fun buildIdentityJson(huid: String): JSONObject {
        val kp = keyPair ?: generateRsaKeyPair().also { keyPair = it }
        val versionCode = try {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0).versionCode
        } catch (_: Throwable) {
            1
        }
        val encrypted = encryptHuid(kp.private, huid.toByteArray(Charsets.UTF_8))
        return JSONObject().apply {
            put("pxcVersion", "1.0.2")
            put("phoneUUID", phoneUuid)
            put("phoneBrand", Build.BRAND ?: "")
            put("phoneModel", Build.MODEL ?: "")
            put("phoneOsVersion", Build.VERSION.RELEASE ?: "")
            put("phoneOs", "Android")
            put("package", context.packageName)
            put("packageName", context.packageName)
            put("versionCode", versionCode)
            put("token", 0)
            put("pubkey", Base64.encodeToString(kp.public.encoded, Base64.NO_WRAP))
            put("encryptedHUID", Base64.encodeToString(encrypted, Base64.NO_WRAP))
            put("bluetoothName", "ZEEHO VehicleCast")
            put("supportH264IFrame", true)
            put("supportScreenTouch", false)
            put("supportHID", false)
            put("supportFunction", 0)
            put("appVersionFingerPrint", Build.FINGERPRINT ?: "")
        }
    }

    private fun encryptHuid(privateKey: PrivateKey, message: ByteArray): ByteArray {
        try {
            val cipher = Cipher.getInstance("RSA/ECB/PKCS1Padding")
            cipher.init(Cipher.ENCRYPT_MODE, privateKey)
            return cipher.doFinal(message)
        } catch (_: Throwable) {
            // Android 标准实现允许私钥做 ENCRYPT_MODE；这里再兜底一次 PKCS#1 v1.5 type 2。
            val rsa = privateKey as? RSAPrivateKey ?: throw IllegalStateException("不是 RSA 私钥")
            val k = (rsa.modulus.bitLength() + 7) / 8
            if (message.size > k - 11) throw IllegalArgumentException("HUID 过长")
            val psLen = k - message.size - 3
            val block = ByteArray(k)
            block[0] = 0x00
            block[1] = 0x02
            var pos = 2
            val random = java.security.SecureRandom()
            while (pos < 2 + psLen) {
                val b = random.nextInt(255) + 1
                block[pos++] = b.toByte()
            }
            block[pos++] = 0x00
            System.arraycopy(message, 0, block, pos, message.size)
            val m = BigInteger(1, block)
            val s = m.modPow(rsa.privateExponent, rsa.modulus)
            val out = s.toByteArray()
            if (out.size == k) return out
            val fixed = ByteArray(k)
            val copyLen = minOf(out.size, k)
            System.arraycopy(out, out.size - copyLen, fixed, k - copyLen, copyLen)
            return fixed
        }
    }

    // ---------------- 10921 媒体通道 ----------------

    private fun mediaLoop(socket: Socket) {
        try {
            val input = BufferedInputStream(socket.getInputStream())
            val out = BufferedOutputStream(socket.getOutputStream())
            while (running.get() && endReason == null) {
                val frame = readAux(input) ?: throw EOFException("对端关闭")
                when (frame.command) {
                    CMD_MEDIA_CONFIG_REQUEST -> handleMediaConfig(frame, out)
                    CMD_MEDIA_START_REQUEST -> {
                        if (!configured) {
                            markEnded("仪表在媒体配置前请求启动")
                            return
                        }
                        writeAux(out, CMD_MEDIA_START_RESPONSE, frame.token, ByteArray(0))
                        mediaStarted = true
                        log("媒体启动 0x70 → 0x71")
                        onStatus("投屏中 · 1024×600 · $planFps FPS")
                        pool.execute { onStartCast() }
                    }
                    CMD_MEDIA_INFO_REQUEST -> {
                        val body = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN)
                            .putInt(5002).putInt(1).array()
                        writeAux(out, CMD_MEDIA_INFO_RESPONSE, frame.token, body)
                    }
                    CMD_MEDIA_FEATURE_REQUEST -> {
                        val body = JSONObject().apply {
                            put("viewAreaConfig", JSONObject().put("state", 0))
                            put("supportFunction", 0)
                        }.toString().toByteArray(Charsets.UTF_8)
                        writeAux(out, CMD_MEDIA_FEATURE_RESPONSE, frame.token, body)
                    }
                    CMD_MEDIA_PING -> {
                        writeAux(out, CMD_MEDIA_PONG, frame.token, ByteArray(0))
                    }
                    0x20 -> {
                        // 触控/系统按键事件，本版不支持触控回传，直接忽略。
                    }
                    else -> {
                        log(String.format("媒体通道收到未知命令 0x%04x（已忽略）", frame.command))
                    }
                }
            }
        } catch (t: Throwable) {
            if (mediaSocket === socket && running.get() && endReason == null) {
                markEnded("媒体通道断开：${t.message ?: t.javaClass.simpleName}")
            }
        } finally {
            closeQuietly(socket)
            if (mediaSocket === socket) mediaSocket = null
        }
    }

    private fun handleMediaConfig(frame: AuxFrame, out: OutputStream) {
        val payload = frame.payload
        if (payload.size < 4) throw IOException("媒体配置载荷不足 4 字节")
        val reqWidth = le16(payload, 0)
        val reqHeight = le16(payload, 2)
        val reqFps = if (payload.size >= 8) le32(payload, 4) else 30
        val codec = if (payload.size >= 12) le32(payload, 8) else 2
        val bitrate = if (payload.size >= 24) le32(payload, 20) else 2_500_000
        val extended = payload.size >= 30 && (payload[29].toInt() and 0xFF) != 0
        if (codec != 0 && codec != 2) {
            log("仪表请求不支持的编码类型 codec=$codec")
            markEnded("编码格式不支持")
            return
        }
        val fps = reqFps.coerceIn(15, 30)
        val bitrateSafe = bitrate.coerceIn(1_000_000, 4_000_000)
        planFps = fps
        configured = true
        encoder.configure(1024, 600, fps, bitrateSafe)

        val response = ByteBuffer.allocate(9).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(2)
            .putShort(1024.toShort())
            .putShort(600.toShort())
            .put(0) // extendedFrame = 0（traditional）
            .array()
        writeAux(out, CMD_MEDIA_CONFIG_RESPONSE, frame.token, response)
        log("媒体配置：请求 ${reqWidth}×${reqHeight}@${reqFps} ${bitrate / 1000}kbps${if (extended) " extended" else ""} → 回应 1024×600 H.264@${fps} ${bitrateSafe / 1000}kbps")
    }

    // ---------------- 10920 帧通道 ----------------

    private fun frameLoop(socket: Socket) {
        try {
            val input = BufferedInputStream(socket.getInputStream())
            val out = BufferedOutputStream(socket.getOutputStream())
            var emptyPulls = 0
            var lastStatusAt = 0L
            while (running.get() && endReason == null) {
                val request = readAux(input) ?: throw EOFException("对端关闭")
                if (request.command != CMD_MEDIA_FRAME_REQUEST) {
                    log(String.format("帧通道收到未知命令 0x%04x（已忽略）", request.command))
                    continue
                }
                val frame = if (mediaStarted) encoder.pollFrame(25) else null
                if (frame == null) {
                    writeFrame(out, ByteArray(0))
                    emptyPulls++
                    if (emptyPulls >= 40) {
                        emptyPulls = 0
                        encoder.requestKeyFrame()
                    }
                } else {
                    emptyPulls = 0
                    writeFrame(out, frame.data)
                    totalFrames++
                    val now = SystemClock.elapsedRealtime()
                    if (now - lastStatusAt >= 1000) {
                        lastStatusAt = now
                        onStatus("投屏中 · 1024×600 · $planFps FPS · 已发送 $totalFrames 帧")
                    }
                }
            }
        } catch (t: Throwable) {
            if (frameSocket === socket && running.get() && endReason == null) {
                markEnded("帧通道断开：${t.message ?: t.javaClass.simpleName}")
            }
        } finally {
            closeQuietly(socket)
            if (frameSocket === socket) frameSocket = null
        }
    }

    private fun writeFrame(out: OutputStream, payload: ByteArray) {
        if (payload.isEmpty()) {
            out.write(ByteArray(4))
            out.flush()
            return
        }
        val header = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(payload.size).array()
        out.write(header)
        out.write(payload)
        out.flush()
    }

    // ---------------- 帧编解码辅助 ----------------

    private fun writeControl(out: OutputStream, command: Int, identifier: Int, payload: ByteArray) {
        val size = 16 + payload.size
        val header = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(command)
            .putInt(size)
            .putInt(command xor size)
            .putInt(identifier)
            .array()
        out.write(header)
        if (payload.isNotEmpty()) out.write(payload)
        out.flush()
    }

    private fun readControl(input: InputStream): ControlFrame? {
        val header = readFullyOrNull(input, 16) ?: return null
        val buffer = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        val command = buffer.int
        val size = buffer.int
        val checksum = buffer.int
        val identifier = buffer.int
        if (size < 16 || size > 65536 || (command xor size) != checksum) {
            throw IOException("控制帧长度或异或校验错误")
        }
        val payload = readFully(input, size - 16)
        return ControlFrame(command, identifier, payload)
    }

    private fun writeAux(out: OutputStream, command: Int, token: Int, payload: ByteArray) {
        if (payload.size > 8192) throw IOException("媒体帧载荷过长")
        val header = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN)
            .putShort(command.toShort())
            .putShort(payload.size.toShort())
            .putInt(token)
            .array()
        out.write(header)
        if (payload.isNotEmpty()) out.write(payload)
        out.flush()
    }

    private fun readAux(input: InputStream): AuxFrame? {
        val header = readFullyOrNull(input, 8) ?: return null
        val buffer = ByteBuffer.wrap(header).order(ByteOrder.LITTLE_ENDIAN)
        val command = buffer.short.toInt() and 0xFFFF
        val length = buffer.short.toInt() and 0xFFFF
        val token = buffer.int
        if (length > 8192) throw IOException("媒体帧载荷过长")
        val payload = readFully(input, length)
        return AuxFrame(command, token, payload)
    }

    private fun readFullyOrNull(input: InputStream, count: Int): ByteArray? {
        val data = ByteArray(count)
        var offset = 0
        while (offset < count) {
            val read = input.read(data, offset, count - offset)
            if (read < 0) {
                if (offset == 0) return null
                throw EOFException("帧头截断")
            }
            offset += read
        }
        return data
    }

    private fun readFully(input: InputStream, count: Int): ByteArray {
        if (count == 0) return ByteArray(0)
        val data = readFullyOrNull(input, count) ?: throw EOFException("载荷截断")
        return data
    }

    private fun parseJson(payload: ByteArray): JSONObject {
        val text = String(payload, Charsets.UTF_8).trimEnd('\u0000')
        return JSONObject(text)
    }

    private fun le16(data: ByteArray, offset: Int): Int {
        return (data[offset].toInt() and 0xFF) or ((data[offset + 1].toInt() and 0xFF) shl 8)
    }

    private fun le32(data: ByteArray, offset: Int): Int {
        return (data[offset].toInt() and 0xFF) or
            ((data[offset + 1].toInt() and 0xFF) shl 8) or
            ((data[offset + 2].toInt() and 0xFF) shl 16) or
            ((data[offset + 3].toInt() and 0xFF) shl 24)
    }

    private fun generateRsaKeyPair(): KeyPair {
        val generator = KeyPairGenerator.getInstance("RSA")
        generator.initialize(1024)
        return generator.generateKeyPair()
    }

    private fun closeQuietly(closeable: java.io.Closeable?) {
        try {
            closeable?.close()
        } catch (_: Throwable) {
        }
    }
}