/*
==============================================================
  SingBoxVpnService.kt — Android VPN сервис

  Архитектура:
  ┌──────────────────────────────────────────────────────┐
  │ Flutter UI (Dart)                                     │
  │   vpnProvider.connect()                              │
  │        ↓ MethodChannel "startVpn(jsonConfig)"        │
  │ MainActivity.kt                                       │
  │        ↓ startService(Intent ACTION_START)           │
  │ SingBoxVpnService.kt  ◄─────────────── Android OS    │
  │   1. Создаёт TUN интерфейс (VpnService.Builder)     │
  │   2. Записывает JSON конфиг в файл                   │
  │   3. Запускает sing-box бинарник как дочерний процесс│
  │   4. Собирает статистику трафика из /proc/net/dev    │
  │   5. Репортит статус обратно во Flutter              │
  └──────────────────────────────────────────────────────┘

  ИНТЕГРАЦИЯ SING-BOX БИНАРНИКА:
  ─────────────────────────────
  1. Скачайте sing-box для Android ARM64:
     https://github.com/SagerNet/sing-box/releases
     Файл: sing-box-{version}-android-arm64.tar.gz
     Нужен: sing-box (без расширения)

  2. Положите в:
     flutter_app/android/app/src/main/assets/sing-box

  3. При первом запуске VPN сервис скопирует бинарник в
     /data/data/com.vpnclient.app/files/sing-box
     и выставит chmod +x

  АЛЬТЕРНАТИВА (продакшн): libbox.aar
  ─────────────────────────────────────
  Вместо запуска бинарника через Process можно встроить
  sing-box как нативную библиотеку:
    gomobile bind -target android github.com/sagernet/sing-box/...
  Это даёт лучшую интеграцию, меньше overhead, нет subprocess.
  Но требует Go toolchain и сложнее в сборке.
  Для MVP — бинарник достаточен.
==============================================================
*/

package com.vpnclient.app

import android.os.Looper
import android.os.Handler
import android.content.Intent
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.util.Log
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.*
import java.io.File
import java.io.IOException

private const val TAG = "SingBoxVPN"

class SingBoxVpnService : VpnService() {

    companion object {
        const val ACTION_START  = "com.vpnclient.app.VPN_START"
        const val ACTION_STOP   = "com.vpnclient.app.VPN_STOP"
        const val EXTRA_CONFIG  = "vpn_json_config"

        // Статистика (читается из MainActivity при запросе getStats)
        @Volatile var totalBytesIn:  Long = 0L
        @Volatile var totalBytesOut: Long = 0L

        // Канал для обратной связи с Flutter (устанавливается из MainActivity)
        var flutterChannel: MethodChannel? = null
    }

    // Coroutine scope для фоновых задач
    private val serviceScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    private var tunInterface:  ParcelFileDescriptor? = null
    private var singBoxProcess: Process?             = null
    private var statsJob:       Job?                 = null

