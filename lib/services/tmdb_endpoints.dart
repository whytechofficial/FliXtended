/// The TMDB routes the app can use, in fallback order.
///
/// The app talks to TMDB through a proxy (Jio blocks api.themoviedb.org
/// directly), so a single proxy is a single point of failure: on 28 Nov 2026
/// the Cloudflare worker hit its free-plan daily limit (error 1027) and
/// Home failed for every user until the counter reset — and on 1 Dec 2026
/// both Cloudflare workers were exhausted before midnight, so every user
/// was on direct TMDB anyway. The chain below is therefore DIRECT FIRST:
///
///   1. Direct TMDB (`api.themoviedb.org`) with key 1 — works for Airtel,
///      Vi, BSNL and Wi-Fi users, who never touch a worker at all.
///   2. Direct TMDB mirror (`api.tmdb.org`) with key 2 — spreads direct
///      traffic across a second key before falling back to workers.
///   3. Cloudflare worker (first account) — the `jiofix` worker, key 1.
///   4. Cloudflare worker (second account) — `jiofix2`, its own free-plan
///      100k/day allowance (the limit is per account, not per worker),
///      with key 1.
///
/// The chain is probe-based: [TmdbConnectivity] tries each endpoint's
/// `/configuration` in order and uses the first that answers, with a
/// 4-second fail-safe timeout per probe — a Jio user whose direct probes
/// fail (or time out) moves on to the workers, and the working route
/// is then cached for 5 minutes so the direct probes are not re-paid on
/// every request.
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
    id: 'direct',
    apiBase: 'https://api.themoviedb.org/3',
    imageBase: 'https://image.tmdb.org/t/p/',
  ),
  TmdbEndpoint(
    id: 'direct2',
    apiBase: 'https://api.tmdb.org/3',
    imageBase: 'https://image.tmdb.org/t/p/',
  ),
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
