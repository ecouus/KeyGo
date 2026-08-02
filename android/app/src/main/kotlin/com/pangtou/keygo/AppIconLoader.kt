package com.pangtou.keygo

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.os.Handler
import android.os.Looper
import android.util.LruCache
import java.io.ByteArrayOutputStream
import java.io.File
import java.util.concurrent.Executors

class AppIconLoader(context: Context) : AutoCloseable {
    private val appContext = context.applicationContext
    private val packageManager = appContext.packageManager
    private val cacheDirectory = File(appContext.cacheDir, "app_icons")
    private val executor = Executors.newFixedThreadPool(2)
    private val mainHandler = Handler(Looper.getMainLooper())
    private val memoryCache = object : LruCache<String, ByteArray>(MAX_MEMORY_CACHE_BYTES) {
        override fun sizeOf(key: String, value: ByteArray): Int = value.size
    }

    fun load(packageName: String, callback: (ByteArray?) -> Unit) {
        executor.execute {
            val bytes = runCatching { loadInBackground(packageName) }.getOrNull()
            mainHandler.post { callback(bytes) }
        }
    }

    private fun loadInBackground(packageName: String): ByteArray? {
        val lastUpdateTime = packageManager.getPackageInfo(packageName, 0).lastUpdateTime
        val key = cacheKey(packageName, lastUpdateTime)
        memoryCache.get(key)?.let { return it }

        val cacheFile = File(cacheDirectory, key)
        if (cacheFile.isFile) {
            return cacheFile.readBytes().also { memoryCache.put(key, it) }
        }

        val drawable = packageManager.getApplicationIcon(packageName)
        val bytes = drawable.toThumbnailBytes()
        cacheDirectory.mkdirs()
        cacheFile.writeBytes(bytes)
        cacheDirectory.listFiles { file ->
            file.name.startsWith("$packageName-") && file.name != key
        }?.forEach(File::delete)
        trimDiskCache()
        memoryCache.put(key, bytes)
        return bytes
    }

    private fun trimDiskCache() {
        val files = cacheDirectory.listFiles()?.sortedBy(File::lastModified) ?: return
        files.dropLast(MAX_DISK_CACHE_ENTRIES).forEach(File::delete)
    }

    override fun close() {
        executor.shutdownNow()
    }

    private fun Drawable.toThumbnailBytes(): ByteArray {
        val bitmap = Bitmap.createBitmap(ICON_SIZE, ICON_SIZE, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(bitmap)
        setBounds(0, 0, ICON_SIZE, ICON_SIZE)
        draw(canvas)
        return ByteArrayOutputStream().use { output ->
            bitmap.compress(Bitmap.CompressFormat.PNG, 90, output)
            bitmap.recycle()
            output.toByteArray()
        }
    }

    companion object {
        const val ICON_SIZE = 96
        const val MAX_MEMORY_CACHE_BYTES = 4 * 1024 * 1024
        const val MAX_DISK_CACHE_ENTRIES = 128

        internal fun cacheKey(packageName: String, lastUpdateTime: Long): String =
            "$packageName-$lastUpdateTime-$ICON_SIZE.png"
    }
}
