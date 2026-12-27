<p align="center">
  <img alt="FliXtended" src="assets/images/flixtended_ribbon_mark.png" width="180">
</p>

<h1 align="center">FliXtended</h1>

<p align="center">
  <strong>A modern, open-source streaming application for Movies, TV Shows, and Live TV built with Flutter.</strong><br>
  Optimized for <strong>Android Mobile, Tablets</strong>, and <strong>Android TV (10-Foot UI)</strong>.<br>
  A fork of <a href="https://github.com/BeamlakAschalew/flixquest">FlixQuest</a> with its own identity — charcoal and gold,
  Material 3, regional language rows, and its own domain links.
</p>

<p align="center">
  <img src="https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter&logoColor=white" alt="Flutter">
  <img src="https://img.shields.io/badge/Dart-3.x-0175C2?logo=dart&logoColor=white" alt="Dart">
  <img src="https://img.shields.io/badge/Platform-Android%20%7C%20Android%20TV-3DDC84?logo=android&logoColor=white" alt="Platform">
  <img src="https://img.shields.io/badge/Version-4.5.0-blue" alt="Version">
  <img src="https://img.shields.io/badge/License-GPL--3.0-green" alt="License">
</p>

<p align="center">
  📥 <strong>Latest release: v4.5.0</strong> —
  <a href="https://github.com/whytechofficial/FliXtended/releases/tag/v4.5.0">Download the APK</a> ·
  <a href="https://flixtended.pages.dev">Website</a> ·
  <a href="https://t.me/FliXtended">Telegram</a><br>
  📺 <strong>Android TV / Fire TV:</strong> open the Downloader app and enter code <strong>1097976</strong> to install the latest release on your TV.
</p>

---

## 🆚 Why FliXtended?

FliXtended is a fork of FlixQuest, built for viewers in India, with additional sources for Indian cinema, Asian drama and older films, free Indian live television, dedicated live sports coverage, and a distinct visual identity.

