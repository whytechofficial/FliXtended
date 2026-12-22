enum VideoProviderType {
  directVixSrc,
  directCastle,
  directNetMirror,
  directSomnath,
  directKanchipuram,
  directMxPlayer,
  directYoutube,
  directDramacool,
  scraperApi,
}

class VideoProvider {
  const VideoProvider({
    required this.fullName,
    required this.codeName,
    this.alias,
    this.content,
    this.type = VideoProviderType.directVixSrc,
    this.apiId,
  });

  /// Provider name supplied by the service. This is kept for diagnostics.
  final String fullName;

  /// A unique in-app identifier. Scraper IDs are namespaced so they cannot
  /// collide with a direct provider that has the same upstream ID.
  final String codeName;

  /// User-facing name supplied by the scraper API.
  final String? alias;

  /// Human-readable catalogue/language coverage supplied by the scraper.
  final String? content;
  final VideoProviderType type;
  final String? apiId;

  String get displayName {
    final value = alias?.trim();
    return value == null || value.isEmpty ? fullName : value;
  }

  /// One-line description of what this source can stream. Prefers the
  /// scraper-supplied [content] blurb and falls back to the provider kind for
  /// sources that do not advertise one, such as [directVixSrc].
  String get contentDescription {
    final value = content?.trim();
    if (value != null && value.isNotEmpty) return value;
    return type == VideoProviderType.scraperApi
        ? 'Streaming provider'
        : 'Direct provider';
  }

  static const directVixSrc = VideoProvider(
    fullName: 'VixSrc',
    alias: 'VixSrc Direct',
    codeName: 'direct:vixsrc',
    type: VideoProviderType.directVixSrc,
    apiId: 'vixsrc',
  );

  static const directCastle = VideoProvider(
    fullName: 'Hampi',
    alias: 'Hampi',
    codeName: 'direct:castle',
    type: VideoProviderType.directCastle,
    apiId: 'castle',
  );

  static const directNetMirror = VideoProvider(
    fullName: 'Nalanda',
    alias: 'Nalanda',
    codeName: 'direct:netmirror',
    content: 'Movies and TV | Multi-quality MP4 | Subtitles',
    type: VideoProviderType.directNetMirror,
    apiId: 'netmirror',
  );

  static const directSomnath = VideoProvider(
    fullName: 'Somnath',
    alias: 'Somnath',
    codeName: 'direct:somnath',
    content: 'Movies & Series | Multi-audio dubs | 1080p',
    type: VideoProviderType.directSomnath,
    apiId: 'somnath',
  );

  static const directKanchipuram = VideoProvider(
    fullName: 'Kanchipuram',
    alias: 'Kanchipuram',
    codeName: 'direct:kanchipuram',
    content:
        'Movies & Series | Multi-audio dubs | Hindi · Tamil · Telugu · Malayalam · Kannada',
    type: VideoProviderType.directKanchipuram,
    apiId: 'kanchipuram',
  );

  static const directMxPlayer = VideoProvider(
    fullName: 'Dholavira',
    alias: 'Dholavira',
    codeName: 'direct:mxplayer',
    content: 'Movies and TV | Indian catalog | HLS',
    type: VideoProviderType.directMxPlayer,
    apiId: 'mxplayer',
  );

  static const directYoutube = VideoProvider(
    fullName: 'Travancore',
    alias: 'Travancore',
    codeName: 'direct:youtube',
    content: 'Movies | Official YouTube channels | Best available quality',
    type: VideoProviderType.directYoutube,
    apiId: 'youtube',
  );

  static const directDramacool = VideoProvider(
    fullName: 'Madurai',
    alias: 'Madurai',
    codeName: 'direct:dramacool',
    content: 'Asian drama | K/C/J-drama | Subtitles',
    type: VideoProviderType.directDramacool,
    apiId: 'dramacool',
  );

  /// Default provider priority for fresh installs: scraper sources first
  /// (Zeila, Abyssinia, Gura, Karamara), then the direct providers
  /// (Hampi, Nalanda, Travancore, Madurai), then the rest of the scraper catalog.
  static const defaultOrder = <String>[
    'scraper:movy', // Zeila
    'scraper:cinejoy', // Abyssinia
    'scraper:vidup', // Gura
    'scraper:aethoflix', // Karamara
    'direct:netmirror', // Nalanda
    'direct:somnath', // Somnath (1080p orion multi-audio)
    'direct:kanchipuram', // Kanchipuram (multi-audio dubs)
    'direct:castle', // Hampi
    // 'direct:mxplayer' (Dholavira) parked 2026-12-18 — retired into Prime Video.
    'direct:youtube', // Travancore
    'direct:dramacool', // Madurai
    'scraper:reelix', // Entoto
    'scraper:animekai', // Lalibela
    'scraper:animeyy', // Magdala
    'scraper:animepahe', // Maychew
    'scraper:stellar', // Debre Tabor
    'scraper:viv', // Kaffa
    'scraper:asiaflix', // Adulis
    'scraper:aether', // Yeha
    'scraper:kisskh', // Chelenqo
    'scraper:yoturkish', // Sebastopol
    'direct:vixsrc', // VixSrc Direct
  ];

  factory VideoProvider.scraper({
    required String id,
    required String name,
    String? alias,
    String? content,
  }) {
    return VideoProvider(
      fullName: name,
      alias: alias,
      content: content,
      codeName: 'scraper:$id',
      type: VideoProviderType.scraperApi,
      apiId: id,
    );
  }
}

/// Applies a persisted provider preference to the providers currently
/// advertised by the backend.
///
/// Missing providers are ignored. Newly advertised providers are inserted at
/// their indexes in the current backend catalog, while providers already in
/// the preference retain their custom relative order. Provider codes, rather
/// than display names, keep the preference stable when names change.
abstract final class VideoProviderOrder {
  static List<VideoProvider> apply(
    Iterable<VideoProvider> availableProviders,
    Iterable<String> preferredCodes,
  ) {
    // Materialize a de-duplicated catalog first so a malformed duplicate API
    // entry cannot shift the insertion index of providers that follow it.
    final catalog = <VideoProvider>[];
    final remaining = <String, VideoProvider>{};
    for (final provider in availableProviders) {
      if (!remaining.containsKey(provider.codeName)) {
        catalog.add(provider);
        remaining[provider.codeName] = provider;
      }
    }

    final ordered = <VideoProvider>[];
    for (final code in preferredCodes) {
      final provider = remaining.remove(code);
      if (provider != null) ordered.add(provider);
    }

    // Anything left was not known when the preference was saved. Place each
    // such provider at its API index instead of demoting it behind the user's
    // entire custom order. Increasing catalog indexes also preserve API order
    // when several providers are introduced at once.
    for (var catalogIndex = 0; catalogIndex < catalog.length; catalogIndex++) {
      final provider = catalog[catalogIndex];
      if (remaining.remove(provider.codeName) == null) continue;

      final insertionIndex =
          catalogIndex < ordered.length ? catalogIndex : ordered.length;
      ordered.insert(insertionIndex, provider);
    }
    return ordered;
  }
}
