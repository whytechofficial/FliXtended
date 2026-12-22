import 'dart:convert';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:http/http.dart' as http;
import 'package:intl/intl.dart';

import '../models/live_tv.dart';
import 'daddylive_service.dart';

/// Kaveri: live sports from the LivXow/CricZ operator's server.
///
/// Thin client, same as LivXow itself — no on-device scraping. The
/// operator publishes a fresh match list every day as encrypted text files
/// on a static host; this service downloads them, decrypts them, and plays
/// the direct DASH/HLS links with ClearKey in the existing player.
///
/// Chain (see livxow-study-findings-2026-11-25.md §3–§5):
///   `{apiHost}app.txt` → config JSON, carries `sports_slug`
///   `{apiHost}events.txt` → JSON array of matches (today/tomorrow/day-after)
///   `{apiHost}{sports_slug}` → JSON array of sports channels
///   `{apiHost}{links path}` → JSON array of stream links for one event or
///   channel (`pro/<Base64-name+timestamp>.txt`)
///
/// Every file is fetched with a plain GET, no auth. Files are encrypted
/// (substitution + Base64 + AES-CBC); the decryption below mirrors the
/// operator's own client.
///
/// The provider is gated by the `kaveri_enabled` Remote Config flag and
/// reads its host from `kaveri_api_host`. When the flag is off the catalog
/// is empty and the source is hidden from the picker; when the server
/// cannot be reached the load fails with a friendly error, like the other
/// Live TV sources.
class KaveriService implements LiveTvService {
  KaveriService({
    required String Function() apiHost,
    required bool Function() enabled,
    http.Client? client,
  })  : _apiHost = apiHost,
        _enabled = enabled,
        _client = client ?? http.Client();

  /// Marks Kaveri's channel IDs, which would otherwise collide with the
  /// other sources' in favourites, recents and the player.
  static const idPrefix = 'kaveri:';

  /// The host the operator's files live on today. Only used when Remote
  /// Config has not published a value yet.
  static const defaultApiHost = 'https://sueugeuisjetegejeid.shop/';

  static const _noStream = 'The channel returned no playable stream.';
  static const _unavailable = 'Kaveri is temporarily unavailable.';
  static const _pageTimeout = Duration(seconds: 15);

  final String Function() _apiHost;

  /// Remote Config kill-switch, read live on every call so flipping it
  /// takes effect without an app restart. Off hides the whole provider.
  final bool Function() _enabled;

  bool get enabled => _enabled();

  String get _host => _apiHost().replaceFirst(RegExp(r'/+$'), '');

  final http.Client _client;
  bool _closed = false;

  @override
  Future<DaddyLiveCatalog> getCatalog({bool refresh = false}) async {
    if (!enabled) {
      return const DaddyLiveCatalog(
        channels: <Channel>[],
        epg: DaddyLiveEpg(timezone: '', days: <DaddyLiveEpgDay>[]),
        categories: <String>[],
      );
    }
    try {
      final config = await _fetchJson(_uri('app.txt'));
      final slug = _configValue(config, 'sports_slug');
      if (slug.isEmpty) throw const DaddyLiveException(_unavailable);
      final results = await Future.wait(<Future<List<dynamic>>>[
        _fetchJsonArray(_uri(slug)),
        _fetchJsonArray(_uri('events.txt')),
      ]);
      final channels = _parseChannels(results[0]);
      final epg = _parseEvents(results[1]);
      final categories = <String>{};
      for (final channel in channels) {
        categories.addAll(channel.categories);
      }
      final sortedCategories = categories.toList()..sort();
      return DaddyLiveCatalog(
        channels: channels,
        epg: epg,
        categories: sortedCategories,
      );
    } on DaddyLiveException {
      rethrow;
    } catch (_) {
      throw const DaddyLiveException(_unavailable);
    }
  }

  @override
  Future<DaddyLiveStream> getStream(String channelId) async {
    if (!enabled) throw const DaddyLiveException(_unavailable);
    final linksPath = _linksPathOf(channelId);
    if (linksPath.isEmpty) throw const DaddyLiveException(_noStream);
    final links = await _fetchLinkFile(linksPath);
    if (links.isEmpty) throw const DaddyLiveException(_noStream);
    final variants = <LiveStreamVariant>[
      for (final link in links)
        if (link.url.isNotEmpty) _variantOf(link),
    ];
    if (variants.isEmpty) throw const DaddyLiveException(_noStream);
    final first = variants.first;
    return DaddyLiveStream(
      url: first.url,
      headers: first.headers,
      embedUrl: '',
      mediaType: first.mediaType,
      clearKey: first.clearKey,
      variants: variants,
    );
  }

