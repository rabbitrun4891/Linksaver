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
