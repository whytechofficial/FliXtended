// Offline dev tool to regenerate assets/awards/awards.json from Wikidata (CC0).
//
// Usage (from repo root):
//   dart run tool/generate_awards.dart
//
// Never imported or executed at app runtime. Queries Wikidata's public SPARQL
// endpoint for Academy Award (Oscar), Primetime Emmy, and Golden Globe WINNERS
// (P166 "award received", never P1411 "nominated for") linked to TMDB IDs
// (P4947 movie ID, P4985 TV series ID).

import 'dart:convert';
import 'dart:io';

const _endpoint = 'https://query.wikidata.org/sparql';
const _outputPath = 'assets/awards/awards.json';
const _maxBytes = 950 * 1024; // Stay well under 1 MB.
const _userAgent =
    'FliXtended-AwardsGenerator/1.0 (https://github.com/whytechofficial/FliXtended)';

class _AwardQuery {
  const _AwardQuery({
    required this.body,
    required this.mediaType,
    required this.sparql,
  });

  final String body; // oscar | emmy | globe
  final String mediaType; // movie | tv
  final String sparql;
}

const _queries = <_AwardQuery>[
  // Academy Awards (Oscars) — movies (P4947)
  _AwardQuery(
    body: 'oscar',
    mediaType: 'movie',
    sparql: '''
SELECT DISTINCT ?tmdbId ?awardLabel ?year WHERE {
  ?work wdt:P4947 ?tmdbId .
  ?work p:P166 ?stmt .
  ?stmt ps:P166 ?award .
  { ?award wdt:P31*/wdt:P279* wd:Q19020 . }
  UNION
  { ?award wdt:P361 wd:Q19020 . }
  UNION
  { VALUES ?award { wd:Q102427 wd:Q103360 wd:Q103916 wd:Q103618 wd:Q106291 wd:Q106301 wd:Q105861 wd:Q107258 wd:Q41417 wd:Q106800 } }
  OPTIONAL { ?stmt pq:P585 ?date . }
  OPTIONAL { ?stmt pq:P805 ?ceremony . ?ceremony wdt:P585 ?cDate . }
  OPTIONAL { ?work wdt:P577 ?pubDate . }
  BIND(YEAR(COALESCE(?date, ?cDate, ?pubDate)) AS ?year)
  FILTER(BOUND(?year) && ?year >= 1929 && ?year <= 2027)
  SERVICE wikibase:label { bd:serviceParam wikibase:language "en". }
}
ORDER BY DESC(?year)
LIMIT 5000
''',
  ),
  // Primetime Emmy Awards — TV series (P4985)
  _AwardQuery(
    body: 'emmy',
    mediaType: 'tv',
    sparql: '''
SELECT DISTINCT ?tmdbId ?awardLabel ?year WHERE {
  ?work wdt:P4985 ?tmdbId .
  ?work p:P166 ?stmt .
  ?stmt ps:P166 ?award .
  { ?award wdt:P31*/wdt:P279* wd:Q1044427 . }
  UNION
  { ?award wdt:P361 wd:Q1044427 . }
  OPTIONAL { ?stmt pq:P585 ?date . }
  OPTIONAL { ?stmt pq:P805 ?ceremony . ?ceremony wdt:P585 ?cDate . }
  OPTIONAL { ?work wdt:P580 ?startDate . }
  BIND(YEAR(COALESCE(?date, ?cDate, ?startDate)) AS ?year)
  FILTER(BOUND(?year) && ?year >= 1949 && ?year <= 2027)
  SERVICE wikibase:label { bd:serviceParam wikibase:language "en". }
}
ORDER BY DESC(?year)
LIMIT 4000
''',
  ),
  // Golden Globe Awards — movies (P4947)
  _AwardQuery(
    body: 'globe',
    mediaType: 'movie',
    sparql: '''
SELECT DISTINCT ?tmdbId ?awardLabel ?year WHERE {
  ?work wdt:P4947 ?tmdbId .
  ?work p:P166 ?stmt .
  ?stmt ps:P166 ?award .
  { ?award wdt:P31*/wdt:P279* wd:Q1011547 . }
  UNION
  { ?award wdt:P361 wd:Q1011547 . }
  UNION
  { ?award wdt:P31 wd:Q1011547 . }
  UNION
  { VALUES ?award { wd:Q217126 wd:Q586352 wd:Q1011564 } }
  OPTIONAL { ?stmt pq:P585 ?date . }
  OPTIONAL { ?stmt pq:P805 ?ceremony . ?ceremony wdt:P585 ?cDate . }
  OPTIONAL { ?work wdt:P577 ?pubDate . }
  BIND(YEAR(COALESCE(?date, ?cDate, ?pubDate)) AS ?year)
  FILTER(BOUND(?year) && ?year >= 1944 && ?year <= 2027)
  SERVICE wikibase:label { bd:serviceParam wikibase:language "en". }
}
ORDER BY DESC(?year)
LIMIT 4000
''',
  ),
  // Golden Globe Awards — TV series (P4985)
  _AwardQuery(
    body: 'globe',
    mediaType: 'tv',
    sparql: '''
SELECT DISTINCT ?tmdbId ?awardLabel ?year WHERE {
  ?work wdt:P4985 ?tmdbId .
  ?work p:P166 ?stmt .
  ?stmt ps:P166 ?award .
  ?award wdt:P31*/wdt:P279* wd:Q1011547 .
  OPTIONAL { ?stmt pq:P585 ?date . }
  OPTIONAL { ?stmt pq:P805 ?ceremony . ?ceremony wdt:P585 ?cDate . }
  OPTIONAL { ?work wdt:P580 ?startDate . }
  BIND(YEAR(COALESCE(?date, ?cDate, ?startDate)) AS ?year)
  FILTER(BOUND(?year) && ?year >= 1956 && ?year <= 2027)
  SERVICE wikibase:label { bd:serviceParam wikibase:language "en". }
}
ORDER BY DESC(?year)
LIMIT 3000
''',
  ),
];

