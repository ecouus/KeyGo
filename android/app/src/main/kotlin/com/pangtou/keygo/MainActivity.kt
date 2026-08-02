package com.pangtou.keygo

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.net.Uri
import android.content.pm.PackageManager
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
                        val deepLinks = call.argument<List<String>>("deepLinks")
                            ?: listOfNotNull(call.argument<String>("deepLink"))
                        val targetActivity = call.argument<String>("targetActivity")
                        val intentExtras = call.argument<Map<String, String>>("intentExtras")
                            ?: emptyMap()
                        val intentAction = call.argument<String>("intentAction")
                            ?: Intent.ACTION_VIEW
                        val mimeType = call.argument<String>("mimeType")
                        val fallbackPolicy = call.argument<String>("fallbackPolicy") ?: "home"
                        if (packageName.isNullOrBlank() || deepLinks.isEmpty()) {
                            result.error("INVALID_ARGUMENT", "Missing app launch data", null)
                            return@setMethodCallHandler
                        }
                        result.success(
                            openAppSearch(
                                packageName,
                                deepLinks,
                                targetActivity,
                                intentExtras,
                                intentAction,
                                mimeType,
                                fallbackPolicy,
                            ),
                        )
                    }
                    "diagnoseSearch" -> {
                        val packageName = call.argument<String>("packageName")
                        val deepLinks = call.argument<List<String>>("deepLinks")
                            ?: listOfNotNull(call.argument<String>("deepLink"))
                        val targetActivity = call.argument<String>("targetActivity")
                        val intentAction = call.argument<String>("intentAction")
                            ?: Intent.ACTION_VIEW
                        val mimeType = call.argument<String>("mimeType")
                        if (packageName.isNullOrBlank() || deepLinks.isEmpty()) {
                            result.error("INVALID_ARGUMENT", "Missing app launch data", null)
                            return@setMethodCallHandler
                        }
                        result.success(
                            diagnoseSearch(
                                packageName,
                                deepLinks,
                                targetActivity,
                                intentAction,
                                mimeType,
                            ),
                        )
                    }
                    "openUri" -> {
                        val uri = call.argument<String>("uri")
                        result.success(uri?.let(::openUri) ?: false)
                    }
                    "getAppIcon" -> result.success(call.argument<String>("packageName")?.let { appIconBytes(it) })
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

    private fun openAppSearch(
        packageName: String,
        deepLinks: List<String>,
        targetActivity: String?,
        intentExtras: Map<String, String>,
        intentAction: String,
        mimeType: String?,
        fallbackPolicy: String,
    ): String {
        if (!isPackageInstalled(packageName)) return "notInstalled"
        deepLinks.forEach { deepLink ->
            val uri = Uri.parse(deepLink)
            val searchIntent = Intent(intentAction).apply {
                if (intentAction == Intent.ACTION_VIEW) {
                    data = uri
                } else if (!mimeType.isNullOrBlank()) {
                    type = mimeType
                }
                setPackage(packageName)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                if (!targetActivity.isNullOrBlank()) {
                    component = ComponentName(packageName, targetActivity)
                }
                intentExtras.forEach { (key, value) ->
                    putExtra(key, value)
                }
            }
            try {
                startActivity(searchIntent)
                return "search"
            } catch (_: Exception) {
                // Try the next platform-specific fallback before opening its home page.
            }
        }
        if (fallbackPolicy == "none") return "error"
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName) ?: return "error"
        return try { startActivity(launchIntent); "home" } catch (_: Exception) { "error" }
    }

    private fun isPackageInstalled(packageName: String): Boolean = try {
        packageManager.getApplicationInfo(packageName, 0)
        true
    } catch (_: Exception) {
        false
    }

    private fun diagnoseSearch(
        packageName: String,
        deepLinks: List<String>,
        targetActivity: String?,
        intentAction: String,
        mimeType: String?,
    ): Map<String, Any> {
        val installed = isPackageInstalled(packageName)
        if (!installed) return mapOf(
            "status" to "notInstalled",
            "installed" to false,
            "deepLinkSupported" to false
        )

        val supported = deepLinks.any { deepLink ->
            val intent = Intent(intentAction, Uri.parse(deepLink)).apply {
                if (intentAction != Intent.ACTION_VIEW && !mimeType.isNullOrBlank()) {
                    type = mimeType
                }
                setPackage(packageName)
                if (!targetActivity.isNullOrBlank()) {
                    component = ComponentName(packageName, targetActivity)
                }
            }
            packageManager.queryIntentActivities(
                intent,
                PackageManager.MATCH_DEFAULT_ONLY
            ).isNotEmpty()
        }
        return mapOf(
            "status" to if (supported) "ready" else "homeOnly",
            "installed" to true,
            "deepLinkSupported" to supported
        )
    }

    private fun openUri(uri: String): Boolean = try {
        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(uri)))
        true
    } catch (_: ActivityNotFoundException) {
        false
    }

    private fun appIconBytes(packageName: String): ByteArray? = try {
        val bitmap = packageManager.getApplicationIcon(packageName).toBitmap()
        java.io.ByteArrayOutputStream().use { output -> bitmap.compress(Bitmap.CompressFormat.PNG, 100, output); output.toByteArray() }
    } catch (_: Exception) { null }

    private fun Drawable.toBitmap(): Bitmap {
        if (this is android.graphics.drawable.BitmapDrawable) return bitmap
        val width = if (intrinsicWidth > 0) intrinsicWidth else 128
        val height = if (intrinsicHeight > 0) intrinsicHeight else 128
        return Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).also { bitmap -> setBounds(0, 0, bitmap.width, bitmap.height); draw(Canvas(bitmap)) }
    }
}
