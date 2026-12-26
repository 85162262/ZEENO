package local.zeeno.android

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.media.projection.MediaProjectionManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Button
import android.widget.EditText
import android.widget.TextView
import android.widget.Toast
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : Activity() {

    companion object {
        private const val REQ_PROJECTION = 1001
        private const val REQ_NOTIFICATIONS = 1002
        private const val PREFS = "zeeno_android"
        private const val KEY_IP = "target_ip"
    }

    private lateinit var tvStatus: TextView
    private lateinit var tvWifi: TextView
    private lateinit var tvLog: TextView
    private lateinit var etIp: EditText
    private lateinit var btnStart: Button
    private lateinit var btnStop: Button
    private lateinit var btnCarLife: Button
    private lateinit var btnWifi: Button
    private lateinit var btnClearLog: Button

    private var wifiLine: String = "本机 Wi-Fi：检测中…"

    private val statusListener: () -> Unit = {
        tvStatus.text = CastStatus.state
        tvStatus.setTextColor(
            if (CastStatus.running) Color.parseColor("#30D158") else Color.parseColor("#F5F7FA")
        )
        tvLog.text = CastStatus.logSnapshot()
        tvWifi.text = wifiLine
        btnStart.alpha = if (CastStatus.running) 0.55f else 1f
        btnStart.isEnabled = !CastStatus.running
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(R.layout.activity_main)

        tvStatus = findViewById(R.id.tvStatus)
        tvWifi = findViewById(R.id.tvWifi)
        tvLog = findViewById(R.id.tvLog)
        etIp = findViewById(R.id.etIp)
        btnStart = findViewById(R.id.btnStart)
        btnStop = findViewById(R.id.btnStop)
        btnCarLife = findViewById(R.id.btnCarLife)
        btnWifi = findViewById(R.id.btnWifi)
        btnClearLog = findViewById(R.id.btnClearLog)

        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        etIp.setText(prefs.getString(KEY_IP, "192.168.0.1"))

        btnWifi.setOnClickListener {
            try {
                startActivity(Intent(Settings.ACTION_WIFI_SETTINGS))
            } catch (t: Throwable) {
                toast("无法打开 Wi-Fi 设置：${t.message}")
            }
        }
        btnCarLife.setOnClickListener { openCarLife() }
        btnStart.setOnClickListener { requestCast() }
        btnStop.setOnClickListener {
            CastService.stop(this)
            CastStatus.setState("正在停止…")
            CastStatus.log("用户停止投屏")
        }
        btnClearLog.setOnClickListener { CastStatus.clearLog() }

        requestNotificationPermissionIfNeeded()
    }

    override fun onResume() {
        super.onResume()
        refreshWifiInfo()
        CastStatus.addListener(statusListener)
    }

    override fun onPause() {
        CastStatus.removeListener(statusListener)
        super.onPause()
    }

    private fun requestNotificationPermissionIfNeeded() {
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), REQ_NOTIFICATIONS)
        }
    }

    private fun requestCast() {
        val ip = etIp.text.toString().trim()
        if (!isValidIpv4(ip)) {
            toast("仪表地址格式不对，例如 192.168.0.1")
            return
        }
        getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit().putString(KEY_IP, ip).apply()
        try {
            val manager = getSystemService(MediaProjectionManager::class.java)
            @Suppress("DEPRECATION")
            startActivityForResult(manager.createScreenCaptureIntent(), REQ_PROJECTION)
        } catch (t: Throwable) {
            toast("无法请求录屏权限：${t.message}")
        }
    }

    @Deprecated("Activity result API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQ_PROJECTION) {
            if (resultCode == RESULT_OK && data != null) {
                val ip = etIp.text.toString().trim().ifEmpty { "192.168.0.1" }
                CastStatus.setState("正在启动投屏…")
                CastStatus.log("已授权录屏，启动服务")
                try {
                    CastService.start(this, resultCode, data, ip)
                } catch (t: Throwable) {
                    CastStatus.setState("启动失败：${t.message}")
                    toast("启动投屏服务失败：${t.message}")
                }
            } else {
                CastStatus.setState("未授权录屏")
                toast("已取消录屏授权")
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun openCarLife() {
        val candidates = listOf("com.baidu.carlife", "com.baidu.carlifehd", "com.baidu.carlifeplus")
        for (pkg in candidates) {
            val launch = packageManager.getLaunchIntentForPackage(pkg)
            if (launch != null) {
                try {
                    startActivity(launch)
                    CastStatus.log("已打开 CarLife：$pkg")
                    CastStatus.log("请在 CarLife 中保持横屏，再回 ZEENO 点开始投屏")
                } catch (t: Throwable) {
                    toast("打开 CarLife 失败：${t.message}")
                }
                return
            }
        }
        toast("未找到百度 CarLife+（com.baidu.carlife），请先安装")
    }

    private fun refreshWifiInfo() {
        val ip = currentWifiIpv4()
        wifiLine = if (ip == null) {
            "本机 Wi-Fi：未连接（请先连接 ZEEHO-xxxx 热点）"
        } else {
            val hint = if (ip.startsWith("192.168.0.")) " · 已在仪表同网段" else " · 非 192.168.0.x 网段"
            "本机 Wi-Fi：$ip$hint"
        }
        tvWifi.text = wifiLine
    }

    private fun currentWifiIpv4(): String? {
        try {
            val cm = getSystemService(ConnectivityManager::class.java)
            for (network in cm.allNetworks) {
                val caps = cm.getNetworkCapabilities(network) ?: continue
                if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) continue
                val props = cm.getLinkProperties(network) ?: continue
                for (link in props.linkAddresses) {
                    val address = link.address
                    if (address is Inet4Address && !address.isLoopbackAddress && !address.isLinkLocalAddress) {
                        return address.hostAddress
                    }
                }
            }
        } catch (_: Throwable) {
        }
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
            for (nic in interfaces) {
                if (!nic.isUp || nic.isLoopback) continue
                val name = nic.name.lowercase()
                if (!name.startsWith("wlan") && !name.startsWith("wi-fi")) continue
                for (address in nic.inetAddresses) {
                    if (address is Inet4Address && !address.isLoopbackAddress && !address.isLinkLocalAddress) {
                        return address.hostAddress
                    }
                }
            }
        } catch (_: Throwable) {
        }
        return null
    }

    private fun isValidIpv4(value: String): Boolean {
        val parts = value.split(".")
        if (parts.size != 4) return false
        return parts.all { part ->
            val number = part.toIntOrNull() ?: return@all false
            number in 0..255 && part.isNotEmpty()
        }
    }

    private fun toast(message: String) {
        Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
    }
}