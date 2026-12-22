package com.example.linksaver.data

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.util.UUID

class VideoDownloaderRepository(private val context: Context) {

    @Volatile
    private var activeProcessId: String? = null

    suspend fun fetchMetadata(url: String): Result<VideoMetadata> = withContext(Dispatchers.IO) {
        runCatching {
            val platform = LinkParser.detectPlatform(url)
            require(platform != Platform.UNKNOWN) {
                "Only YouTube and X links are supported."
            }

            val info = YoutubeDL.getInstance().getInfo(url)
            VideoMetadata(
                url = url,
                title = info.title?.ifBlank { "Untitled video" } ?: "Untitled video",
                uploader = info.uploader?.ifBlank { platform.displayName } ?: platform.displayName,
                durationSeconds = info.duration.toLong().coerceAtLeast(0L),
                platform = platform
            )
        }
    }

    suspend fun download(
        url: String,
        quality: DownloadQuality,
        onProgress: (progressPercent: Float, etaSeconds: Long, statusLine: String) -> Unit
    ): Result<String> = withContext(Dispatchers.IO) {
        val tempDir = File(context.cacheDir, "linksaver_${System.currentTimeMillis()}").apply {
            mkdirs()
        }
        val processId = UUID.randomUUID().toString()
        activeProcessId = processId

        try {
            val outputTemplate = File(tempDir, "%(title).80s.%(ext)s").absolutePath
            val request = YoutubeDLRequest(url).apply {
                addOption("-f", quality.formatSelector)
                addOption("-o", outputTemplate)
                addOption("--no-playlist")
                addOption("--restrict-filenames")
                if (quality.isAudioOnly) {
                    addOption("-x")
                    addOption("--audio-format", "m4a")
                } else {
                    addOption("--merge-output-format", "mp4")
                }
            }

            YoutubeDL.getInstance().execute(request, processId) { progress, etaInSeconds, line ->
                onProgress(progress.coerceIn(0f, 100f), etaInSeconds, line)
            }

            val downloadedFile = tempDir.listFiles()
                ?.firstOrNull { it.isFile && it.length() > 0L }
                ?: error("Download finished, but no output file was created.")

            val savedLocation = saveToMediaStore(downloadedFile, quality.isAudioOnly)
            Result.success(savedLocation)
        } catch (e: Exception) {
            Result.failure(e)
        } finally {
            activeProcessId = null
            tempDir.deleteRecursively()
        }
    }

    fun cancelActiveDownload(): Boolean {
        val id = activeProcessId ?: return false
        return YoutubeDL.getInstance().destroyProcessById(id)
    }

    suspend fun updateEngine(): Result<String> = withContext(Dispatchers.IO) {
        runCatching {
            val status = YoutubeDL.getInstance().updateYoutubeDL(
                context,
                YoutubeDL.UpdateChannel._STABLE
            )
            when (status) {
                YoutubeDL.UpdateStatus.DONE -> "yt-dlp updated successfully."
                YoutubeDL.UpdateStatus.ALREADY_UP_TO_DATE -> "yt-dlp is already up to date."
                else -> "Update check finished."
            }
        }
    }

    private fun saveToMediaStore(sourceFile: File, isAudioOnly: Boolean): String {
        val fileName = sourceFile.name
        val mimeType = if (isAudioOnly) "audio/mp4" else "video/mp4"
        val relativeFolder = if (isAudioOnly) {
            "${Environment.DIRECTORY_MUSIC}/LinkSaver"
        } else {
            "${Environment.DIRECTORY_MOVIES}/LinkSaver"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val collection = if (isAudioOnly) {
                MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
            } else {
                MediaStore.Video.Media.EXTERNAL_CONTENT_URI
            }

            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativeFolder)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }

            val resolver = context.contentResolver
            val itemUri = resolver.insert(collection, values)
                ?: error("Could not create MediaStore entry for $fileName")

            try {
                resolver.openOutputStream(itemUri)?.use { output ->
                    FileInputStream(sourceFile).use { input ->
                        input.copyTo(output)
                    }
                } ?: error("Could not open output stream for $fileName")

                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                resolver.update(itemUri, values, null, null)
            } catch (e: Exception) {
                resolver.delete(itemUri, null, null)
                throw e
            }
            return "$relativeFolder/$fileName"
        } else {
            @Suppress("DEPRECATION")
            val baseDir = Environment.getExternalStoragePublicDirectory(
                if (isAudioOnly) Environment.DIRECTORY_MUSIC else Environment.DIRECTORY_MOVIES
            )
            val destDir = File(baseDir, "LinkSaver").apply { mkdirs() }
            val destFile = File(destDir, fileName)
            sourceFile.copyTo(destFile, overwrite = true)

            MediaScannerConnection.scanFile(
                context,
                arrayOf(destFile.absolutePath),
                arrayOf(mimeType),
                null
            )
            return destFile.absolutePath
        }
    }
}
