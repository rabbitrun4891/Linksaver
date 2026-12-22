package com.example.linksaver

import android.app.Application
import android.util.Log
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLException

class LinkSaverApp : Application() {

    var isEngineReady: Boolean = false
        private set

    override fun onCreate() {
        super.onCreate()
        try {
            YoutubeDL.getInstance().init(this)
            FFmpeg.getInstance().init(this)
            isEngineReady = true
        } catch (e: YoutubeDLException) {
            Log.e("LinkSaverApp", "Failed to initialize yt-dlp / FFmpeg", e)
            isEngineReady = false
        }
    }
}