String _cleanCategory(String body, String raw) {
  var s = raw.trim();
  s = s.replaceFirst(RegExp(r'^Academy Award for\s+', caseSensitive: false), '');
  s = s.replaceFirst(
      RegExp(r'^Primetime Emmy Award for\s+', caseSensitive: false), '');
  s = s.replaceFirst(RegExp(r'^Emmy Award for\s+', caseSensitive: false), '');
  s = s.replaceFirst(
      RegExp(r'^Golden Globe Award for\s+', caseSensitive: false), '');
  // Normalize en-dash/em-dash so labels stay clean across terminals/fonts.
  s = s.replaceAll('—', '-').replaceAll('–', '-');
  if (s.toLowerCase() == 'academy award' ||
      s.toLowerCase() == 'primetime emmy award' ||
      s.toLowerCase() == 'golden globe award') {
    return body == 'oscar'
        ? 'Academy Award'
        : body == 'emmy'
            ? 'Primetime Emmy'
            : 'Golden Globe';
  }
  return s;
}

bool _isMajorCategory(String category) {
  final c = category.toLowerCase();
  return c.contains('best picture') ||
      c.contains('best motion picture') ||
      c.contains('best film') ||
      c.contains('best director') ||
      c.contains('best directing') ||
      c.contains('outstanding drama') ||
      c.contains('outstanding comedy') ||
      c.contains('outstanding limited') ||
      c.contains('outstanding television') ||
      c.contains('best television series') ||
      c.contains('best actor') ||
      c.contains('best actress') ||
      c.contains('best supporting actor') ||
      c.contains('best supporting actress') ||
      c.contains('best screenplay') ||
      c.contains('best animated') ||
      c.contains('best international') ||
      c.contains('best foreign') ||
      c.contains('best documentary');
}

Future<List<Map<String, Object>>> _runQuery(_AwardQuery q) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
  try {
    final uri = Uri.parse(_endpoint).replace(queryParameters: {
      'format': 'json',
      'query': q.sparql,
    });
    final req = await client.getUrl(uri);
    req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
    req.headers.set(HttpHeaders.acceptHeader, 'application/sparql-results+json');
    final res = await req.close().timeout(const Duration(seconds: 90));
    final body = await utf8.decodeStream(res);
    if (res.statusCode != 200) {
      stderr.writeln('Query ${q.body}/${q.mediaType} failed HTTP ${res.statusCode}');
      stderr.writeln(body.substring(0, body.length > 400 ? 400 : body.length));
      return const [];
    }
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final bindings =
        (decoded['results'] as Map<String, dynamic>)['bindings'] as List;
    final out = <Map<String, Object>>[];
    for (final raw in bindings) {
      final row = raw as Map<String, dynamic>;
      final tmdbStr = (row['tmdbId'] as Map?)?['value']?.toString().trim() ?? '';
      final tmdbId = int.tryParse(tmdbStr);
      final yearStr = (row['year'] as Map?)?['value']?.toString().trim() ?? '';
      final year = int.tryParse(yearStr);
      final label =
          (row['awardLabel'] as Map?)?['value']?.toString().trim() ?? '';
      if (tmdbId == null || tmdbId <= 0 || year == null || label.isEmpty) {
        continue;
      }
      if (RegExp(r'^Q\d+$').hasMatch(label)) continue;
      out.add({
        't': tmdbId,
        'm': q.mediaType,
        'b': q.body,
        'c': _cleanCategory(q.body, label),
        'y': year,
      });
    }
    return out;
  } finally {
    client.close(force: true);
  }
}

Future<void> main() async {
  final all = <Map<String, Object>>[];
  final seen = <String>{};

  for (final q in _queries) {
    stdout.writeln('Querying Wikidata: ${q.body} (${q.mediaType})...');
    final rows = await _runQuery(q);
    var added = 0;
    for (final r in rows) {
      final key = '${r['m']}:${r['t']}:${r['b']}:${r['c']}:${r['y']}';
      if (seen.add(key)) {
        all.add(r);
        added++;
      }
    }
    stdout.writeln('  -> $added unique entries');
  }

  all.sort((a, b) {
    final yc = (b['y'] as int).compareTo(a['y'] as int);
    if (yc != 0) return yc;
    return (a['b'] as String).compareTo(b['b'] as String);
  });

  String encode(List<Map<String, Object>> entries) => jsonEncode({
        'source': 'Wikidata (CC0)',
        'generated': DateTime.now().toUtc().toIso8601String().split('T').first,
        'entries': entries,
      });

  var finalEntries = all;
  var jsonText = encode(finalEntries);
  if (utf8.encode(jsonText).length > _maxBytes) {
    stdout.writeln(
      'Dataset ${utf8.encode(jsonText).length} bytes > $_maxBytes; trimming to major categories...',
    );
    finalEntries =
        all.where((e) => _isMajorCategory(e['c'] as String)).toList();
    jsonText = encode(finalEntries);
  }

  final file = File(_outputPath);
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(jsonText);

  final counts = <String, int>{};
  for (final e in finalEntries) {
    final body = e['b'] as String;
    counts[body] = (counts[body] ?? 0) + 1;
  }
  stdout.writeln('Wrote $_outputPath (${utf8.encode(jsonText).length} bytes)');
  stdout.writeln('Total entries: ${finalEntries.length}');
  for (final entry in counts.entries) {
    stdout.writeln('  ${entry.key}: ${entry.value}');
  }
}
