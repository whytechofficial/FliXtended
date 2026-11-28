/// The TMDB routes the app can use, in fallback order.
///
/// The app talks to TMDB through a proxy (Jio blocks api.themoviedb.org
/// directly), so a single proxy is a single point of failure: on 28 Nov 2026
/// the Cloudflare worker hit its free-plan daily limit (error 1027) and
/// Home failed for every user until the counter reset. The chain below is
/// the fallback Aadil approved the same evening:
///
///   1. Cloudflare worker (primary) — the `jiofix` worker.
///   2. Cloudflare worker (second account) — `jiofix2`, its own free-plan
///      100k/day allowance (the limit is per account, not per worker).
///   3. Deno Deploy (fallback) — same /ab + /im routing, own free quota.
///      Live at jiofix.whytechofficial.deno.net; shuts down April 2027.
///   4. Direct TMDB (last try) — works where TMDB is not blocked; Jio
///      users will still be stuck, which is why the proxies exist.
///
/// The chain is probe-based: [TmdbConnectivity] tries each endpoint's
/// `/configuration` in order and uses the first that answers. A dead
/// endpoint is simply skipped, so a Deno deployment that does not exist
/// yet costs nothing — the app falls through to direct TMDB and starts
/// using Deno on its own once it goes live, with no rebuild.
class TmdbEndpoint {
  const TmdbEndpoint({
    required this.id,
    required this.apiBase,
    required this.imageBase,
  });

  /// Short stable id, persisted as the last working route.
  final String id;

  /// API base without a trailing slash, e.g. `https://host/ab/3`.
  final String apiBase;

  /// Image base with a trailing slash, e.g. `https://host/im/`.
  final String imageBase;
}

const List<TmdbEndpoint> tmdbEndpoints = <TmdbEndpoint>[
  TmdbEndpoint(
    id: 'cloudflare',
    apiBase: 'https://jiofix.aadilsamjeed.workers.dev/ab/3',
    imageBase: 'https://jiofix.aadilsamjeed.workers.dev/im/',
  ),
  TmdbEndpoint(
    id: 'cloudflare2',
    apiBase: 'https://jiofix2.sanjidchelariofficial.workers.dev/ab/3',
    imageBase: 'https://jiofix2.sanjidchelariofficial.workers.dev/im/',
  ),
  TmdbEndpoint(
    id: 'deno',
    apiBase: 'https://jiofix.whytechofficial.deno.net/ab/3',
    imageBase: 'https://jiofix.whytechofficial.deno.net/im/',
  ),
  TmdbEndpoint(
    id: 'direct',
    apiBase: 'https://api.themoviedb.org/3',
    imageBase: 'https://image.tmdb.org/t/p/',
  ),
];

/// The endpoint the app currently uses.
///
/// A tiny holder on purpose: [TmdbConnectivity] writes it when a route
/// check concludes, and the `TMDB_API_BASE_URL` / `TMDB_BASE_IMAGE_URL`
/// getters read it — without either side importing the other (the
/// connectivity class already imports the api constants).
class TmdbEndpointState {
  TmdbEndpointState._();

  static final TmdbEndpointState instance = TmdbEndpointState._();

  TmdbEndpoint _current = tmdbEndpoints.first;

  TmdbEndpoint get current => _current;

  void setCurrent(TmdbEndpoint endpoint) {
    _current = endpoint;
  }

  /// Tests reset the global back to the primary between cases.
  void reset() {
    _current = tmdbEndpoints.first;
  }
}
