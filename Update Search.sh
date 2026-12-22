#!/usr/bin/env bash
set -e

echo "Pulling latest changes from GitHub..."
git pull || true

echo "Updating app files with YouTube search + nightly updater..."
cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/data/VideoInfo.kt"
package com.example.linksaver.data

data class VideoMetadata(
    val url: String,
    val title: String,
    val uploader: String,
    val durationSeconds: Long,
    val platform: Platform
)

data class SearchResult(
    val id: String,
    val title: String,
    val uploader: String,
    val durationSeconds: Long,
    val url: String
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
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.util.UUID

class VideoDownloaderRepository(private val context: Context) {

    @Volatile
    private var activeProcessId: String? = null

    suspend fun searchYouTube(query: String, limit: Int = 10): Result<List<SearchResult>> =
        withContext(Dispatchers.IO) {
            runCatching {
                val cleanQuery = query.trim()
                require(cleanQuery.isNotEmpty()) { "Enter a search term first." }

                val request = YoutubeDLRequest("ytsearch$limit:$cleanQuery").apply {
                    addOption("--flat-playlist")
                    addOption("--dump-single-json")
                    addOption("--skip-download")
                    addOption("--no-warnings")
                }

                val response = YoutubeDL.getInstance().execute(request)
                val root = JSONObject(response.out)
                val entries = root.optJSONArray("entries") ?: return@runCatching emptyList()

                buildList {
                    for (i in 0 until entries.length()) {
                        val item = entries.optJSONObject(i) ?: continue
                        val id = item.optString("id").ifBlank { continue }
                        val rawUrl = item.optString("url")
                        val watchUrl = when {
                            rawUrl.startsWith("http") -> rawUrl
                            else -> "https://www.youtube.com/watch?v=$id"
                        }
                        val uploader = item.optString("channel")
                            .ifBlank { item.optString("uploader") }
                            .ifBlank { "YouTube" }
                        val title = item.optString("title").ifBlank { "Untitled video" }
                        val duration = item.optDouble("duration", 0.0).toLong().coerceAtLeast(0L)

                        add(
                            SearchResult(
                                id = id,
                                title = title,
                                uploader = uploader,
                                durationSeconds = duration,
                                url = watchUrl
                            )
                        )
                    }
                }
            }
        }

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
                YoutubeDL.UpdateChannel._NIGHTLY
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

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/ui/MainViewModel.kt"
package com.example.linksaver.ui

import android.app.Application
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import com.example.linksaver.LinkSaverApp
import com.example.linksaver.data.DownloadQuality
import com.example.linksaver.data.LinkParser
import com.example.linksaver.data.Platform
import com.example.linksaver.data.SearchResult
import com.example.linksaver.data.VideoDownloaderRepository
import com.example.linksaver.data.VideoMetadata
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch

enum class AppTab {
    LINK,
    SEARCH
}

data class MainUiState(
    val selectedTab: AppTab = AppTab.LINK,
    val urlInput: String = "",
    val detectedPlatform: Platform = Platform.UNKNOWN,
    val selectedQuality: DownloadQuality = DownloadQuality.BEST_MP4,
    val metadata: VideoMetadata? = null,
    val searchQuery: String = "",
    val isSearching: Boolean = false,
    val searchResults: List<SearchResult> = emptyList(),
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

    fun onTabSelected(tab: AppTab) {
        _uiState.update { it.copy(selectedTab = tab, errorMessage = null) }
    }

    fun onSearchQueryChanged(query: String) {
        _uiState.update { it.copy(searchQuery = query, errorMessage = null) }
    }

    fun searchVideos() {
        val query = _uiState.value.searchQuery.trim()
        if (query.isEmpty()) {
            _uiState.update { it.copy(errorMessage = "Type something to search on YouTube.") }
            return
        }
        if (_uiState.value.isSearching) return

        viewModelScope.launch {
            _uiState.update {
                it.copy(
                    isSearching = true,
                    errorMessage = null,
                    statusMessage = "Searching YouTube..."
                )
            }

            repository.searchYouTube(query)
                .onSuccess { results ->
                    _uiState.update {
                        it.copy(
                            isSearching = false,
                            searchResults = results,
                            statusMessage = if (results.isEmpty()) "No videos found." else null
                        )
                    }
                }
                .onFailure { error ->
                    _uiState.update {
                        it.copy(
                            isSearching = false,
                            statusMessage = null,
                            errorMessage = error.message ?: "Search failed."
                        )
                    }
                }
        }
    }

    fun selectSearchResult(result: SearchResult) {
        _uiState.update {
            it.copy(
                selectedTab = AppTab.LINK,
                urlInput = result.url,
                detectedPlatform = Platform.YOUTUBE,
                metadata = VideoMetadata(
                    url = result.url,
                    title = result.title,
                    uploader = result.uploader,
                    durationSeconds = result.durationSeconds,
                    platform = Platform.YOUTUBE
                ),
                errorMessage = null,
                statusMessage = null
            )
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
                selectedTab = AppTab.LINK,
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

cat << 'LINKSAVER_EOF' > "app/src/main/java/com/example/linksaver/ui/MainScreen.kt"
package com.example.linksaver.ui

import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Download
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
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
import androidx.compose.material3.Tab
import androidx.compose.material3.TabRow
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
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
        ) {
            TabRow(selectedTabIndex = state.selectedTab.ordinal) {
                Tab(
                    selected = state.selectedTab == AppTab.LINK,
                    onClick = { viewModel.onTabSelected(AppTab.LINK) },
                    text = { Text("Link") }
                )
                Tab(
                    selected = state.selectedTab == AppTab.SEARCH,
                    onClick = { viewModel.onTabSelected(AppTab.SEARCH) },
                    text = { Text("Search YouTube") }
                )
            }

            Column(
                modifier = Modifier
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(16.dp)
            ) {
                if (state.selectedTab == AppTab.SEARCH) {
                    Text(
                        text = "Search public YouTube videos right in the app. Tap any result to load it for download. (X links work on the Link tab.)",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )

                    OutlinedTextField(
                        value = state.searchQuery,
                        onValueChange = viewModel::onSearchQueryChanged,
                        modifier = Modifier.fillMaxWidth(),
                        label = { Text("Search YouTube") },
                        placeholder = { Text("e.g. lo-fi beats, guitar lesson...") },
                        singleLine = true,
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                        keyboardActions = KeyboardActions(
                            onSearch = { viewModel.searchVideos() }
                        ),
                        trailingIcon = {
                            IconButton(
                                onClick = { viewModel.searchVideos() },
                                enabled = !state.isSearching
                            ) {
                                if (state.isSearching) {
                                    CircularProgressIndicator(
                                        modifier = Modifier.size(18.dp),
                                        strokeWidth = 2.dp
                                    )
                                } else {
                                    Icon(
                                        imageVector = Icons.Default.Search,
                                        contentDescription = "Search"
                                    )
                                }
                            }
                        }
                    )

                    Button(
                        onClick = { viewModel.searchVideos() },
                        modifier = Modifier.fillMaxWidth(),
                        enabled = state.searchQuery.isNotBlank() && !state.isSearching
                    ) {
                        Text(if (state.isSearching) "Searching..." else "Search")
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

                    state.searchResults.forEach { result ->
                        Card(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { viewModel.selectSearchResult(result) },
                            colors = CardDefaults.cardColors(
                                containerColor = MaterialTheme.colorScheme.surfaceVariant
                            )
                        ) {
                            Column(
                                modifier = Modifier.padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(4.dp)
                            ) {
                                Text(
                                    text = result.title,
                                    style = MaterialTheme.typography.titleSmall,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis
                                )
                                Text(
                                    text = result.uploader +
                                        if (result.durationSeconds > 0) " • ${formatDuration(result.durationSeconds)}" else "",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }
                } else {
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

git add app/src/main/java/com/example/linksaver/data/VideoInfo.kt \
        app/src/main/java/com/example/linksaver/data/VideoDownloaderRepository.kt \
        app/src/main/java/com/example/linksaver/ui/MainViewModel.kt \
        app/src/main/java/com/example/linksaver/ui/MainScreen.kt
git commit -m "Add in-app YouTube search and switch updater to nightly" || true
git push
echo "Done! Check More -> Actions on GitHub for the new APK build."