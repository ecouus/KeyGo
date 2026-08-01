package com.pangtou.aggregate_search

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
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
                    "showKeyboard" -> {
                        showKeyboard()
                        result.success(null)
                    }
                    "openSearch" -> {
                        val packageName = call.argument<String>("packageName")
                        val deepLink = call.argument<String>("deepLink")
                        if (packageName.isNullOrBlank() || deepLink.isNullOrBlank()) {
                            result.error("INVALID_ARGUMENT", "Missing app launch data", null)
                            return@setMethodCallHandler
                        }
                        result.success(openAppSearch(packageName, deepLink))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun showKeyboard() {
        window.setSoftInputMode(
            WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE or
                WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE
        )
        window.decorView.postDelayed({
            val inputManager = getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            val target = currentFocus ?: window.decorView
            target.requestFocus()
            inputManager.showSoftInput(target, InputMethodManager.SHOW_FORCED)
        }, 120)
    }

    private fun openAppSearch(packageName: String, deepLink: String): String {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
            ?: return "notInstalled"

        val searchIntent = Intent(Intent.ACTION_VIEW, Uri.parse(deepLink)).apply {
            setPackage(packageName)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        return try {
            startActivity(searchIntent)
            "search"
        } catch (_: ActivityNotFoundException) {
            try {
                startActivity(launchIntent)
                "home"
            } catch (_: ActivityNotFoundException) {
                "error"
            }
        }
    }
}
