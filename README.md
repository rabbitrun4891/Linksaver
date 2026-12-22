# LinkSaver (Android)

A Kotlin + Jetpack Compose Android app that downloads public, non-DRM videos and audio from **X (Twitter)** and **YouTube** links using [`youtubedl-android`](https://github.com/yausername/youtubedl-android) (an Android wrapper for `yt-dlp` and FFmpeg).

## Features
- **Platform detection:** Recognizes `youtube.com`, `youtu.be`, `youtube.com/shorts`, `x.com`, and `twitter.com` URLs.
- **Share sheet integration:** Share a link directly from the YouTube or X app into LinkSaver.
- **Preview before downloading:** Fetches title, creator, and duration before starting the download.
- **Quality & format picker:** Best MP4, 1080p, 720p, 480p, or Audio Only (M4A).
- **Live progress & cancellation:** Shows progress percentage, ETA, and a cancel button.
- **Scoped Storage friendly:** Exports finished videos to `Movies/LinkSaver` and audio files to `Music/LinkSaver` via `MediaStore`.
- **In-app engine update:** Includes an **Update yt-dlp** button so extractors stay current when platforms change.

## Project Setup
1. Open the `LinkSaver` folder in **Android Studio** (Koala/Ladybug or newer recommended).
2. Let Gradle sync. First sync will download `io.github.junkfood02.youtubedl-android` (`library` and `ffmpeg` v0.18.1) from Maven Central.
3. Run on an Android device or emulator running **Android 7.0 (API 24) or higher**.
   - Note: `youtubedl-android` bundles native Python and FFmpeg binaries, so the APK is larger than a typical Compose app. For release builds, consider enabling ABI splits in `app/build.gradle.kts`.

## Important Notes
- Use this app only for **public, non-DRM videos** that you own or have permission to download, and follow YouTube's and X's Terms of Service and local copyright laws.
- `youtubedl-android` and `ffmpeg` are licensed under **GPL-3.0**. If you distribute this app, review GPL-3.0 obligations.
- The **Gradle wrapper** (`gradlew`) isn't bundled in this archive; Android Studio will generate or download the matching Gradle version automatically when you open the project.
