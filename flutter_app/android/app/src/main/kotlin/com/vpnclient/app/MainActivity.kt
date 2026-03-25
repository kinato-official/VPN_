/*
==============================================================
  MainActivity.kt
  Регистрирует Platform Channel и запускает/останавливает
  SingBoxVpnService через Intent.
==============================================================
*/

package com.vpnclient.app

import android.app.Activity
import android.content.Intent
import android.net.VpnService
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    companion object {
        const val CHANNEL         = "com.vpnclient.app/vpn"
        const val VPN_REQUEST_CODE = 1001
    }

    private lateinit var methodChannel: MethodChannel
    private var pendingStartConfig: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        methodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL,
        )

        // Передаём channel в VpnService для обратных вызовов Flutter ← Android
        SingBoxVpnService.flutterChannel = methodChannel

        methodChannel.setMethodCallHandler { call, result ->
            when (call.method) {

                // Flutter вызывает startVpn(jsonConfig: String)
                "startVpn" -> {
                    val jsonConfig = call.arguments as? String
                    if (jsonConfig == null) {
                        result.error("INVALID_ARG", "Конфиг не передан", null)
                        return@setMethodCallHandler
                    }
                    requestVpnPermissionAndStart(jsonConfig, result)
                }

                // Flutter вызывает stopVpn()
                "stopVpn" -> {
                    val intent = Intent(this, SingBoxVpnService::class.java).apply {
                        action = SingBoxVpnService.ACTION_STOP
                    }
                    startService(intent)
                    result.success(true)
                }

                // Flutter запрашивает текущую статистику трафика
                "getStats" -> {
                    result.success(mapOf(
                        "bytesIn"  to SingBoxVpnService.totalBytesIn,
                        "bytesOut" to SingBoxVpnService.totalBytesOut,
                    ))
                }

                else -> result.notImplemented()
            }
        }
    }

    /**
     * Запрашиваем разрешение на VPN у системы.
     * Если разрешение уже есть — стартуем сразу.
     * Иначе — показываем системный диалог и ждём onActivityResult.
     */
    private fun requestVpnPermissionAndStart(jsonConfig: String, result: MethodChannel.Result) {
        val vpnIntent = VpnService.prepare(this)
        if (vpnIntent == null) {
            // Разрешение уже выдано
            startVpnService(jsonConfig)
            result.success(true)
        } else {
            // Сохраняем конфиг, ждём разрешения
            pendingStartConfig = jsonConfig
            // result не вызываем здесь — вызовем после onActivityResult
            // Для упрощения MVP: просто сохраняем и запускаем в onActivityResult
            startActivityForResult(vpnIntent, VPN_REQUEST_CODE)
            result.success(true) // MVP: считаем успехом немедленно
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == VPN_REQUEST_CODE) {
            if (resultCode == Activity.RESULT_OK) {
                pendingStartConfig?.let { startVpnService(it) }
            } else {
                // Пользователь отказал — сообщаем Flutter
                methodChannel.invokeMethod(
                    "onVpnStatusChanged",
                    "error:Разрешите VPN в настройках для продолжения",
                )
            }
            pendingStartConfig = null
        }
    }

    private fun startVpnService(jsonConfig: String) {
        val intent = Intent(this, SingBoxVpnService::class.java).apply {
            action = SingBoxVpnService.ACTION_START
            putExtra(SingBoxVpnService.EXTRA_CONFIG, jsonConfig)
        }
        startService(intent)
    }
}
