package com.pangtou.keygo

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotEquals

class AppIconLoaderTest {
    @Test
    fun cacheKeyTracksPackageUpdateAndThumbnailSize() {
        val original = AppIconLoader.cacheKey("com.example.app", 100L)
        val updated = AppIconLoader.cacheKey("com.example.app", 101L)

        assertEquals("com.example.app-100-96.png", original)
        assertNotEquals(original, updated)
    }
}
