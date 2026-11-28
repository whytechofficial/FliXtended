import 'package:flixquest/services/tmdb_endpoints.dart';
import 'package:http/http.dart' as http;

/// Routes the real TMDB HTTP client to a local dependency fixture. Requests to
/// the proxy keep their complete destination query, including reserved text.
class TmdbRoutingClient extends http.BaseClient {
  TmdbRoutingClient(this.directBase);

  final Uri directBase;
  final http.Client _transport = http.Client();

  /// Hosts whose traffic belongs to TMDB: the public API host the tests
  /// were written against, and every host in the app's fallback chain
  /// ([tmdbEndpoints]) — the primary worker, the second-account worker,
  /// Deno, and direct TMDB. Without all of them, a chain probe escapes
  /// to the real worker and the fixture never sees it: the real worker
  /// answers the probe with TMDB's own 401 JSON, which the probe counts
  /// as reachable, so the route switches away from the proxy under test.
  static bool _isTmdbHost(String host) =>
      host == 'api.themoviedb.org' ||
      tmdbEndpoints.any((e) => Uri.parse(e.apiBase).host == host);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    if (!_isTmdbHost(request.url.host)) {
      return _transport.send(request);
    }
    final uri = directBase.replace(
      path: '${directBase.path}${request.url.path}',
      query: request.url.query,
    );
    return _transport.send(http.Request(request.method, uri)
      ..headers.addAll(request.headers)
      ..followRedirects = request.followRedirects);
  }

  @override
  void close() => _transport.close();
}
