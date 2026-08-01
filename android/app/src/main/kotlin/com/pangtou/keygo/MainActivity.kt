package com.pangtou.keygo

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.net.Uri
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "aggregate_search/app_launcher"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "showKeyboard" -> { showKeyboard(); result.success(null) }
                    "openSearch" -> {
                        val packageName = call.argument<String>("packageName")
                        val deepLink = call.argument<String>("deepLink")
                        if (packageName.isNullOrBlank() || deepLink.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "Missing app launch data", null)
                            return@setMethodCallHandler
                        }
                        result.success(openAppSearch(packageName, deepLink))
                    }
                    "getAppIcon" -> result.success(call.argument<String>("packageName")?.let { appIconBytes(it) })
                    "setLauncherIcon" -> {
                        val style = call.argument<String>("style") ?: "light"
                        setLauncherIcon(style)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun showKeyboard() {
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        window.decorView.postDelayed({
            val inputManager = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            val target = currentFocus ?: window.decorView
            target.requestFocus()
            inputManager.showSoftInput(target, InputMethodManager.SHOW_FORCED)
        }, 120)
    }

    private fun openAppSearch(packageName: String, deepLink: String): String {
        val searchIntent = Intent(Intent.ACTION_VIEW, Uri.parse(deepLink)).apply { setPackage(packageName); addFlags(Intent.FLAG_ACTIVITY_NEW_TASK) }
        return try { startActivity(searchIntent); "search" } catch (_: ActivityNotFoundException) {
            val launchIntent = packageManager.getLaunchIntentForPackage(packageName) ?: return "notInstalled"
            try { startActivity(launchIntent); "home" } catch (_: ActivityNotFoundException) { "error" }
        }
    }

    private fun appIconBytes(packageName: String): ByteArray? = try {
        val bitmap = packageManager.getApplicationIcon(packageName).toBitmap()
        java.io.ByteArrayOutputStream().use { output -> bitmap.compress(Bitmap.CompressFormat.PNG, 100, output); output.toByteArray() }
    } catch (_: Exception) { null }

    private fun setLauncherIcon(style: String) {
        val light = ComponentName(this, "$packageName.LightIconLauncher")
        val dark = ComponentName(this, "$packageName.DarkIconLauncher")
        val enabled = if (style == "dark") dark else light
        val disabled = if (style == "dark") light else dark
        packageManager.setComponentEnabledSetting(enabled, android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED, android.content.pm.PackageManager.DONT_KILL_APP)
        packageManager.setComponentEnabledSetting(disabled, android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED, android.content.pm.PackageManager.DONT_KILL_APP)
    }

    private fun Drawable.toBitmap(): Bitmap {
        if (this is android.graphics.drawable.BitmapDrawable) return bitmap
        val width = if (intrinsicWidth > 0) intrinsicWidth else 128
        val height = if (intrinsicHeight > 0) intrinsicHeight else 128
        return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap -> setBounds(0, 0, bitmap.width, bitmap.height); draw(Canvas(bitmap)) }
    }
}