- **India-first discovery** — Trending rows in Malayalam, Tamil, Hindi and Telugu sit alongside the world charts, and Indian titles are tried on Nalanda, Somnath, Kanchipuram, Hampi and Travancore first, in that order.
- **Indian movie sources** — Nalanda (NetMirror), Somnath (MoonFlix), Kanchipuram (MovieBox) and Hampi (Castle) are direct providers built into the app, with HD quality and multi-audio dubs (Hindi, Tamil, Telugu, Malayalam, Kannada). They continue to work even if the scraper backend is unavailable.
- **Multi-audio, switchable mid-movie** — Pick your language from the Audio menu while the movie plays; switching works across the Indian providers.
- **Surprise Me** — Tap the dice and discover something new, with smarter recommendations that put your language first, then era, genre and cast.
- **Asian drama — Madurai** — Madurai (Dramacool) is a dedicated source for K-Drama and Asian drama.
- **Older films — Travancore** — Travancore (YouTube) is a dedicated source for older films, with official channels listed first, correct release-year and language matching, and playback in the best quality the source provides — up to 1080p and beyond where available.
- **Free Indian live TV — Ganga** — Ganga provides 342 free Indian channels from a playlist bundled with the app, requiring no server.
- **Live sports — Kaveri** — Kaveri is a dedicated live sports source, with an Events screen for today's matches and 99 sports channels.
- **Reliable playback** — TMDB metadata is served through a fallback proxy chain, so details and posters load even where TMDB is blocked, and the direct providers above continue to play when the scraper backend is down.
- **Distinct identity** — A charcoal (#111315) and gold (#D89838) Material 3 design with a ribbon-F mark, and QR sign-in to sign the TV in from a phone.

## ✨ Features

### 🎬 Extensive Movie & TV Show Catalog

- **Discovery Feeds**: Categorized home feeds with shimmer loading effects — Trending, Top 10 This Week, New Releases, Upcoming, and Popular.
- **Regional Language Rows**: Trending rows in Malayalam, Tamil, Hindi, and Telugu beside the world charts, so the next thing you watch feels like home.
- **Detailed Media Pages**: Media details featuring trailers, cast & crew filmographies, user reviews, and intelligent "More Like This" recommendations powered by TMDB.
- **Explore & Filter**: Filter content by genre, release year, streaming provider, country, or sort order, alongside a random discovery tool.
- **TV Seasons & Episodes**: Interactive episode browser with episode thumbnails, descriptions, air dates, and quick episode switcher sheets.

### 📺 Android TV (10-Foot UI Experience)

- **D-Pad Focus Navigation**: Native TV remote control navigation with directional keymaps and focus memory.
- **TV Home Shell & Rail**: TV navigation rail, catalog screens, and hero banners designed specifically for large screens.
- **TV Search & History**: Remote-friendly search interface with recent search query history.
- **Automatic Presentation Detection**: Automatically detects TV devices and adapts the interface between mobile touch and TV 10-foot layout.
- **QR sign-in with your phone**: the TV shows a QR code and an 8-character code — sign in from the phone app (Account › Sign in a TV) and the TV signs in as your account. Codes last 10 minutes and work once.

### 📡 Free Live TV & Sports Streaming

- **Four live sources**: Awash (DaddyLive) and Abay (NTV) for 24/7 TV channels and scheduled live sports events; Ganga, a bundled playlist of 342 channels that needs no server; and Kaveri for live sports, with an Events screen for today's matches plus 99 sports channels.
- **Category Browsing & Search**: Search channels by name, filter by category, and view local time-formatted schedules.
- **Stream Recovery & Buffering**: Smart playback recovery (90-second window), auto-reconnect, and optimized live buffering.
- **Local Caching**: Fast SQLite caching for live channels and event schedules.

### 🚀 Multi-Source Video Providers & Scraper API v2

- **Dynamic Provider System**: Integrated with the FlixQuest Scraper API v2 backend for scraping high-quality streams.
- **Live Provider Health Status**: Real-time provider uptime monitoring (`/providers/status`) with in-app status indicators.
- **Direct providers, built in**: Nalanda (NetMirror — HD with multi-audio dubs), Somnath (MoonFlix — 1080p multi-audio for Indian titles), Kanchipuram (MovieBox — up to 1080p+ with Hindi, Tamil, Telugu, Malayalam and Kannada audio), Hampi (Castle), Travancore (YouTube — old films from official channels first, best available quality) and Madurai (Dramacool — Asian drama), plus VixSrc Direct. They keep working even if the scraper backend goes down.
- **Copyable diagnostics**: Every provider and Live TV channel can copy a diagnostic report from the player, so a playback problem can be pasted to the community and fixed faster.
- **Custom Provider Prioritization**: Reorder and prioritize your preferred streaming providers in Settings.
- **Stream Formats**: Full support for HLS (.m3u8), DASH (.mpd), and direct MP4 streams with custom header support.

### 💬 Comprehensive Subtitle Management

- **Automatic External Subtitles**: Multi-language subtitle search and retrieval powered by Wyzie Subtitles API.
- **Local Subtitle Upload**: Pick and load local `.srt` or `.vtt` subtitle files directly from your device storage.
- **Subtitle Customization**: Adjust font size, text color, background color, and visual styling presets.
- **Encoding & HI Support**: Smart character encoding handling (UTF-8, Latin1, ASCII) and Hearing-Impaired (HI) tags.

### 📥 Offline Downloads

- **Background Downloads**: Download movies and TV episodes with background download management and progress notifications.
- **Aspect Ratio Normalization**: Built-in video exporter with square-pixel aspect ratio normalization.
- **Subtitle Bundling**: Automatically export and bundle subtitles with downloaded videos for offline viewing.
- **Offline Player**: Dedicated offline library and media player for downloaded files.

### 🎨 Modern UI, Ambient Glow & Seasonal Themes

- **Phosphor Icons**: Clean, consistent icon set using Phosphor Flutter icons across the entire app.
- **Ambient Mode**: Dynamic color palette extraction from movie/show posters and backdrops for an immersive ambient background glow.
- **Charcoal & Gold Identity**: FliXtended's own charcoal (#111315) and gold (#D89838) theme, Material 3 throughout, with a ribbon-F mark.
- **Occasional & Seasonal Themes**: Dynamic holiday themes (Christmas, New Year, Halloween, Valentine's Day, Easter, Eid, Diwali, Ethiopian New Year, etc.) with animated vector particle overlays (snow, fireworks, bats, hearts, adey flowers, confetti, stars, sparkles). Configurable via Firebase Remote Config.
- **Themes**: Light, Dark, AMOLED Pure Black, and Material 3 Dynamic Color palettes.

### Advertising

- Centrally configured Adsterra WebView banners replace Start.io across existing phone, tablet, and Android TV slots.
- Firebase Remote Config controls network/TV switches, banner codes, six supported sizes, and per-placement overrides with width fallbacks.
- Hosted `/ads` announcements can stack above network banners or take priority. TV ads remain display-only.
- Setup: [Remote Config advertising guide](docs/firebase_remote_config.md#activate-adsterra-banners) and [configured banner catalog](docs/adsterra_banners.json), with a [blank template](docs/adsterra_banners.example.json) for other accounts.

### 🔐 User Profiles & Cloud Synchronization

- **Firebase Authentication**: User accounts with email/password authentication, profile management, and account deletion.
- **Cross-Device Bookmark Sync**: Dual-layer bookmark synchronization between local SQLite and Cloud Firestore.
- **Recently Watched & Resume**: Track watch progress across movies and episodes with quick resume playback. Continue Watching resumes on the provider you actually watched on, and finished titles get their own Watched row.

### 🌍 Multi-Language Localization

- Complete internationalization powered by `easy_localization` supporting multiple languages including English, Spanish, Arabic, Hindi, and more.

---

## 📱 Screenshots

<table style="border: none;">
  <tr>
    <td align="center"><b>Home & Discovery</b><br><img src="docs/screenshots/movies-home.jpg" alt="Home Screen" width="220"/></td>
    <td align="center"><b>Movie Details</b><br><img src="docs/screenshots/movie-detail.jpg" alt="Movie Details" width="220"/></td>
    <td align="center"><b>Series Details</b><br><img src="docs/screenshots/series-detail.jpg" alt="Series Details" width="220"/></td>
    <td align="center"><b>Seasons & Episodes</b><br><img src="docs/screenshots/season-detail.jpg" alt="Seasons & Episodes" width="220"/></td>
  </tr>
  <tr>
    <td align="center"><b>Episode Browser</b><br><img src="docs/screenshots/episodes.jpg" alt="Episode Browser" width="220"/></td>
    <td align="center"><b>Watch & Download</b><br><img src="docs/screenshots/episode-detail.jpg" alt="Episode Detail" width="220"/></td>
    <td align="center"><b>Offline Downloads</b><br><img src="docs/screenshots/downloads.jpg" alt="Offline Downloads" width="220"/></td>
    <td align="center"><b>Live TV & Sports</b><br><img src="docs/screenshots/live-tv.jpg" alt="Live TV" width="220"/></td>
  </tr>
  <tr>
    <td colspan="4" align="center"><b>Immersive Video Player</b><br><img src="docs/screenshots/player.jpg" alt="Video Player" width="800"/></td>
  </tr>
</table>

---

## ⚙️ Environment Variables & API Keys

Environment values are compiled into the app with obfuscation by `lib/core/config/app_secrets.dart`. `.env` is never bundled as a file. Create a `.env` file in the root directory of the project, then generate the Dart values:

```env
# Required: TMDB API Key for movie and TV show metadata
TMDB_API_KEY="your_tmdb_api_key"

# Required: FlixQuest Scraper API v2 instance URL
FLIXQUEST_API_URL="https://your-flixquest-api-instance.com"

# Optional: Mixpanel project token for general analytics
# (Mixpanel ships inert in FliXtended builds — the key is blanked.)
MIXPANEL_API_KEY="your_mixpanel_api_key"
```

### Obtaining API Keys

- **TMDB API Key**: Register at [The Movie Database (TMDB)](https://developer.themoviedb.org/v3/reference/intro/authentication#api-key-quick-start) to get your free API key.
- **FlixQuest Scraper API**: The scraper service is closed-source and run by the upstream project. For API access or self-hosting inquiries, reach out through the FliXtended community on [Telegram](https://t.me/FliXtended).
- **Mixpanel Token** _(Optional)_: Create a free account at [Mixpanel](https://mixpanel.com).

---

## 🕷️ Scraper API v2

FliXtended resolves streaming sources through the FlixQuest Scraper API v2 backend (the upstream project's service). The backend itself is closed-source.

The client-side API contract and payload schemas are documented in [`openapi.json`](openapi.json).

Key endpoints consumed by the app:

- `GET /providers`: Discovers available and enabled video providers.
- `GET /providers/status`: Fetches live provider health status, latency, and uptime.
- `GET /stream-movie`: Scrapes streaming links for movies using TMDB ID.
- `GET /stream-tv`: Scrapes streaming links for TV episodes using TMDB ID, season, and episode number.
- `GET /subtitles/search`: Searches every subtitle provider for a movie or episode and returns one combined catalog.
- `GET /subtitles/{provider}/{id}`: Downloads a subtitle file. The API converts and re-encodes it, so the app never contacts a subtitle host directly.
- `POST /stream-size`: Estimates the byte size behind a stream token so the quality picker can show sizes.
- `GET /api/v2/intro`: Retrieves branded intro video configuration.

---

## 🔥 Firebase Configuration

FliXtended uses Firebase for several services:

| Service                       | Purpose                                                                                                                                                                                                                             |
| ----------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Firebase Authentication**   | User authentication, profile management, and session handling.                                                                                                                                                                      |
| **Cloud Firestore**           | Cloud bookmark synchronization across multiple devices.                                                                                                                                                                             |
| **Firebase Remote Config**    | Dynamic configuration for feature toggles (Watch now, Download, Live TV), app logos, seasonal themes, and vector animation effects. See [`docs/firebase_remote_config.md`](docs/firebase_remote_config.md) for full schema details. |
| **Firebase Cloud Messaging**  | Background notifications and alerts.                                                                                                                                                                                                |
| **Firebase In-App Messaging** | Dynamic in-app banners and update notices.                                                                                                                                                                                          |
| **Firebase Analytics**        | Usage and performance analytics.                                                                                                                                                                                                    |

> **Note**: To connect to your own Firebase project, place your `google-services.json` inside `android/app/`.

---

## ▶️ Custom `better_player` Package

This repository uses a customized version of `better_player` (`better_player_plus`), published at [github.com/whytechofficial/better_player_plus](https://github.com/whytechofficial/better_player_plus).

FliXtended's checkout carries additional player fixes on top of that copy — the ClearKey DRM handling that makes Kaveri live sports play, plus the player-control styling.

You can configure it in `pubspec.yaml` using a local path or git URL:

```yaml
better_player_plus:
  git:
    url: https://github.com/whytechofficial/better_player_plus.git
```

Or reference a local sibling directory:

```yaml
better_player_plus:
  path: ../flixquest-betterplayer
```

---

## 🛠️ Getting Started & Build Instructions

### Prerequisites

- **Flutter SDK**: `>=3.0.0 <4.0.0`
- **Dart SDK**: `^3.0.0`
- **Android SDK / NDK**: Android SDK 34+, Java 17

### Installation Steps

1. **Clone the repository**:

   ```bash
   git clone https://github.com/whytechofficial/FliXtended.git
   cd FliXtended
   ```

2. **Clone the custom better_player repository** (if using local path):

   ```bash
   cd ..
   git clone https://github.com/whytechofficial/better_player_plus.git flixquest-betterplayer
   cd FliXtended
   ```

3. **Configure Environment Variables**:
   Create a `.env` file in the project root:

   ```bash
   cp .env.example .env # or create a new .env file with your keys
   dart run build_runner build --delete-conflicting-outputs
   ```

4. **Install Dependencies**:

   ```bash
   flutter pub get
   ```

5. **Run the Application**:
   - For Android Mobile / Tablet:

     ```bash
     flutter run
     ```

   - For Android TV (Emulator or connected TV device):

     ```bash
     flutter run -d <tv-device-id>
     ```

   The app detects TV or mobile mode automatically by default. If a custom ROM
   reports the wrong device type, choose **Settings → Appearance → App mode →
   TV** or **Mobile**. The interface switches immediately and the choice is saved
   across launches. Choose **Automatic** to return to device detection.

   Android has two flavors: `prod` (the default) and `dev`. To test real banner
   ads using Firebase's `banner_ad_network_test` selector, run the dev flavor:

   ```bash
   flutter run --flavor dev
   flutter run --flavor dev --release
   ```

   The test selector works in dev debug/profile/release builds. Prod ignores it
   in every build mode. See [banner testing setup](docs/firebase_remote_config.md#test-real-banners-in-development).
   Both flavors reuse the existing Android package and Firebase registration;
   they share an install slot. The dev launcher label is **FliXtended Dev**.

6. **Build Release APK**:

   ```bash
   flutter build apk --release
   ```

   This uses the default `prod` flavor and outputs
   `build/app/outputs/flutter-apk/app-prod-release.apk`. You can also specify
   `--flavor prod` explicitly. A development release APK is built with
   `flutter build apk --flavor dev --release`.

   For smaller per-device downloads, also build split APKs:

   ```bash
   flutter build apk --release --split-per-abi
   ```

   The update screen downloads the APK matching the device's CPU. Publish each
   split APK's link in Remote Config under `app_download_url_arm64_v8a`,
   `app_download_url_armeabi_v7a` and `app_download_url_x86_64`, and keep the
   universal APK in `app_download_url`. A device whose ABI can't be read, or
   whose key is empty, downloads the universal APK.

---

## 🤝 Contributing

Contributions, feature suggestions, design ideas, and translations are always welcome!

- **Pull Requests**: Please ensure your code passes static analysis and is properly formatted:

  ```bash
  dart format .
  flutter test
  ```

- **Issue Reports**: Please follow the provided issue templates when opening bugs or feature requests.

---

## ⚠️ Disclaimer

- The developers of this application have no affiliation with content providers like TMDB, DaddyLive, or any third-party streaming websites.
- FliXtended **does not host or upload any video content**. All media is retrieved via public scrapers and third-party APIs.
- In case of copyright infringement, please contact the responsible hosting services or source providers directly.

---

<div align="center">
  <h3>Support the Project</h3>
  <a href="https://www.buymeacoffee.com/AadilSamjeed">
    <img src="https://img.buymeacoffee.com/button-api/?text=Buy%20me%20a%20coffee&emoji=%E2%98%95&slug=AadilSamjeed&button_colour=FFDD00&font_colour=ffffff&font_family=Cookie&outline_colour=000000&coffee_colour=FFDD00" height="60" alt="Buy Me A Coffee">
  </a>
</div>

---

### 🙏 Credits & Integrations

- **FlixQuest by Beamlak Aschalew**: The original app FliXtended builds on.
- **TMDB API**: Media metadata, cast, crew, and artwork.
- **Phosphor Icons**: Beautiful, consistent icon pack (`phosphor_flutter`).
- **Matinee Flutter**: Initial UI inspiration and base architecture (`bimsina/Matinee-Flutter`).

---

<p align="center">
  <strong>© 2026 FliXtended</strong><br>
  Built on FlixQuest. Made for the way we watch.
</p>