  @override
  void close() {
    _closed = true;
    _client.close();
  }

  // ---------------------------------------------------------------- fetch

  Uri _uri(String path) => Uri.parse('$_host/$path');

  Future<Map<String, dynamic>> _fetchJson(Uri uri) async {
    final decoded = await _fetchDecoded(uri);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is List && decoded.isNotEmpty && decoded.first is Map) {
      return Map<String, dynamic>.from(decoded.first as Map);
    }
    throw const DaddyLiveException(_unavailable);
  }

  Future<List<dynamic>> _fetchJsonArray(Uri uri) async {
    final decoded = await _fetchDecoded(uri);
    if (decoded is List) return decoded;
    throw const DaddyLiveException(_unavailable);
  }

  Future<List<KaveriLink>> _fetchLinkFile(String linksPath) async {
    final decoded = await _fetchDecoded(_uri(linksPath));
    if (decoded is! List) return const <KaveriLink>[];
    return <KaveriLink>[
      for (final item in decoded.whereType<Map<String, dynamic>>())
        KaveriLink.fromJson(item),
    ];
  }

  Future<dynamic> _fetchDecoded(Uri uri) async {
    if (_closed) throw const DaddyLiveException(_unavailable);
    final response =
        await _client.get(uri).timeout(_pageTimeout, onTimeout: () {
      throw const DaddyLiveException(_unavailable);
    });
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const DaddyLiveException(_unavailable);
    }
    final body = utf8.decode(response.bodyBytes);
    try {
      return jsonDecode(decryptKaveriBody(body));
    } catch (_) {
      throw const DaddyLiveException(_unavailable);
    }
  }

  static String _configValue(Map<String, dynamic> config, String key) {
    final value = config[key];
    return value is String ? value.trim() : '';
  }

  // -------------------------------------------------------------- channels

  List<Channel> _parseChannels(List<dynamic> raw) {
    final channels = <Channel>[];
    for (final item in raw.whereType<Map<String, dynamic>>()) {
      final inner = item['channel'];
      if (inner is! String) continue;
      final channelJson = _parseInnerJson(inner);
      if (channelJson == null) continue;
      final name = (channelJson['name'] as String?)?.trim() ?? '';
      final links = (channelJson['links'] as String?)?.trim() ?? '';
      final visible = channelJson['visible'] != false;
      if (name.isEmpty || links.isEmpty || !visible) continue;
      final logo = (channelJson['logo'] as String?)?.trim();
      channels.add(
        Channel(
          id: _channelId('channel', links),
          name: name,
          categories: const <String>['Sports'],
          logo: logo == null || logo.isEmpty ? null : logo,
        ),
      );
    }
    return channels;
  }

  // ---------------------------------------------------------------- events

  DaddyLiveEpg _parseEvents(List<dynamic> raw) {
    final byDay = <DateTime, Map<String, List<DaddyLiveEpgEvent>>>{};
    for (final item in raw.whereType<Map<String, dynamic>>()) {
      final inner = item['event'];
      if (inner is! String) continue;
      final eventJson = _parseInnerJson(inner);
      if (eventJson == null) continue;
      final event = _parseEvent(eventJson);
      if (event == null) continue;
      final day = DateTime.utc(
        event.startsAt!.year,
        event.startsAt!.month,
        event.startsAt!.day,
      );
      final category =
          (eventJson['category'] as String?)?.trim() ?? 'Other';
      (byDay[day] ??= <String, List<DaddyLiveEpgEvent>>{})
          .putIfAbsent(category, () => <DaddyLiveEpgEvent>[])
          .add(event);
    }
    // The operator publishes a rolling today/tomorrow/day-after window;
    // anything outside it (a stale entry the file still carries) is dropped.
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    final lastDay = today.add(const Duration(days: 2));
    final days = byDay.keys
        .where((day) => !day.isBefore(today) && !day.isAfter(lastDay))
        .toList()
      ..sort();
    const preferredOrder = <String>[
      'Cricket',
      'Football',
      'Boxing',
      'Basketball',
      'Motorsport',
      'Motorsports',
      'WWE',
      'Wwe',
    ];
    return DaddyLiveEpg(
      timezone: '',
      days: <DaddyLiveEpgDay>[
        for (final day in days)
          DaddyLiveEpgDay(
            label: _dayLabel(day),
            categories: <DaddyLiveEpgCategory>[
              for (final name in _orderedCategories(
                byDay[day]!.keys,
                preferredOrder,
              ))
                DaddyLiveEpgCategory(
                  name: name,
                  events: (byDay[day]![name]!..sort(
                    (a, b) => (a.startsAt ?? DateTime.utc(2100)).compareTo(
                      b.startsAt ?? DateTime.utc(2100),
                    ),
                  )),
                ),
            ],
          ),
      ],
    );
  }

  DaddyLiveEpgEvent? _parseEvent(Map<String, dynamic> json) {
    if (json['visible'] == false) return null;
    final links = (json['links'] as String?)?.trim() ?? '';
    if (links.isEmpty) return null;
    final startsAt = _parseDateTime(
      (json['date'] as String?)?.trim() ?? '',
      (json['time'] as String?)?.trim() ?? '',
    );
    if (startsAt == null) return null;
    final teamA = (json['teamAName'] as String?)?.trim() ?? '';
    final teamB = (json['teamBName'] as String?)?.trim() ?? '';
    final eventName = (json['eventName'] as String?)?.trim() ?? '';
    final title = teamA.isNotEmpty && teamB.isNotEmpty
        ? '$teamA vs $teamB'
        : eventName;
    if (title.isEmpty) return null;
    final fullTitle =
        eventName.isNotEmpty && title != eventName ? '$title — $eventName' : title;
    final endsAt = _parseDateTime(
      (json['end_date'] as String?)?.trim() ?? '',
      (json['end_time'] as String?)?.trim() ?? '',
    );
    final logo = (json['eventLogo'] as String?)?.trim();
    return DaddyLiveEpgEvent(
      time: DateFormat.Hm().format(startsAt.toLocal()),
      title: fullTitle,
      startsAt: startsAt,
      channels: <Channel>[
        Channel(
          id: _channelId('event', links),
          name: fullTitle,
          categories: <String>[
            (json['category'] as String?)?.trim() ?? 'Other',
          ],
          logo: logo == null || logo.isEmpty ? null : logo,
          startsAt: startsAt,
          endsAt: endsAt,
        ),
      ],
    );
  }

  static DateTime? _parseDateTime(String date, String time) {
    // Operator format: date dd/MM/yyyy, time HH:mm:ss, both GMT.
    final dateParts = date.split('/');
    if (dateParts.length != 3) return null;
    final day = int.tryParse(dateParts[0]);
    final month = int.tryParse(dateParts[1]);
    final year = int.tryParse(dateParts[2]);
    if (day == null || month == null || year == null) return null;
    final timeParts = time.split(':');
    final hour = timeParts.isNotEmpty ? int.tryParse(timeParts[0]) ?? 0 : 0;
    final minute =
        timeParts.length > 1 ? int.tryParse(timeParts[1]) ?? 0 : 0;
    final second =
        timeParts.length > 2 ? int.tryParse(timeParts[2]) ?? 0 : 0;
    return DateTime.utc(year, month, day, hour, minute, second);
  }

  static String _dayLabel(DateTime day) {
    final now = DateTime.now().toUtc();
    final today = DateTime.utc(now.year, now.month, now.day);
    if (day == today) return 'Today';
    if (day == today.add(const Duration(days: 1))) return 'Tomorrow';
    return DateFormat('EEE, d MMM').format(day);
  }

  static List<String> _orderedCategories(
    Iterable<String> names,
    List<String> preferredOrder,
  ) {
    final ordered = <String>[
      for (final name in preferredOrder)
        if (names.contains(name)) name,
    ];
    final rest = names.where((name) => !preferredOrder.contains(name)).toList()
      ..sort();
    return <String>[...ordered, ...rest];
  }

  // ----------------------------------------------------------------- links

  LiveStreamVariant _variantOf(KaveriLink link) {
    final split = splitKaveriUrl(link.url);
    return LiveStreamVariant(
      url: split.url,
      headers: split.headers,
      mediaType: _mediaType(split.url),
      clearKey: link.scheme == 0 && link.api.isNotEmpty ? link.api : null,
      title: link.name.isEmpty ? null : link.name,
    );
  }

  static String _mediaType(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.mpd')) return 'dash';
    if (lower.contains('.m3u8')) return 'hls';
    // The operator's links are all playlist URLs; raw TS is not used here.
    return 'hls';
  }

  /// The channel ID carries the links file path, so a favourite, a recent
  /// or a deep link still resolves without a catalog already in memory.
  static String _channelId(String kind, String linksPath) {
    final encoded =
        base64Url.encode(utf8.encode(linksPath)).replaceAll('=', '');
    return '$idPrefix$kind:$encoded';
  }

  /// The links file path encoded in a Kaveri channel ID, or '' when the ID
  /// is not one of ours.
  static String _linksPathOf(String channelId) {
    if (!channelId.startsWith(idPrefix)) return '';
    final rest = channelId.substring(idPrefix.length);
    final separator = rest.indexOf(':');
    if (separator < 0) return '';
    final encoded = rest.substring(separator + 1);
    if (encoded.isEmpty) return '';
    try {
      final padded = encoded + '=' * ((4 - encoded.length % 4) % 4);
      return utf8.decode(base64Url.decode(padded));
    } catch (_) {
      return '';
    }
  }

  static Map<String, dynamic>? _parseInnerJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return decoded;
    } catch (_) {
      // A malformed entry is skipped, like the other services do.
    }
    return null;
  }
}

