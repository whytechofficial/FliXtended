// ignore_for_file: non_constant_identifier_names, constant_identifier_names

import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../services/tmdb_endpoints.dart';

/// The API base of the TMDB endpoint the route check last proved working.
/// Follows [TmdbEndpointState.current] — direct TMDB first, Cloudflare
/// workers, then Deno — and is read at call time, so a route switch
/// mid-session moves new requests without a restart.
String get TMDB_API_BASE_URL => TmdbEndpointState.instance.current.apiBase;
String? _remoteTmdbApiKey;

/// The TMDB API key used across all metadata and search endpoints.
///
/// Initially falls back to `dotenv.env['TMDB_API_KEY']` (compiled from `.env`).
/// If a non-empty key is fetched from Firebase Remote Config (`tmdb_api_key`),
/// it overrides this value at runtime.
String get TMDB_API_KEY =>
    _remoteTmdbApiKey ?? dotenv.env['TMDB_API_KEY'] ?? '';

set TMDB_API_KEY(String value) {
  final trimmed = value.trim();
  _remoteTmdbApiKey = trimmed.isNotEmpty ? trimmed : null;
}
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
