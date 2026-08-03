package com.pangtou.keygo

import android.content.ActivityNotFoundException
import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.os.Build
import android.net.Uri
import android.provider.Settings
import android.view.WindowManager
import android.view.inputmethod.InputMethodManager
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val backupPickerRequestCode = 4401
    private val backupMaxBytes = 5 * 1024 * 1024
    private val channelName = "aggregate_search/app_launcher"
    private var methodChannel: MethodChannel? = null
    private var pendingSharedText: String? = null
    private var pendingBackupResult: MethodChannel.Result? = null
    private var appIconLoader: AppIconLoader? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        pendingSharedText = sharedTextFromIntent(intent)
        super.onCreate(savedInstanceState)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        sharedTextFromIntent(intent)?.let { text ->
            val channel = methodChannel
            if (channel == null) {
                pendingSharedText = text
            } else {
                channel.invokeMethod("sharedText", text)
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .also { channel -> channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "showKeyboard" -> { showKeyboard(); result.success(null) }
                    "getInitialSharedText" -> {
                        val text = pendingSharedText
                        pendingSharedText = null
                        result.success(text)
                    }
                    "getAppVersion" -> result.success(
                        packageManager.getPackageInfo(packageName, 0).versionName,
                    )
                    "pickBackupFile" -> pickBackupFile(result)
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
                    "openUri" -> {
                        val uri = call.argument<String>("uri")
                        result.success(uri?.let(::openUri) ?: false)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path")
                        result.success(path?.let(::installApk) ?: "failed")
                    }
                    "getAppIcon" -> {
                        val packageName = call.argument<String>("packageName")
                        if (packageName.isNullOrBlank()) {
                            result.success(null)
                        } else {
                            val loader = appIconLoader
                                ?: AppIconLoader(applicationContext).also { appIconLoader = it }
                            loader.load(packageName, result::success)
                        }
                    }
                    "isPackageInstalled" -> result.success(
                        call.argument<String>("packageName")
                            ?.takeIf { it.isNotBlank() }
                            ?.let(::isPackageInstalled)
                            ?: false,
                    )
                    else -> result.notImplemented()
                }
            } }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        pendingBackupResult?.error("ENGINE_DETACHED", "Flutter engine detached", null)
        pendingBackupResult = null
        methodChannel?.setMethodCallHandler(null)
        methodChannel = null
        appIconLoader?.close()
        appIconLoader = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    @Deprecated("Uses the platform document picker result callback.")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != backupPickerRequestCode) return
        val result = pendingBackupResult ?: return
        pendingBackupResult = null
        if (resultCode != Activity.RESULT_OK || data?.data == null) {
            result.success(null)
            return
        }
        try {
            val stream = contentResolver.openInputStream(data.data!!)
                ?: throw IllegalStateException("Cannot open selected file")
            val output = java.io.ByteArrayOutputStream()
            stream.use { input ->
                val buffer = ByteArray(8 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    if (output.size() + count > backupMaxBytes) {
                        throw IllegalArgumentException("Backup file exceeds 5 MB")
                    }
                    output.write(buffer, 0, count)
                }
            }
            result.success(output.toString(Charsets.UTF_8.name()))
        } catch (error: Exception) {
            result.error("READ_BACKUP_FAILED", error.message, null)
        }
    }

    private fun pickBackupFile(result: MethodChannel.Result) {
        if (pendingBackupResult != null) {
            result.error("PICKER_BUSY", "A backup picker is already open", null)
            return
        }
        pendingBackupResult = result
        try {
            startActivityForResult(
                Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                    addCategory(Intent.CATEGORY_OPENABLE)
                    type = "application/json"
                    putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/json", "text/plain"))
                },
                backupPickerRequestCode,
            )
        } catch (error: Exception) {
            pendingBackupResult = null
            result.error("OPEN_PICKER_FAILED", error.message, null)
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

    private fun installApk(path: String): String {
        return try {
            val updateDirectory = File(cacheDir, "updates").canonicalFile
            val apk = File(path).canonicalFile
            if (!apk.isFile ||
                apk.extension.lowercase() != "apk" ||
                apk.parentFile?.canonicalFile != updateDirectory
            ) {
                return "failed"
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !packageManager.canRequestPackageInstalls()
            ) {
                startActivity(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ),
                )
                return "permissionRequired"
            }
            val uri = FileProvider.getUriForFile(
                this,
                "$packageName.fileprovider",
                apk,
            )
            startActivity(
                Intent(Intent.ACTION_VIEW).apply {
                    setDataAndType(uri, "application/vnd.android.package-archive")
                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                },
            )
            "opened"
        } catch (_: Exception) {
            "failed"
        }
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
            val searchIntent = buildSearchIntent(
                packageName,
                deepLink,
                targetActivity,
                intentExtras,
                intentAction,
                mimeType,
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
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
        // Android 11+ limits package visibility. User-added actions frequently
        // refer to packages outside the built-in manifest list, so also check
        // whether the package exposes a launchable activity. The corresponding
        // narrow <queries> declaration avoids QUERY_ALL_PACKAGES.
        val launchIntent = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_LAUNCHER)
            .setPackage(packageName)
        packageManager.queryIntentActivities(launchIntent, 0).isNotEmpty()
    }

    private fun buildSearchIntent(
        packageName: String,
        deepLink: String,
        targetActivity: String?,
        intentExtras: Map<String, String>,
        intentAction: String,
        mimeType: String?,
    ): Intent = Intent(intentAction).apply {
        if (intentAction == Intent.ACTION_VIEW) {
            data = Uri.parse(deepLink)
        } else if (!mimeType.isNullOrBlank()) {
            type = mimeType
        }
        setPackage(packageName)
        if (!targetActivity.isNullOrBlank()) {
            component = ComponentName(packageName, targetActivity)
        }
        intentExtras.forEach { (key, value) -> putExtra(key, value) }
    }

    private fun sharedTextFromIntent(intent: Intent?): String? {
        if (intent == null) return null
        if (!intent.type.orEmpty().startsWith("text/", ignoreCase = true)) return null
        val text = when (intent.action) {
            Intent.ACTION_SEND -> intent.getCharSequenceExtra(Intent.EXTRA_TEXT)
            Intent.ACTION_PROCESS_TEXT -> intent.getCharSequenceExtra(Intent.EXTRA_PROCESS_TEXT)
            else -> null
        }
        return SharedTextPolicy.normalize(intent.type, text)
    }

    private fun openUri(uri: String): Boolean = try {
        startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(uri)))
        true
    } catch (_: ActivityNotFoundException) {
        false
    }

}