/// One stream link from a per-event / per-channel link file.
class KaveriLink {
  const KaveriLink({
    required this.name,
    required this.url,
    required this.scheme,
    required this.api,
  });

  factory KaveriLink.fromJson(Map<String, dynamic> json) => KaveriLink(
        name: (json['name'] as String?)?.trim() ?? '',
        url: (json['link'] as String?)?.trim() ?? '',
        scheme: json['scheme'] is int ? json['scheme'] as int : -1,
        api: (json['api'] as String?)?.trim() ?? '',
      );

  final String name;
  final String url;

  /// 0 = ClearKey; anything else is not playable through the ClearKey path.
  final int scheme;

  /// The ClearKey `kid:key` pair for this stream, or '' when the link
  /// carries none.
  final String api;
}

/// Splits a LivXow-style `url|key=value&key=value` link into the stream URL
/// and the headers the stream's host requires (user-agent, referer, origin,
/// cookie). Unknown keys are dropped.
({String url, Map<String, String> headers}) splitKaveriUrl(String raw) {
  final pipe = raw.indexOf('|');
  if (pipe < 0) return (url: raw, headers: const <String, String>{});
  final headers = <String, String>{};
  for (final part in raw.substring(pipe + 1).split('&')) {
    final equals = part.indexOf('=');
    if (equals <= 0) continue;
    final key = part.substring(0, equals).trim().toLowerCase();
    final value = Uri.decodeComponent(part.substring(equals + 1).trim());
    if (value.isEmpty) continue;
    switch (key) {
      case 'user-agent':
        headers['User-Agent'] = value;
      case 'referer':
      case 'referrer':
        headers['Referer'] = value;
      case 'origin':
        headers['Origin'] = value;
      case 'cookie':
        headers['Cookie'] = value;
    }
  }
  return (url: raw.substring(0, pipe), headers: headers);
}

