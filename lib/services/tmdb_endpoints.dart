/// The TMDB routes the app can use, in fallback order.
///
/// The app talks to TMDB through a proxy (Jio blocks api.themoviedb.org
/// directly), so a single proxy is a single point of failure: on 28 Nov 2026
/// the Cloudflare worker hit its free-plan daily limit (error 1027) and
/// Home failed for every user until the counter reset — and on 1 Dec 2026
/// both Cloudflare workers AND Deno were exhausted before midnight, so
/// every user was on direct TMDB anyway. The chain below is therefore
/// DIRECT FIRST (Aadil's decision, 1 Dec 2026, ~23:21 IST):
///
///   1. Direct TMDB — works for Airtel, Vi, BSNL and Wi-Fi users, who
///      never touch a worker at all. Only Jio users (direct blocked)
///      fall through to the workers below.
///   2. Cloudflare worker (first account) — the `jiofix` worker.
///   3. Cloudflare worker (second account) — `jiofix2`, its own free-plan
///      100k/day allowance (the limit is per account, not per worker).
///   4. Deno Deploy — same /ab + /im routing, own free quota.
///      Live at jiofix.whytechofficial.deno.net; shuts down April 2027.
///
/// The chain is probe-based: [TmdbConnectivity] tries each endpoint's
/// `/configuration` in order and uses the first that answers, with a
/// 4-second fail-safe timeout per probe — a Jio user whose direct probe
/// fails (or times out) moves on to the workers, and the working route
/// is then cached for 5 minutes so the direct probe is not re-paid on
/// every request. A dead endpoint is simply skipped, so a Deno
/// deployment that does not exist yet costs nothing.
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
