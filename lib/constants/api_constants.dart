// ignore_for_file: non_constant_identifier_names, constant_identifier_names

import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../services/tmdb_endpoints.dart';

/// The API base of the TMDB endpoint the route check last proved working.
/// Follows [TmdbEndpointState.current] — direct TMDB, direct mirror, then
/// Cloudflare workers — and is read at call time, so a route switch
/// mid-session moves new requests without a restart.
String get TMDB_API_BASE_URL => TmdbEndpointState.instance.current.apiBase;
String? _remoteTmdbApiKey;
const String _compiledTmdbApiKey2 = String.fromEnvironment('TMDB_API_KEY_2');
String? _overrideTmdbApiKey2;

/// The TMDB API key used across all metadata and search endpoints.
///
/// Initially falls back to `dotenv.env['TMDB_API_KEY']` (compiled from `.env`).
/// If a non-empty key is fetched from Firebase Remote Config (`tmdb_api_key`),
/// it overrides this value at runtime.
String get TMDB_API_KEY =>
    _remoteTmdbApiKey ??
    (dotenv.isInitialized ? dotenv.env['TMDB_API_KEY'] : null) ??
    '';

set TMDB_API_KEY(String value) {
  final trimmed = value.trim();
  _remoteTmdbApiKey = trimmed.isNotEmpty ? trimmed : null;
}

/// The secondary TMDB API key, supplied at build time via
/// `--dart-define=TMDB_API_KEY_2=...`. Falls back to [TMDB_API_KEY] when
/// absent.
String get TMDB_API_KEY_2 {
  final override = _overrideTmdbApiKey2;
  if (override != null && override.isNotEmpty) return override;
  final compiled = _compiledTmdbApiKey2.trim();
  return compiled.isNotEmpty ? compiled : TMDB_API_KEY;
}

@visibleForTesting
set TMDB_API_KEY_2(String value) {
  final trimmed = value.trim();
  _overrideTmdbApiKey2 = trimmed.isNotEmpty ? trimmed : null;
}

/// Returns the TMDB API key for [endpoint]: key 2 for the `api.tmdb.org`
/// mirror (`direct2`) and key 1 ([TMDB_API_KEY]) for every other endpoint.
String tmdbApiKeyFor(TmdbEndpoint endpoint) {
  if (endpoint.id == 'direct2' ||
      Uri.tryParse(endpoint.apiBase)?.host == 'api.tmdb.org') {
    return TMDB_API_KEY_2;
  }
  return TMDB_API_KEY;
}

/// The TMDB API key for the endpoint [TmdbEndpointState.current] selected.
String get TMDB_ACTIVE_API_KEY =>
    tmdbApiKeyFor(TmdbEndpointState.instance.current);
String mixpanelKey = dotenv.env['MIXPANEL_API_KEY']!;
/// The image base of the TMDB endpoint the route check last proved
/// working. Same fallback chain as [TMDB_API_BASE_URL]: direct TMDB
/// first — only Jio users (direct blocked) fall through to a worker,
/// so their posters move to a worker with the API route.
String get TMDB_BASE_IMAGE_URL => TmdbEndpointState.instance.current.imageBase;
const String EMBED_BASE_MOVIE_URL =
    'https://www.2embed.to/embed/tmdb/movie?id=';
const String EMBED_BASE_TV_URL = 'https://www.2embed.to/embed/tmdb/tv?id=';
const String YOUTUBE_THUMBNAIL_URL = 'https://i3.ytimg.com/vi/';
const String YOUTUBE_BASE_URL = 'https://youtube.com/watch?v=';
const String FACEBOOK_BASE_URL = 'https://facebook.com/';
const String INSTAGRAM_BASE_URL = 'https://instagram.com/';
const String TWITTER_BASE_URL = 'https://twitter.com/';
const String IMDB_BASE_URL = 'https://imdb.com/title/';
const String TWOEMBED_BASE_URL = 'https://2embed.biz';
String flixquestApiUrl = dotenv.env['FLIXQUEST_API_URL']!;
