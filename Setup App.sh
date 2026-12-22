#!/usr/bin/env bash
set -e

echo "Pulling latest changes from GitHub..."
git pull || true

echo "Creating app/ folder structure..."
mkdir -p app/src/main/java/com/example/linksaver/data
mkdir -p app/src/main/java/com/example/linksaver/ui/theme
mkdir -p app/src/main/res/values

cat << 'LINKSAVER_EOF' > "app/build.gradle.kts"
plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
}

android {
    namespace = "com.example.linksaver"
    compileSdk = 35

    defaultConfig {
        applicationId = "com.example.linksaver"
        minSdk = 24
        targetSdk = 35
        versionCode = 1
        versionName = "1.0.0"

        ndk {
            abiFilters += listOf("x86", "x86_64", "armeabi-v7a", "arm64-v8a")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = "17"
    }

    buildFeatures {
        compose = true
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
        resources {
            excludes += "/META-INF/{AL2.0,LGPL2.1}"
        }
    }
}

dependencies {
    implementation(libs.androidx.core.ktx)
    implementation(libs.androidx.lifecycle.runtime.ktx)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.androidx.activity.compose)
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.ui)
    implementation(libs.androidx.ui.graphics)
    implementation(libs.androidx.ui.tooling.preview)
    implementation(libs.androidx.material3)
    implementation(libs.androidx.material.icons.extended)
    implementation(libs.kotlinx.coroutines.android)

    // yt-dlp + FFmpeg wrapper for Android (GPL-3.0)
    implementation(libs.youtubedl.library)
    implementation(libs.youtubedl.ffmpeg)

    debugImplementation(libs.androidx.ui.tooling)
}
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/proguard-rules.pro"
# Keep youtubedl-android and Jackson classes if minify is enabled
-keep class com.yausername.youtubedl_android.** { *; }
-keep class com.fasterxml.jackson.** { *; }
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/AndroidManifest.xml"
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">

    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission
        android:name="android.permission.WRITE_EXTERNAL_STORAGE"
        android:maxSdkVersion="28" />

    <application
        android:name=".LinkSaverApp"
        android:allowBackup="true"
        android:extractNativeLibs="true"
        android:label="@string/app_name"
        android:supportsRtl="true"
        android:theme="@style/Theme.LinkSaver"
        android:requestLegacyExternalStorage="true">

        <activity
            android:name=".MainActivity"
            android:exported="true"
            android:launchMode="singleTop"
            android:theme="@style/Theme.LinkSaver">

            <intent-filter>
                <action android:name="android.intent.action.MAIN" />
                <category android:name="android.intent.category.LAUNCHER" />
            </intent-filter>

            <!-- Accept links shared directly from X or YouTube -->
            <intent-filter>
                <action android:name="android.intent.action.SEND" />
                <category android:name="android.intent.category.DEFAULT" />
                <data android:mimeType="text/plain" />
            </intent-filter>
        </activity>
    </application>
</manifest>
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/LinkSaverApp.kt"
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
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/MainActivity.kt"
package com.example.linksaver

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.viewModels
import com.example.linksaver.ui.MainScreen
import com.example.linksaver.ui.MainViewModel
import com.example.linksaver.ui.theme.LinkSaverTheme

class MainActivity : ComponentActivity() {

    private val viewModel: MainViewModel by viewModels()

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        handleSharedIntent(intent)

