package com.example.linksaver.data

data class VideoMetadata(
    val url: String,
    val title: String,
    val uploader: String,
    val durationSeconds: Long,
    val platform: Platform
)

enum class DownloadQuality(
    val label: String,
    val formatSelector: String,
    val isAudioOnly: Boolean = false
) {
    BEST_MP4(
        label = "Best MP4",
        formatSelector = "bestvideo[ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best"
    ),
    P1080(
        label = "1080p",
        formatSelector = "bestvideo[height<=1080][ext=mp4]+bestaudio[ext=m4a]/best[height<=1080][ext=mp4]/best[height<=1080]"
    ),
    P720(
        label = "720p",
        formatSelector = "bestvideo[height<=720][ext=mp4]+bestaudio[ext=m4a]/best[height<=720][ext=mp4]/best[height<=720]"
    ),
    P480(
        label = "480p",
        formatSelector = "bestvideo[height<=480][ext=mp4]+bestaudio[ext=m4a]/best[height<=480][ext=mp4]/best[height<=480]"
    ),
    AUDIO_M4A(
        label = "Audio (M4A)",
        formatSelector = "bestaudio[ext=m4a]/bestaudio",
        isAudioOnly = true
    )
}
