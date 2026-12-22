package com.example.linksaver.data

import android.net.Uri

enum class Platform(val displayName: String) {
    YOUTUBE("YouTube"),
    X("X"),
    UNKNOWN("Unsupported")
}

object LinkParser {

    private val urlRegex = Regex("https?://\\S+")

    fun extractFirstUrl(rawText: String): String {
        val trimmed = rawText.trim()
        return urlRegex.find(trimmed)?.value?.trimEnd('.', ',', ')', ']') ?: trimmed
    }

    fun detectPlatform(url: String): Platform {
        val host = runCatching { Uri.parse(url.trim()).host?.lowercase() }.getOrNull()
            ?: return Platform.UNKNOWN

        return when {
            host == "youtu.be" ||
                host == "youtube.com" ||
                host.endsWith(".youtube.com") -> Platform.YOUTUBE

            host == "x.com" ||
                host.endsWith(".x.com") ||
                host == "twitter.com" ||
                host.endsWith(".twitter.com") -> Platform.X

            else -> Platform.UNKNOWN
        }
    }

    fun isSupportedUrl(url: String): Boolean = detectPlatform(url) != Platform.UNKNOWN
}