    // ── Жизненный цикл ────────────────────────────────────────────

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val config = intent.getStringExtra(EXTRA_CONFIG)
                if (config != null) {
                    serviceScope.launch { startVpn(config) }
                } else {
                    Log.e(TAG, "Конфиг не передан в Intent")
                    notifyFlutter("error:Конфиг не передан")
                }
            }
            ACTION_STOP -> {
                serviceScope.launch { stopVpn() }
            }
        }
        return START_NOT_STICKY
    }

    override fun onRevoke() {
        Log.w(TAG, "VPN разрешение отозвано системой")
        serviceScope.launch { stopVpn() }
    }

    override fun onDestroy() {
        serviceScope.launch { stopVpn() }
        serviceScope.cancel()
        super.onDestroy()
    }

    // ── Запуск VPN ────────────────────────────────────────────────

    private suspend fun startVpn(jsonConfig: String) {
        notifyFlutter("connecting")
        Log.i(TAG, "Запуск VPN...")

        try {
            // 1. Сохраняем конфиг в файл (sing-box читает из файла)
            val configFile = File(filesDir, "config.json")
            configFile.writeText(jsonConfig)
            Log.d(TAG, "Конфиг записан: ${configFile.absolutePath}")

            // 2. Создаём TUN интерфейс через Android VpnService.Builder
            //    ВАЖНО: sing-box в режиме tun сам создаёт TUN через системный fd.
            //    Мы создаём Builder чтобы получить разрешение от Android,
            //    а TUN fd передаём sing-box через переменную среды SING_BOX_TUN_FD
            val tunFd = buildTunInterface()
            if (tunFd == null) {
                throw IOException("Не удалось создать TUN интерфейс")
            }

            // 3. Подготавливаем sing-box бинарник
            val singBoxBin = prepareSingBoxBinary()

            // 4. Запускаем sing-box
            launchSingBox(singBoxBin, configFile, tunFd.fd)

            // 5. Запускаем сбор статистики
            startStatsCollection()

            notifyFlutter("connected")
            Log.i(TAG, "✅ VPN подключён")

        } catch (e: Exception) {
            Log.e(TAG, "Ошибка запуска VPN: ${e.message}", e)
            cleanup()
            notifyFlutter("error:${e.message ?: "Неизвестная ошибка"}")
        }
    }

    private fun buildTunInterface(): ParcelFileDescriptor? {
        return try {
            val builder = Builder()
                .setSession("VPN Client")
                // TUN адреса (должны совпадать с конфигом sing-box)
                .addAddress("172.19.0.1", 30)
                .addAddress("fdfe:dcba:9876::1", 126)
                // Маршруты: весь трафик через TUN
                .addRoute("0.0.0.0", 0)
                .addRoute("::", 0)
                // DNS через TUN
                .addDnsServer("1.1.1.1")
                .setMtu(9000)
                .setBlocking(false)

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                builder.setMetered(false)
            }

            val fd = builder.establish()
            tunInterface = fd
            Log.d(TAG, "TUN fd: ${fd?.fd}")
            fd
        } catch (e: Exception) {
            Log.e(TAG, "Ошибка создания TUN: ${e.message}")
            null
        }
    }

    /**
     * Копируем sing-box из assets в filesDir при первом запуске.
     * Последующие запуски используют уже скопированный файл.
     */
    private fun prepareSingBoxBinary(): File {
        val destFile = File(filesDir, "sing-box")

        // Проверяем: нужно ли обновить бинарник
        // (обновляем если размер изменился — упрощённая проверка)
        val assetSize = assets.open("sing-box").use { it.available().toLong() }
        val needsCopy = !destFile.exists() || destFile.length() != assetSize

        if (needsCopy) {
            Log.i(TAG, "Копирование sing-box бинарника...")
            assets.open("sing-box").use { input ->
                destFile.outputStream().use { output ->
                    input.copyTo(output, bufferSize = 65536)
                }
            }
            destFile.setExecutable(true, false)
            Log.i(TAG, "sing-box скопирован: ${destFile.absolutePath} (${destFile.length()} байт)")
        }

        if (!destFile.canExecute()) {
            destFile.setExecutable(true, false)
        }

        return destFile
    }

    /**
     * Запускаем sing-box как дочерний процесс.
     * Передаём TUN fd через переменную среды.
     */
    private fun launchSingBox(binary: File, configFile: File, tunFd: Int) {
        val process = ProcessBuilder(
            binary.absolutePath,
            "run",
            "--config", configFile.absolutePath,
            "--directory", filesDir.absolutePath,
        )
            .also { pb ->
                pb.environment().apply {
                    put("HOME",             filesDir.absolutePath)
                    // Передаём файловый дескриптор TUN в sing-box
                    // sing-box в режиме tun может использовать существующий fd
                    put("SING_BOX_TUN_FD", tunFd.toString())
                }
                pb.redirectErrorStream(true)
            }
            .start()

        singBoxProcess = process
        Log.i(TAG, "sing-box запущен")

        // Читаем stdout/stderr sing-box в фоне для отладки
        serviceScope.launch(Dispatchers.IO) {
            try {
                process.inputStream.bufferedReader().forEachLine { line ->
                    Log.d(TAG, "[sing-box] $line")
                }
            } catch (e: IOException) {
                // Процесс завершился
            }
            // Если процесс упал — сообщаем Flutter
            val exitCode = runCatching { process.waitFor() }.getOrDefault(-1)
            if (exitCode != 0) {
                Log.e(TAG, "sing-box завершился с кодом $exitCode")
                withContext(Dispatchers.Main) {
                    notifyFlutter("error:sing-box завершился (код $exitCode)")
                }
            }
        }
    }

    // ── Остановка VPN ─────────────────────────────────────────────

    private suspend fun stopVpn() {
        notifyFlutter("disconnecting")
        Log.i(TAG, "Остановка VPN...")

        cleanup()

        withContext(Dispatchers.Main) {
            totalBytesIn  = 0L
            totalBytesOut = 0L
            notifyFlutter("disconnected")
        }
        Log.i(TAG, "VPN остановлен")
        stopSelf()
    }

    private fun cleanup() {
        statsJob?.cancel()
        statsJob = null

        singBoxProcess?.destroyForcibly()
        singBoxProcess = null

        try {
            tunInterface?.close()
        } catch (e: IOException) {
            Log.w(TAG, "Ошибка закрытия TUN: ${e.message}")
        }
        tunInterface = null
    }

    // ── Статистика трафика ────────────────────────────────────────

    /**
     * Читаем байты из /proc/net/dev каждую секунду.
     * Ищем строку с интерфейсом "tun0" (или аналогичным).
     *
     * Формат строки /proc/net/dev:
     *   tun0: RX_bytes ... TX_bytes ...
     *   (поля 1 и 9 после имени интерфейса)
     */
    private fun startStatsCollection() {
        statsJob = serviceScope.launch {
            var prevIn  = 0L
            var prevOut = 0L

            while (isActive) {
                delay(1000)

                val (rawIn, rawOut) = readProcNetDev()

                // Считаем дельту (накопительные счётчики в /proc/net/dev)
                val deltaIn  = if (rawIn  >= prevIn)  rawIn  - prevIn  else rawIn
                val deltaOut = if (rawOut >= prevOut) rawOut - prevOut else rawOut

                totalBytesIn  += deltaIn
                totalBytesOut += deltaOut

                prevIn  = rawIn
                prevOut = rawOut

                // Отправляем обновление во Flutter
                withContext(Dispatchers.Main) {
                    flutterChannel?.invokeMethod(
                        "onStatsUpdated",
                        mapOf("bytesIn" to totalBytesIn, "bytesOut" to totalBytesOut),
                    )
                }
            }
        }
    }

    private fun readProcNetDev(): Pair<Long, Long> {
        return try {
            File("/proc/net/dev").readLines()
                .firstOrNull { line ->
                    // Ищем строки с tun или utun интерфейсом
                    val trimmed = line.trim()
                    trimmed.startsWith("tun") || trimmed.startsWith("utun")
                }
                ?.trim()
                ?.split(Regex("\\s+"))
                ?.let { parts ->
                    // parts[0] = "tun0:", parts[1] = RX bytes, parts[9] = TX bytes
                    val rx = parts.getOrNull(1)?.toLongOrNull() ?: 0L
                    val tx = parts.getOrNull(9)?.toLongOrNull() ?: 0L
                    Pair(rx, tx)
                }
                ?: Pair(0L, 0L)
        } catch (e: Exception) {
            Pair(0L, 0L)
        }
    }

    // ── Коммуникация с Flutter ─────────────────────────────────────

    private fun notifyFlutter(status: String) {
        // Вызов должен быть на Main thread
        val channel = flutterChannel ?: return
        try {
            // Если уже на Main — вызываем напрямую
            if (Looper.getMainLooper().isCurrentThread) {
                channel.invokeMethod("onVpnStatusChanged", status)
            } else {
                android.os.Handler(android.os.Looper.getMainLooper()).post {
                    channel.invokeMethod("onVpnStatusChanged", status)
                }
            }
        } catch (e: Exception) {
            Log.w(TAG, "Не удалось уведомить Flutter: ${e.message}")
        }
    }
}
