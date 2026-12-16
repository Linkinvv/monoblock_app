package ru.shifr.monoblock_app

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/** Кольцевой буфер последних диагностических строк (для кнопки «Отправить лог»). */
object BridgeLog {
    private const val MAX = 600
    private val lines = ArrayDeque<String>()

    @Synchronized
    fun add(msg: String) {
        val t = String.format("%tT", System.currentTimeMillis())
        lines.addLast("$t $msg")
        while (lines.size > MAX) lines.removeFirst()
    }

    @Synchronized
    fun snapshot(): String = lines.joinToString("\n")
}

/**
 * Свой USB-мост для моноблока (CDC ACM, STM32 0483:5740).
 *
 * Почему не готовый плагин: разрешение на USB на Android 12+ требует
 * PendingIntent с FLAG_MUTABLE — иначе система не может добавить в ответ
 * EXTRA_PERMISSION_GRANTED, результат теряется и порт не открывается до
 * перезапуска приложения. Здесь разрешение запрашивается корректно, а события
 * подключения/отключения устройства отслеживаются (после перезагрузки моноблока
 * USB перечисляется заново — это видно как detached → attached).
 */
class UsbSerialBridge(
    private val ctx: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler, EventChannel.StreamHandler {

    companion object {
        private const val CHANNEL = "monoblock/usb"
        private const val EVENTS = "monoblock/usb_events"
        private const val ACTION_PERMISSION = "ru.shifr.monoblock_app.USB_PERMISSION"
        private const val TAG = "UsbBridge"
    }

    private val method = MethodChannel(messenger, CHANNEL)
    private val events = EventChannel(messenger, EVENTS)
    private var sink: EventChannel.EventSink? = null
    private val handler = Handler(Looper.getMainLooper())
    private val writePool = Executors.newSingleThreadExecutor()

    private val usb: UsbManager
        get() = ctx.getSystemService(Context.USB_SERVICE) as UsbManager

    private var conn: UsbDeviceConnection? = null
    private var iface: UsbInterface? = null
    private var epIn: UsbEndpoint? = null
    private var epOut: UsbEndpoint? = null
    private var openName: String? = null
    private val running = AtomicBoolean(false)
    private var reader: Thread? = null

    private var pending: MethodChannel.Result? = null
    private var pendingBaud = 9600
    private val verbose = java.util.concurrent.atomic.AtomicBoolean(false)

    /** Пишет и в logcat, и во внутренний буфер (для кнопки «Отправить лог»). */
    private fun logInfo(msg: String) {
        android.util.Log.e(TAG, msg)
        BridgeLog.add(msg)
    }


    /** Открыть системное меню «Поделиться» с текстом (ACTION_SEND). */
    private fun shareText(title: String, text: String) {
        val send = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_SUBJECT, title)
            putExtra(Intent.EXTRA_TEXT, text)
        }
        handler.post {
            try {
                ctx.startActivity(Intent.createChooser(send, title))
            } catch (e: Exception) {
                android.util.Log.e(TAG, "shareLog: ${e.message}")
            }
        }
    }

    private fun emit(event: Map<String, Any?>) {
        handler.post { sink?.success(event) }
    }

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.action) {
                ACTION_PERMISSION -> {
                    val device = deviceExtra(intent)
                    val granted =
                        intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)
                    val result = pending
                    pending = null
                    if (result == null) return
                    if (granted && device != null) {
                        result.success(openDevice(device, pendingBaud))
                    } else {
                        result.success(false)
                    }
                }

                UsbManager.ACTION_USB_DEVICE_ATTACHED -> {
                    val d = deviceExtra(intent) ?: return
                    emit(
                        mapOf(
                            "type" to "attached",
                            "name" to d.deviceName,
                            "vid" to d.vendorId,
                            "pid" to d.productId,
                            "product" to (d.productName ?: ""),
                        )
                    )
                }

                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    val d = deviceExtra(intent) ?: return
                    if (d.deviceName == openName) closeInternal()
                    emit(mapOf("type" to "detached", "name" to d.deviceName))
                }
            }
        }
    }

    private fun deviceExtra(intent: Intent): UsbDevice? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(UsbManager.EXTRA_DEVICE)
        }

    // ── канал методов ────────────────────────────────────────────────────────

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val name = call.argument<String>("name")
        when (call.method) {
            "list" -> result.success(listDevices())
            "hasPermission" -> {
                val d = name?.let { usb.deviceList[it] }
                result.success(d != null && usb.hasPermission(d))
            }
            "request" -> {
                val d = name?.let { usb.deviceList[it] }
                if (d == null) {
                    result.success(false)
                    return
                }
                if (usb.hasPermission(d)) {
                    result.success(true)
                    return
                }
                if (pending != null) {
                    // уже показан диалог — не плодим второй
                    result.success(false)
                    return
                }
                pendingBaud = call.argument<Int>("baud") ?: 9600
                pending = result
                val intent = Intent(ACTION_PERMISSION).setPackage(ctx.packageName)
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        PendingIntent.FLAG_MUTABLE
                    } else {
                        0
                    }
                val pi = PendingIntent.getBroadcast(ctx, 0, intent, flags)
                usb.requestPermission(d, pi)
            }
            "open" -> {
                val d = name?.let { usb.deviceList[it] }
                if (d == null) {
                    result.success(false)
                    return
                }
                result.success(openDevice(d, call.argument<Int>("baud") ?: 9600))
            }
            "getLog" -> result.success(BridgeLog.snapshot())
            "dartLog" -> {
                // Лог-строка из Dart (диагностика чтения), попадает в общий буфер.
                val msg = call.argument<String>("msg") ?: ""
                if (msg.isNotEmpty()) BridgeLog.add("${String.format("%tT", System.currentTimeMillis())} $msg")
                result.success(true)
            }
            "shareLog" -> {
                shareText("Лог моноблока", BridgeLog.snapshot())
                result.success(true)
            }
            "write" -> {
                val data = call.argument<ByteArray>("data")
                if (data == null) {
                    result.error("NO_DATA", "data required", null)
                    return
                }
                val out = epOut
                val c = conn
                result.success(null)
                if (out == null || c == null) return
                val len = data.size
                if (verbose.get()) {
                    logInfo("TX ${data.size}b ${data.take(24).joinToString(" ") { "%02X".format(it) }}")
                }
                writePool.submit {
                    val n = runCatching { c.bulkTransfer(out, data, len, 2000) }.getOrDefault(-2)
                    if (verbose.get()) logInfo("TX done -> $n")
                }
            }
            "close" -> {
                closeInternal()
                result.success(true)
            }
            "verboseLogs" -> {
                verbose.set(call.argument<Boolean>("on") ?: false)
                result.success(true)
            }
            else -> result.notImplemented()
        }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    // ── устройства ───────────────────────────────────────────────────────────

    private fun listDevices(): List<Map<String, Any>> =
        usb.deviceList.values.filter { isSerialDevice(it) }.map { d ->
            mapOf(
                "name" to d.deviceName,
                "vid" to d.vendorId,
                "pid" to d.productId,
                "manufacturer" to (d.manufacturerName ?: ""),
                "product" to (d.productName ?: ""),
                "granted" to usb.hasPermission(d),
            )
        }

    private fun isSerialDevice(device: UsbDevice): Boolean {
        if (device.vendorId == 0x0483) return true // STM32 (сам моноблок)
        if (device.vendorId == 0x0403) return true // FTDI (переходники USB-RS232 и т.п.)
        if (device.vendorId == 0x067B) return true // Prolific PL2303
        if (device.vendorId == 0x1A86) return true // Winchiphead CH340/CH341/CH9102
        if (device.deviceClass == UsbConstants.USB_CLASS_COMM) return true
        for (i in 0 until device.interfaceCount) {
            val itf = device.getInterface(i)
            if (itf.interfaceClass == UsbConstants.USB_CLASS_COMM ||
                (itf.interfaceClass == UsbConstants.USB_CLASS_VENDOR_SPEC &&
                    hasBulkPair(itf))
            ) {
                return true
            }
        }
        return false
    }

    private fun hasBulkPair(itf: UsbInterface): Boolean {
        var hasIn = false
        var hasOut = false
        for (i in 0 until itf.endpointCount) {
            val ep = itf.getEndpoint(i)
            if (ep.type != UsbConstants.USB_ENDPOINT_XFER_BULK) continue
            if (ep.direction == UsbConstants.USB_DIR_IN) hasIn = true else hasOut = true
        }
        return hasIn && hasOut
    }

    private fun findDataInterface(
        device: UsbDevice,
    ): Triple<UsbInterface, UsbEndpoint, UsbEndpoint>? {
        for (cls in intArrayOf(0x0A, UsbConstants.USB_CLASS_VENDOR_SPEC)) {
            for (i in 0 until device.interfaceCount) {
                val itf = device.getInterface(i)
                if (itf.interfaceClass != cls) continue
                var ein: UsbEndpoint? = null
                var eout: UsbEndpoint? = null
                for (j in 0 until itf.endpointCount) {
                    val ep = itf.getEndpoint(j)
                    if (ep.type != UsbConstants.USB_ENDPOINT_XFER_BULK) continue
                    // Берём ПЕРВЫЕ bulk in/out: у части чипов (FTDI с 3+ эндпоинтами)
                    // data-эндпоинты имеют младшие адреса, а последний IN — служебный.
                    if (ep.direction == UsbConstants.USB_DIR_IN) {
                        if (ein == null) ein = ep
                    } else if (eout == null) {
                        eout = ep
                    }
                }
                if (ein != null && eout != null) return Triple(itf, ein, eout)
            }
        }
        return null
    }

    // ── открытие/закрытие ────────────────────────────────────────────────────

    private fun openDevice(device: UsbDevice, baud: Int): Boolean {
        val vid = String.format("%04X", device.vendorId)
        val pid = String.format("%04X", device.productId)
        if (!usb.hasPermission(device)) {
            logInfo("openDevice: PERMISSION denied vid=$vid pid=$pid ${device.deviceName}")
            return false
        }
        closeInternal()
        val connection = usb.openDevice(device)
        if (connection == null) {
            logInfo("openDevice: openDevice()==null vid=$vid")
            return false
        }
        val triple = findDataInterface(device)
        if (triple == null) {
            logInfo("openDevice: no data interface vid=$vid nItf=${device.interfaceCount}")
            connection.close()
            return false
        }
        val (itf, ein, eout) = triple
        if (!connection.claimInterface(itf, true)) {
            logInfo("openDevice: claimInterface failed itf=${itf.id} cls=${itf.interfaceClass}")
            connection.close()
            return false
        }
        logInfo("openDevice: opened itf=${itf.id} cls=${itf.interfaceClass} vid=$vid pid=$pid baud=$baud epIn=0x${String.format("%02X", ein.address)} epOut=0x${String.format("%02X", eout.address)}")
        if (itf.interfaceClass == 0x0A) {
            initCdcAcm(connection, device, baud)
        } else if (device.vendorId == 0x0403) {
            // FTDI — не CDC, свой протокол через controlTransfer.
            logInfo("openDevice: initFtdi baud=$baud")
            if (!initFtdi(connection, baud)) {
                logInfo("UsbBridge: FTDI init FAILED for baud=$baud")
                connection.close()
                return false
            }
        } else if (device.vendorId == 0x067B) {
            // Prolific PL2303 — не CDC, vendor-specific протокол.
            logInfo("openDevice: initPl2303 baud=$baud pid=$pid")
            if (!initPl2303(connection, baud, legacy = device.productId == 0x2303, ein = ein, eout = eout)) {
                logInfo("UsbBridge: PL2303 init FAILED for baud=$baud")
                connection.close()
                return false
            }
        } else if (device.vendorId == 0x1A86) {
            // CH340/CH341/CH9102 (Winchiphead) — свой vendor-протокол.
            logInfo("openDevice: initCh341 baud=$baud pid=$pid")
            if (!initCh341(connection, baud)) {
                logInfo("UsbBridge: CH341 init FAILED for baud=$baud")
                connection.close()
                return false
            }
        }
        conn = connection
        iface = itf
        epIn = ein
        epOut = eout
        openName = device.deviceName
        // Для проблемных PL2303 (2303 и 23A3) включаем подробный лог обмена TX/RX,
        // чтобы по кнопке «Отправить лог» понять, уходит ли запрос чтения и
        // что возвращает моноблок через переходник.
        if (device.vendorId == 0x067B) verbose.set(true)
        startReader()
        emit(mapOf("type" to "opened", "name" to device.deviceName, "baud" to baud))
        return true
    }

    private fun initCdcAcm(connection: UsbDeviceConnection, device: UsbDevice, baud: Int) {
        var commId = 0
        for (i in 0 until device.interfaceCount) {
            if (device.getInterface(i).interfaceClass == UsbConstants.USB_CLASS_COMM) {
                commId = device.getInterface(i).id
                break
            }
        }
        val coding = ByteArray(7)
        coding[0] = (baud and 0xFF).toByte()
        coding[1] = (baud shr 8 and 0xFF).toByte()
        coding[2] = (baud shr 16 and 0xFF).toByte()
        coding[3] = (baud shr 24 and 0xFF).toByte()
        coding[4] = 0
        coding[5] = 0
        coding[6] = 8
        connection.controlTransfer(0x21, 0x20, 0, commId, coding, 7, 2000)
        connection.controlTransfer(0x21, 0x22, 0x03, commId, null, 0, 2000)
    }

    /**
     * Инициализация FTDI-чипа (0403:xxxx — FT232R/FT232B/клоны) по эталонной
     * последовательности libftdi. FTDI — не CDC: конфигурация задаётся
     * vendor-специфичными controlTransfer (bRequestType 0x40).
     *
     * Делитель = 3000000 / baud (48 МГц / 16): 38400 -> 78, 9600 -> 312.
     * Делитель целиком (14 бит) передаётся в wValue — иначе на 9600 (312=0x138)
     * терялся старший байт и чип получал 56 (эквивалент ~53 кбод), из-за чего
     * обмен с моноблоком не шёл.
     */
    private fun initFtdi(connection: UsbDeviceConnection, baud: Int): Boolean {
        var okBaud = true
        fun ctrl(req: Int, value: Int, index: Int): Int =
            connection.controlTransfer(0x40, req, value, index, null, 0, 2000)

        ctrl(0x00, 0x0000, 0x0000) // SIO_RESET: сброс SIO
        Thread.sleep(20) // после сброса чипу нужно время
        ctrl(0x11, 0x0000, 0x0000) // SIO_SET_FLOW_CTRL: без flow control

        var divisor = if (baud <= 0) 312 else 3000000 / baud
        if (divisor > 0x3FFF) divisor = 0x3FFF
        if (divisor < 1) divisor = 1
        val rBaud = ctrl(0x03, divisor and 0x3FFF, 0x0000) // SIO_SET_BAUD_RATE
        if (rBaud < 0) okBaud = false
        val rData = ctrl(0x04, 0x000B, 0x0000) // 8 data, 1 stop, no parity
        val rModem = ctrl(0x01, 0x0003, 0x0000) // SIO_MODEM_CTRL: DTR+RTS
        val rLat = ctrl(0x09, 0x0010, 0x0000) // latency timer 16 мс
        val rRx = ctrl(0x02, 0x0001, 0x0000) // SIO_PURGE_RX
        val rTx = ctrl(0x02, 0x0002, 0x0000) // SIO_PURGE_TX
        android.util.Log.e(
            TAG,
            "FTDI init baud=$baud divisor=$divisor baudR=$rBaud dataR=$rData " +
                "modemR=$rModem latR=$rLat purgeRx=$rRx purgeTx=$rTx"
        )
        // Обязательны только скорость и формат кадра: остальное часть чипов
        // (клоны) может отклонять, и это не мешает обмену.
        return okBaud && rData >= 0
    }

    /**
     * Инициализация Prolific PL2303. Два поколения:
     *  - HXD/RA (23A3): канал работает сразу, скорость через SET_LINE_CODING.
     *  - «legacy» H (2303): регистры сперва залочены; нужна vendor-разблокировка
     *    (несколько VENDOR_READ/WRITE по 0x8484/0x8383/0x0404) + запись рег. 2 = 0x24,
     *    иначе чип молчит (см. pl2303_startup в ядре Linux). Скорость/формат
     *    задаются тем же SET_LINE_REQUEST (7 байт: baud LE + стоп + паритет + дата-биты).
     */
    private fun initPl2303(
        connection: UsbDeviceConnection,
        baud: Int,
        legacy: Boolean,
        ein: UsbEndpoint? = null,
        eout: UsbEndpoint? = null,
    ): Boolean {
        if (legacy) {
            var ok = true
            fun vr(req: Int, value: Int, index: Int, buf: ByteArray?): Int {
                val r = connection.controlTransfer(0xC0, req, value, index, buf, buf?.size ?: 0, 2000)
                if (r < 0) ok = false
                return r
            }
            fun vw(req: Int, value: Int, index: Int): Int {
                val r = connection.controlTransfer(0x40, req, value, index, null, 0, 2000)
                if (r < 0) ok = false
                return r
            }
            // pl2303_startup: разблокировка регистров старого PL2303H
            val b = ByteArray(1)
            vr(0x01, 0x8484, 0, b)
            vw(0x01, 0x0404, 0)
            vr(0x01, 0x8484, 0, b)
            vr(0x01, 0x8383, 0, b)
            vr(0x01, 0x8484, 0, b)
            vw(0x01, 0x0404, 1)
            vr(0x01, 0x8484, 0, b)
            vr(0x01, 0x8383, 0, b)
            vw(0x01, 0, 1)
            vw(0x01, 1, 0)
            vw(0x01, 2, 0x24) // legacy: регистр 2 = 0x24 (для HX/TA — 0x44)
            // pl2303_open: сброс конвейеров данных (reg 8,9 = 0)
            vw(0x01, 8, 0)
            vw(0x01, 9, 0)
            // pl2303_open для legacy дополнительно сбрасывает HALT на обоих
            // конвейерах (usb_clear_halt read/write urbs). Без этого data-эпи
            // могут остаться в состоянии STALL — TX уходит, а ответа с моноблока
            // не приходит. Используем CLEAR_FEATURE (bRequest 0x01=ENDPOINT_HALT)
            // вместо clearHalt() — тот требует API 29, а наш minSdk 24.
            ein?.let { connection.controlTransfer(0x02, 0x01, it.address, 0, null, 0, 2000) }
            eout?.let { connection.controlTransfer(0x02, 0x01, it.address, 0, null, 0, 2000) }
            // Скорость 8N1 — как SET_LINE_CODING: baud LE + стоп + паритет + дата-биты.
            val line = ByteArray(7)
            line[0] = (baud and 0xFF).toByte()
            line[1] = (baud shr 8 and 0xFF).toByte()
            line[2] = (baud shr 16 and 0xFF).toByte()
            line[3] = (baud shr 24 and 0xFF).toByte()
            line[4] = 0 // 1 стоп
            line[5] = 0 // без паритета
            line[6] = 8 // 8 дата бит
            val rLine = connection.controlTransfer(0x21, 0x20, 0, 0, line, 7, 2000)
            val rDtr = connection.controlTransfer(0x21, 0x22, 0x0003, 0x0000, null, 0, 2000)
            logInfo("PL2303 legacy init ok=$ok line=$rLine dtr=$rDtr baud=$baud")
            return ok && rLine >= 0 && rDtr >= 0
        }
        // HXD/RA (23A3): работает как раньше (проверено на живом).
        val line = ByteArray(7)
        line[0] = (baud and 0xFF).toByte()
        line[1] = (baud shr 8 and 0xFF).toByte()
        line[2] = (baud shr 16 and 0xFF).toByte()
        line[3] = (baud shr 24 and 0xFF).toByte()
        line[4] = 0 // 1 стоп
        line[5] = 0 // без паритета
        line[6] = 8 // 8 дата бит
        val rLine = connection.controlTransfer(0x21, 0x20, 0, 0, line, 7, 2000)
        val rDtr = connection.controlTransfer(0x21, 0x22, 0x0003, 0x0000, null, 0, 2000)
        logInfo("PL2303 SET_LINE=$rLine SET_CTRL=$rDtr baud=$baud")
        return rLine >= 0 && rDtr >= 0
    }

    /**
     * Инициализация CH340/CH341 (VID 1A86): vendor-протокол регистров.
     * Последовательность — как в проверенной CH34xSerialDevice (UsbSerial/felHR85):
     * чтение версии, два запроса handshake, запись регистров делителя и LCR (8N1).
     * Скорость выбирается ближайшей из штатного набора значений регистров.
     */
    private fun initCh341(connection: UsbDeviceConnection, baud: Int): Boolean {
        fun out(req: Int, value: Int, index: Int): Int =
            connection.controlTransfer(0x40, req, value, index, null, 0, 2000)
        fun readStatus(): Int {
            val b = ByteArray(2)
            return connection.controlTransfer(0xC0, 0x95, 0x0706, 0, b, 2, 2000)
        }
        if (out(0xa1, 0xc29c, 0xb2b9) < 0) return false
        if (out(0xa4, 0xdf, 0) < 0) return false
        if (out(0xa4, 0x9f, 0) < 0) return false
        if (readStatus() != 2) return false
        if (out(0x9a, 0x2727, 0) < 0) return false

        // Делители скорости — константы из проверенной реализации.
        val (d1312, d0f2c) = when {
            baud <= 300 -> 0xd980 to 0xeb
            baud <= 600 -> 0x6481 to 0x76
            baud <= 1200 -> 0xb281 to 0x3b
            baud <= 2400 -> 0xd981 to 0x1e
            baud <= 4800 -> 0x6482 to 0x0f
            baud <= 9600 -> 0xb282 to 0x08
            baud <= 19200 -> 0xd982 to 0x07
            baud <= 38400 -> 0x6483 to 0x07
            baud <= 57600 -> 0x9883 to 0x07
            baud <= 115200 -> 0xcc83 to 0x07
            baud <= 230400 -> 0xe683 to 0x07
            baud <= 460800 -> 0xf383 to 0x07
            baud <= 921600 -> 0xf387 to 0x07
            baud <= 1228800 -> 0xfb03 to 0x21
            else -> 0xfd03 to 0x02
        }
        if (out(0x9a, 0x1312, d1312) < 0) return false
        if (out(0x9a, 0x0f2c, d0f2c) < 0) return false
        if (readStatus() != 2) return false
        if (out(0x9a, 0x2518, 0x00c3) < 0) return false // 8N1 без паритета
        if (readStatus() != 2) return false
        out(0x9a, 0x2727, 0)
        out(0xa4, 0x9f, 0) // DTR+RTS
        logInfo("CH341 init ok baud=$baud")
        return true
    }

    private fun startReader() {
        val ein = epIn ?: return
        running.set(true)
        val size = if (ein.maxPacketSize > 0) ein.maxPacketSize else 64
        val buf = ByteArray(size.coerceAtLeast(64))
        reader = Thread {
            while (running.get()) {
                val n = try {
                    conn?.bulkTransfer(ein, buf, buf.size, 100) ?: -1
                } catch (_: Exception) {
                    -1
                }
                if (n > 0) {
                    val chunk = buf.copyOf(n)
                    if (verbose.get()) {
                        logInfo("RX ${chunk.size}b ${chunk.take(24).joinToString(" ") { "%02X".format(it) }}")
                    }
                    emit(mapOf("type" to "data", "data" to chunk))
                }
            }
        }.also {
            it.isDaemon = true
            it.start()
        }
    }

    private fun closeInternal() {
        running.set(false)
        runCatching { reader?.join(400) }
        reader = null
        runCatching {
            iface?.let { conn?.releaseInterface(it) }
            conn?.close()
        }
        conn = null
        iface = null
        epIn = null
        epOut = null
        openName = null
    }

    /**
     * Регистрация каналов и приёмников. Вызывается в конце инициализации:
     * ресивер объявлен ниже полей, поэтому ранний init-блок до него не дотягивается.
     */
    fun register() {
        method.setMethodCallHandler(this)
        events.setStreamHandler(this)
        val filter = IntentFilter().apply {
            addAction(ACTION_PERMISSION)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ctx.registerReceiver(receiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            ctx.registerReceiver(receiver, filter)
        }
    }
}