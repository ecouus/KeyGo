package com.pangtou.keygo

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class SharedTextPolicyTest {
    @Test
    fun acceptsTextMimeTypesCaseInsensitively() {
        assertEquals("你好", SharedTextPolicy.normalize("TEXT/PLAIN", "  你好  "))
        assertEquals("hello", SharedTextPolicy.normalize("text/html", "hello"))
    }

    @Test
    fun rejectsMissingNonTextAndBlankInputs() {
        assertNull(SharedTextPolicy.normalize(null, "hello"))
        assertNull(SharedTextPolicy.normalize("image/png", "hello"))
        assertNull(SharedTextPolicy.normalize("text/plain", " \n "))
        assertNull(SharedTextPolicy.normalize("text/plain", null))
    }

    @Test
    fun capsVeryLargeShares() {
        val result = SharedTextPolicy.normalize("text/plain", "x".repeat(10_050))
        assertEquals(SharedTextPolicy.MAX_LENGTH, result?.length)
    }
}