        setContent {
            LinkSaverTheme {
                MainScreen(viewModel = viewModel)
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleSharedIntent(intent)
    }

    private fun handleSharedIntent(intent: Intent?) {
        if (intent?.action == Intent.ACTION_SEND && intent.type == "text/plain") {
            val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
            if (!sharedText.isNullOrBlank()) {
                viewModel.onSharedTextReceived(sharedText)
            }
        }
    }
}
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/data/LinkParser.kt"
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
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/data/VideoDownloaderRepository.kt"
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
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/data/VideoInfo.kt"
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
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/ui/MainScreen.kt"
package com.example.linksaver.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.VideoFile
import androidx.compose.material3.AssistChip
import androidx.compose.material3.Button
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.FilterChip
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.example.linksaver.data.DownloadQuality
import com.example.linksaver.data.Platform

@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable
fun MainScreen(viewModel: MainViewModel) {
    val state by viewModel.uiState.collectAsState()
    val clipboardManager = LocalClipboardManager.current

    Scaffold(
        topBar = {
            TopAppBar(
                title = { Text("LinkSaver") },
                actions = {
                    IconButton(
                        onClick = { viewModel.updateYtDlp() },
                        enabled = !state.isUpdatingEngine && !state.isDownloading
                    ) {
                        if (state.isUpdatingEngine) {
                            CircularProgressIndicator(
                                modifier = Modifier.size(20.dp),
                                strokeWidth = 2.dp
                            )
                        } else {
                            Icon(
                                imageVector = Icons.Default.Refresh,
                                contentDescription = "Update yt-dlp"
                            )
                        }
                    }
                }
            )
        }
    ) { innerPadding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(innerPadding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp)
        ) {
            Text(
                text = "Paste or share a public YouTube or X link to save video or audio to your device.",
                style = MaterialTheme.typography.bodyMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )

            OutlinedTextField(
                value = state.urlInput,
                onValueChange = viewModel::onUrlChanged,
                modifier = Modifier.fillMaxWidth(),
                label = { Text("YouTube or X URL") },
                placeholder = { Text("https://youtu.be/... or https://x.com/...") },
                singleLine = true,
                trailingIcon = {
                    IconButton(
                        onClick = {
                            clipboardManager.getText()?.text?.let(viewModel::onUrlChanged)
                        }
                    ) {
                        Icon(
                            imageVector = Icons.Default.ContentPaste,
                            contentDescription = "Paste link"
                        )
                    }
                }
            )

            if (state.urlInput.isNotBlank()) {
                AssistChip(
                    onClick = {},
                    label = { Text("Detected: ${state.detectedPlatform.displayName}") }
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = "Quality",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold
                )
                FlowRow(
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp)
                ) {
                    DownloadQuality.entries.forEach { quality ->
                        FilterChip(
                            selected = state.selectedQuality == quality,
                            onClick = { viewModel.onQualitySelected(quality) },
                            label = { Text(quality.label) },
                            enabled = !state.isDownloading
                        )
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(12.dp)
            ) {
                OutlinedButton(
                    onClick = { viewModel.fetchInfo() },
                    modifier = Modifier.weight(1f),
                    enabled = state.detectedPlatform != Platform.UNKNOWN &&
                        !state.isFetchingInfo &&
                        !state.isDownloading
                ) {
                    if (state.isFetchingInfo) {
                        CircularProgressIndicator(
                            modifier = Modifier.size(16.dp),
                            strokeWidth = 2.dp
                        )
                        Spacer(modifier = Modifier.size(8.dp))
                    }
                    Text("Preview")
                }

                if (state.isDownloading) {
                    OutlinedButton(
                        onClick = { viewModel.cancelDownload() },
                        modifier = Modifier.weight(1f)
                    ) {
                        Text("Cancel")
                    }
                } else {
                    Button(
                        onClick = { viewModel.startDownload() },
                        modifier = Modifier.weight(1f),
                        enabled = state.detectedPlatform != Platform.UNKNOWN && !state.isFetchingInfo
                    ) {
                        Icon(
                            imageVector = Icons.Default.Download,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp)
                        )
                        Spacer(modifier = Modifier.size(8.dp))
                        Text("Download")
                    }
                }
            }

            state.metadata?.let { info ->
                Card(
                    modifier = Modifier.fillMaxWidth(),
                    colors = CardDefaults.cardColors(
                        containerColor = MaterialTheme.colorScheme.surfaceVariant
                    )
                ) {
                    Column(
                        modifier = Modifier.padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        Text(
                            text = info.title,
                            style = MaterialTheme.typography.titleMedium,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            text = "${info.uploader} • ${info.platform.displayName}" +
                                if (info.durationSeconds > 0) " • ${formatDuration(info.durationSeconds)}" else "",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }

            if (state.isDownloading) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    LinearProgressIndicator(
                        progress = { (state.progressPercent / 100f).coerceIn(0f, 1f) },
                        modifier = Modifier.fillMaxWidth()
                    )
                    val etaText = if (state.etaSeconds > 0) " • ETA ${state.etaSeconds}s" else ""
                    Text(
                        text = "${state.progressPercent.toInt()}%$etaText",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }

            state.statusMessage?.let { msg ->
                Text(
                    text = msg,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.primary
                )
            }

            state.errorMessage?.let { err ->
                Text(
                    text = err,
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.error
                )
            }

            if (state.recentSaves.isNotEmpty()) {
                Spacer(modifier = Modifier.height(4.dp))
                Text(
                    text = "Saved this session",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold
                )
                state.recentSaves.forEach { path ->
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        Icon(
                            imageVector = Icons.Default.VideoFile,
                            contentDescription = null,
                            modifier = Modifier.size(18.dp),
                            tint = MaterialTheme.colorScheme.primary
                        )
                        Text(
                            text = path,
                            style = MaterialTheme.typography.bodySmall,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                }
            }
        }
    }
}

private fun formatDuration(totalSeconds: Long): String {
    val hours = totalSeconds / 3600
    val minutes = (totalSeconds % 3600) / 60
    val seconds = totalSeconds % 60
    return if (hours > 0) {
        String.format("%d:%02d:%02d", hours, minutes, seconds)
    } else {
        String.format("%d:%02d", minutes, seconds)
    }
}
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/ui/MainViewModel.kt"
package com.example.linksaver.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.example.linksaver.LinkSaverApp
import com.example.linksaver.data.DownloadQuality
import com.example.linksaver.data.LinkParser
import com.example.linksaver.data.Platform
import com.example.linksaver.data.VideoDownloaderRepository
import com.example.linksaver.data.VideoMetadata
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

data class MainUiState(
    val urlInput: String = "",
    val detectedPlatform: Platform = Platform.UNKNOWN,
    val selectedQuality: DownloadQuality = DownloadQuality.BEST_MP4,
    val metadata: VideoMetadata? = null,
    val isFetchingInfo: Boolean = false,
    val isDownloading: Boolean = false,
    val isUpdatingEngine: Boolean = false,
    val progressPercent: Float = 0f,
    val etaSeconds: Long = 0L,
    val statusMessage: String? = null,
    val errorMessage: String? = null,
    val recentSaves: List<String> = emptyList()
)

class MainViewModel(application: Application) : AndroidViewModel(application) {

    private val repository = VideoDownloaderRepository(application.applicationContext)
    private val _uiState = MutableStateFlow(MainUiState())
    val uiState: StateFlow<MainUiState> = _uiState.asStateFlow()

    private var downloadJob: Job? = null

    init {
        val app = getApplication<LinkSaverApp>()
        if (!app.isEngineReady) {
            _uiState.update {
                it.copy(errorMessage = "Download engine failed to initialize. Reinstall or check device ABI.")
            }
        }
    }

    fun onUrlChanged(newValue: String) {
        val extracted = LinkParser.extractFirstUrl(newValue)
        _uiState.update {
            it.copy(
                urlInput = newValue,
                detectedPlatform = LinkParser.detectPlatform(extracted),
                metadata = if (newValue != it.urlInput) null else it.metadata,
                errorMessage = null,
                statusMessage = null
            )
        }
    }

    fun onSharedTextReceived(sharedText: String) {
        val extracted = LinkParser.extractFirstUrl(sharedText)
        _uiState.update {
            it.copy(
                urlInput = extracted,
                detectedPlatform = LinkParser.detectPlatform(extracted),
                metadata = null,
                errorMessage = null,
                statusMessage = null
            )
        }
        if (LinkParser.isSupportedUrl(extracted)) {
            fetchInfo()
        }
    }

    fun onQualitySelected(quality: DownloadQuality) {
        _uiState.update { it.copy(selectedQuality = quality) }
    }

    fun fetchInfo() {
        val url = LinkParser.extractFirstUrl(_uiState.value.urlInput)
        if (!LinkParser.isSupportedUrl(url)) {
            _uiState.update {
                it.copy(errorMessage = "Paste a valid YouTube or X link first.")
            }
            return
        }

        viewModelScope.launch {
            _uiState.update {
                it.copy(
                    isFetchingInfo = true,
                    errorMessage = null,
                    statusMessage = "Fetching video details..."
                )
            }

            repository.fetchMetadata(url)
                .onSuccess { info ->
                    _uiState.update {
                        it.copy(
                            isFetchingInfo = false,
                            metadata = info,
                            detectedPlatform = info.platform,
                            statusMessage = null
                        )
                    }
                }
                .onFailure { error ->
                    _uiState.update {
                        it.copy(
                            isFetchingInfo = false,
                            statusMessage = null,
                            errorMessage = error.message ?: "Could not read video details."
                        )
                    }
                }
        }
    }

    fun startDownload() {
        val state = _uiState.value
        val url = LinkParser.extractFirstUrl(state.urlInput)
        if (!LinkParser.isSupportedUrl(url)) {
            _uiState.update {
                it.copy(errorMessage = "Paste a valid YouTube or X link first.")
            }
            return
        }
        if (state.isDownloading) return

        downloadJob = viewModelScope.launch {
            _uiState.update {
                it.copy(
                    isDownloading = true,
                    progressPercent = 0f,
                    etaSeconds = 0L,
                    errorMessage = null,
                    statusMessage = "Starting download..."
                )
            }

            val result = repository.download(
                url = url,
                quality = state.selectedQuality,
                onProgress = { percent, eta, _ ->
                    _uiState.update { current ->
                        current.copy(
                            progressPercent = percent,
                            etaSeconds = eta,
                            statusMessage = "Downloading ${percent.toInt()}%"
                        )
                    }
                }
            )

            result
                .onSuccess { savedPath ->
                    _uiState.update { current ->
                        current.copy(
                            isDownloading = false,
                            progressPercent = 100f,
                            statusMessage = "Saved to $savedPath",
                            recentSaves = listOf(savedPath) + current.recentSaves.take(9)
                        )
                    }
                }
                .onFailure { error ->
                    _uiState.update { current ->
                        current.copy(
                            isDownloading = false,
                            statusMessage = null,
                            errorMessage = error.message ?: "Download failed."
                        )
                    }
                }
        }
    }

    fun cancelDownload() {
        repository.cancelActiveDownload()
        downloadJob?.cancel()
        _uiState.update {
            it.copy(
                isDownloading = false,
                progressPercent = 0f,
                etaSeconds = 0L,
                statusMessage = "Download cancelled."
            )
        }
    }

    fun updateYtDlp() {
        if (_uiState.value.isUpdatingEngine || _uiState.value.isDownloading) return
        viewModelScope.launch {
            _uiState.update {
                it.copy(
                    isUpdatingEngine = true,
                    errorMessage = null,
                    statusMessage = "Checking for yt-dlp updates..."
                )
            }
            repository.updateEngine()
                .onSuccess { message ->
                    _uiState.update {
                        it.copy(
                            isUpdatingEngine = false,
                            statusMessage = message
                        )
                    }
                }
                .onFailure { error ->
                    _uiState.update {
                        it.copy(
                            isUpdatingEngine = false,
                            statusMessage = null,
                            errorMessage = error.message ?: "Update failed."
                        )
                    }
                }
        }
    }
}
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/ui/theme/Theme.kt"
package com.example.linksaver.ui.theme

import android.os.Build
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.dynamicDarkColorScheme
import androidx.compose.material3.dynamicLightColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext

private val LightColors = lightColorScheme(
    primary = Color(0xFF0057B8),
    secondary = Color(0xFF4A607A)
)

private val DarkColors = darkColorScheme(
    primary = Color(0xFF8AB4F8),
    secondary = Color(0xFFAABCCF)
)

@Composable
fun LinkSaverTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    dynamicColor: Boolean = true,
    content: @Composable () -> Unit
) {
    val colorScheme = when {
        dynamicColor && Build.VERSION.SDK_INT >= Build.VERSION_CODES.S -> {
            val context = LocalContext.current
            if (darkTheme) dynamicDarkColorScheme(context) else dynamicLightColorScheme(context)
        }
        darkTheme -> DarkColors
        else -> LightColors
    }

    MaterialTheme(
        colorScheme = colorScheme,
        content = content
    )
}
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/res/values/strings.xml"
<resources>
    <string name="app_name">LinkSaver</string>
</resources>
LINKSAVER_EOF

cat << 'LINKSAVER_EOF' > "app/src/main/res/values/themes.xml"
<resources>
    <style name="Theme.LinkSaver" parent="android:Theme.Material.Light.NoActionBar" />
</resources>
LINKSAVER_EOF

echo "Done creating app/ files! Staging and pushing..."
git add app
git commit -m "Add app folder" || true
git push
echo "All set! Check More -> Actions on GitHub for your Build Debug APK run."