/// Decrypts one operator file body: plain JSON passes through, otherwise
/// the body is substitution-decoded, Base64-decoded and AES-CBC decrypted —
/// the same fallback the operator's own client uses. Throws on anything
/// that does not decrypt to text.
String decryptKaveriBody(String body) {
  final trimmed = body.trim();
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) return trimmed;
  final substituted = _kaveriSubstitutionDecode(trimmed);
  final bytes = base64.decode(substituted);
  final key = encrypt.Key(Uint8List.fromList(_kaveriKeyBytes));
  final iv = encrypt.IV(Uint8List.fromList(_kaveriIvBytes));
  final encrypter =
      encrypt.Encrypter(encrypt.AES(key, mode: encrypt.AESMode.cbc));
  return encrypter.decrypt(encrypt.Encrypted(bytes), iv: iv);
}

/// The operator's 52-letter substitution, decoded: each character of the
/// shuffled alphabet maps back to the plain alphabet; anything else passes
/// through unchanged.
String _kaveriSubstitutionDecode(String input) {
  const from = 'fFgGjJkKaApPbBmMoOzZeEnNcCdDrRqQtTvVuUxXhHiIwWyYlLsS';
  const to = 'aAbBcCdDeEfFgGhHiIjJkKlLmMnNoOpPqQrRsStTuUvVwWxXyYzZ';
  final buffer = StringBuffer();
  for (var i = 0; i < input.length; i++) {
    final char = input[i];
    final index = from.indexOf(char);
    buffer.write(index < 0 ? char : to[index]);
  }
  return buffer.toString();
}

// The AES key and IV the operator's client hardcodes for its file
// decryption. They are obfuscation, not a secret of ours — the operator
// ships them in its own app — but they are kept out of every report and
// build note all the same.
const _kaveriKeyBytes = <int>[
  77, 56, 109, 107, 75, 108, 78, 76, 55, 53, 75, 52, 110, 108, 49, 53,
];
const _kaveriIvBytes = <int>[
  107, 78, 55, 109, 53, 75, 108, 49, 112, 78, 53, 110, 107, 52, 120, 75,
];
