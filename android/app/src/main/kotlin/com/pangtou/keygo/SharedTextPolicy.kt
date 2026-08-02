package com.pangtou.keygo

/** Pure text normalization shared by Android SEND and PROCESS_TEXT entrypoints. */
internal object SharedTextPolicy {
    const val MAX_LENGTH = 10_000

    fun normalize(mimeType: String?, text: CharSequence?): String? {
        if (!mimeType.orEmpty().startsWith("text/", ignoreCase = true)) return null
        return text
            ?.toString()
            ?.trim()
            ?.takeIf(String::isNotEmpty)
            ?.take(MAX_LENGTH)
    }
}
