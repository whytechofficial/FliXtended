import 'dart:convert';

import 'package:flixquest/video_providers/names.dart';
import 'package:flixquest/video_providers/provider_loader.dart';
import 'package:flixquest/video_providers/youtube.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Run [body] with debugPrint captured into [logs], restoring the
/// previous handler before the test body returns (same pattern as
/// player_data_management_test.dart — the framework verifies
/// foundation debug variables are unset at the end of the body).
Future<void> withCapturedLogs(
  Future<void> Function(List<String> logs) body,
) async {
  final logs = <String>[];
  final previous = debugPrint;
  debugPrint = (String? message, {int? wrapWidth}) {
    if (message != null) logs.add(message);
  };
  try {
    await body(logs);
  } finally {
    debugPrint = previous;
  }
}

const _millenniumChannel = 'UCrtwzlQDYRs4vReNd_Ro91w';

Map<String, dynamic> _videoRenderer({
  required String videoId,
  required String title,
  required String length,
  String channelId = '',
  String owner = 'Some Channel',
  String description = '',
}) {
  return {
    'videoId': videoId,
    'title': {
      'runs': [
        {'text': title},
      ],
    },
    'lengthText': {'simpleText': length},
    'ownerText': {
      'runs': [
        {
          'text': owner,
          'navigationEndpoint': {
            'browseEndpoint': {'browseId': channelId},
          },
        },
      ],
    },
    if (description.isNotEmpty)
      'descriptionSnippet': {
        'runs': [
          {'text': description},
        ],
      },
  };
}

String _searchJson(List<Map<String, dynamic>> renderers) {
  return jsonEncode({
    'contents': {
      'twoColumnSearchResultsRenderer': {
        'primaryContents': {
          'sectionListRenderer': {
            'contents': [
              {
                'itemSectionRenderer': {
                  'contents': renderers
                      .map(
                          (renderer) => {'videoRenderer': renderer})
                      .toList(),
                },
              },
            ],
          },
        },
      },
    },
  });
}

String _playerJson({
  required String videoId,
  required String channelId,
  required String author,
  String status = 'OK',
  String? shortDescription,
  List<Map<String, dynamic>>? formats,
  List<Map<String, dynamic>>? adaptiveFormats,
  List<Map<String, dynamic>>? captions,
  String? dashManifestUrl,
  String? hlsManifestUrl,
}) {
  return jsonEncode({
    'playabilityStatus': {'status': status},
    'videoDetails': {
      'videoId': videoId,
      'title': 'Video $videoId',
      'lengthSeconds': '7000',
      'channelId': channelId,
      'author': author,
      if (shortDescription != null) 'shortDescription': shortDescription,
    },
    'streamingData': {
      'formats': formats ??
          [
            {
              'itag': 18,
              'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
              'width': 640,
              'height': 360,
              'qualityLabel': '360p',
              'url': 'https://example.com/video-$videoId-360.mp4',
            },
          ],
      if (dashManifestUrl != null) 'dashManifestUrl': dashManifestUrl,
      if (hlsManifestUrl != null) 'hlsManifestUrl': hlsManifestUrl,
      if (adaptiveFormats != null) 'adaptiveFormats': adaptiveFormats,
    },
    'captions': {
      'playerCaptionsTracklistRenderer': {
        'captionTracks': captions ??
            [
              {
                'baseUrl':
                    'https://example.com/timedtext?v=$videoId&lang=en',
                'name': {'simpleText': 'English'},
                'languageCode': 'en',
              },
            ],
      },
    },
  });
}

/// Canned adaptive manifests for the provider's ladder fetch: the
/// MPD tops out at 1080p, the HLS master at 720p.
const _fakeMpd =
    '<MPD><Period><AdaptationSet>'
    '<Representation height="144"/><Representation height="360"/>'
    '<Representation height="720"/><Representation height="1080"/>'
    '</AdaptationSet></Period></MPD>';
const _fakeM3u8 = '#EXTM3U\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=640x360\n'
    'low.m3u8\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720\n'
    'mid.m3u8\n';

/// Routes InnerTube search/player calls to canned fixtures. [players]
/// maps a videoId to its player JSON; any unlisted videoId answers
/// UNPLAYABLE. [webPlayers] answers the WEB client call for a videoId,
/// so a test can give the WEB client a different response from the
/// mobile clients (a manifest, or a 720p MP4 they do not list).
MockClient _youtubeClient({
  required String search,
  required Map<String, String> players,
  Map<String, String> webPlayers = const {},
}) {
  return MockClient((http.Request request) async {
    if (request.url.path.contains('/search')) {
      return http.Response(search, 200);
    }
    if (request.url.path.contains('/player')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final videoId = body['videoId']?.toString() ?? '';
      final clientName =
          body['context']?['client']?['clientName']?.toString() ?? '';
      if (clientName == 'WEB') {
        final webFixture = webPlayers[videoId];
        if (webFixture != null) return http.Response(webFixture, 200);
      }
      final fixture = players[videoId];
      if (fixture != null) return http.Response(fixture, 200);
      return http.Response(
        _playerJson(
          videoId: videoId,
          channelId: '',
          author: '',
          status: 'UNPLAYABLE',
          formats: const [],
          captions: const [],
        ),
        200,
      );
    }
    if (request.url.path.endsWith('.mpd')) {
      return http.Response(_fakeMpd, 200);
    }
    if (request.url.path.endsWith('.m3u8')) {
      return http.Response(_fakeM3u8, 200);
    }
    return http.Response('not found', 404);
  });
}

void main() {
  group('Travancore (YouTube)', () {
    test('finds the official full movie and returns its muxed stream',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'narrated1',
            title: 'Kireedam Full Movie Explained in Malayalam',
            length: '3:30:00',
            owner: 'Story Time',
          ),
          _videoRenderer(
            videoId: 'clip1',
            title: 'Kireedam Climax Scene',
            length: '8:12',
            owner: 'Clips Daily',
          ),
          _videoRenderer(
            videoId: 'aJ7SwSTsiqE',
            title:
                'KIREEDAM Malayalam Evergreen Super Hit Full Movie | Mohanlal & Parvathy | Thilakan | Full Movie',
            length: '2:01:59',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
            description: 'Kireedam Malayalam full movie',
          ),
        ]),
        players: {
          'aJ7SwSTsiqE': _playerJson(
            videoId: 'aJ7SwSTsiqE',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 1,
        title: 'Kireedam',
        releaseYear: 1989,
        runtimeMinutes: 121,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks, hasLength(1));
      expect(result.videoLinks!.single.url,
          'https://example.com/video-aJ7SwSTsiqE-360.mp4');
      expect(result.videoLinks!.single.quality, '360p');
      expect(result.videoLinks!.single.isM3U8, isFalse);
      expect(result.subtitleLinks, hasLength(1));
      expect(result.subtitleLinks!.single.language, 'English');
      expect(result.subtitleLinks!.single.url, contains('fmt=vtt'));
    });

    test('prefers 720p when the player returns it', () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vid720',
            title: 'Traffic Malayalam Full Movie',
            length: '1:57:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'TVNXT Malayalam',
          ),
        ]),
        players: {
          'vid720': _playerJson(
            videoId: 'vid720',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'TVNXT Malayalam',
            formats: [
              {
                'itag': 18,
                'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                'width': 640,
                'height': 360,
                'qualityLabel': '360p',
                'url': 'https://example.com/video-vid720-360.mp4',
              },
              {
                'itag': 22,
                'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                'width': 1280,
                'height': 720,
                'qualityLabel': '720p',
                'url': 'https://example.com/video-vid720-720.mp4',
              },
            ],
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 142948,
        title: 'Traffic',
        releaseYear: 2011,
        runtimeMinutes: 117,
        client: client,
      );
      expect(result.success, isTrue);
      // beta140: every direct MP4 per height is returned now (not just
      // the best one), highest first, so the quality menu has real
      // choices — the 720p link is still first.
      expect(result.videoLinks!.length, 2);
      expect(result.videoLinks![0].url,
          'https://example.com/video-vid720-720.mp4');
      expect(result.videoLinks![0].quality, '720p');
      expect(result.videoLinks![1].url,
          'https://example.com/video-vid720-360.mp4');
      expect(result.videoLinks![1].quality, '360p');
    });

    test('beta140: returns one link per language, labelled for the Sound menu',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-mal',
            title: 'Vettam Malayalam Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Malayalam Movies',
          ),
          _videoRenderer(
            videoId: 'vettam-hin',
            title: 'Vettam Hindi Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Hindi Movies',
          ),
        ]),
        players: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
          ),
          'vettam-hin': _playerJson(
            videoId: 'vettam-hin',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Hindi Movies',
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 150,
        client: client,
      );
      expect(result.success, isTrue);
      expect(
          result.videoLinks!.map((link) => link.quality).toList(),
          ['Malayalam · 360p', 'Hindi · 360p']);
      expect(YouTube.languageOfSourceKey('Malayalam · 360p'), 'Malayalam');
      expect(YouTube.languageOfSourceKey('360p'), isNull);
    });

    test('beta141: DASH manifest becomes the Adaptive entry', () async {
      // Vettam on-device: YouTube's own menu offers 720p-2160p for the
      // same upload, but the app only saw the 360p MP4 — the higher
      // qualities live in the adaptive streams, so the manifest is the
      // only route to them.
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-mal',
            title: 'Vettam Malayalam Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Malayalam Movies',
          ),
        ]),
        players: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
            dashManifestUrl: 'https://example.com/video-vettam-mal.mpd',
            hlsManifestUrl: 'https://example.com/video-vettam-mal.m3u8',
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 150,
        client: client,
      );
      expect(result.success, isTrue);
      // One Adaptive entry, and it is the DASH one — DASH is preferred
      // over HLS when both are offered.
      final adaptive = result.videoLinks!
          .where((link) => (link.quality ?? '') == 'Adaptive')
          .toList();
      expect(adaptive, hasLength(1));
      expect(adaptive.first.url,
          'https://example.com/video-vettam-mal.mpd');
      expect(adaptive.first.isDash, isTrue);
      expect(adaptive.first.isM3U8, isFalse);
      expect(result.videoLinks!.first.quality, '360p');
    });

    test('beta141: HLS manifest becomes the Adaptive entry when no DASH',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-mal',
            title: 'Vettam Malayalam Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Malayalam Movies',
          ),
        ]),
        players: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
            hlsManifestUrl: 'https://example.com/video-vettam-mal.m3u8',
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 150,
        client: client,
      );
      expect(result.success, isTrue);
      final adaptive = result.videoLinks!
          .where((link) => (link.quality ?? '') == 'Adaptive')
          .toList();
      expect(adaptive, hasLength(1));
      expect(adaptive.first.url,
          'https://example.com/video-vettam-mal.m3u8');
      expect(adaptive.first.isM3U8, isTrue);
      expect(adaptive.first.isDash, isNot(true));
    });

    test('beta142: WEB client manifest becomes Adaptive when mobiles give none',
        () async {
      // Beta141 on-device: the Vettam uploads gave neither mobile
      // client a manifest, so the quality stayed locked at 360p. The
      // WEB client is the third chance at one.
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-mal',
            title: 'Vettam Malayalam Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Malayalam Movies',
          ),
        ]),
        players: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
          ),
        },
        webPlayers: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
            dashManifestUrl: 'https://example.com/video-vettam-mal-web.mpd',
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 150,
        client: client,
      );
      expect(result.success, isTrue);
      final adaptive = result.videoLinks!
          .where((link) => (link.quality ?? '') == 'Adaptive')
          .toList();
      expect(adaptive, hasLength(1));
      expect(adaptive.first.url,
          'https://example.com/video-vettam-mal-web.mpd');
      expect(adaptive.first.isDash, isTrue);
    });

    test('beta142: WEB client 720p MP4 is offered when mobiles only have 360p',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-mal',
            title: 'Vettam Malayalam Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Malayalam Movies',
          ),
        ]),
        players: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
          ),
        },
        webPlayers: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
            formats: [
              {
                'itag': 22,
                'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                'width': 1280,
                'height': 720,
                'qualityLabel': '720p',
                'url': 'https://example.com/video-vettam-mal-720.mp4',
              },
              {
                'itag': 18,
                'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                'width': 640,
                'height': 360,
                'qualityLabel': '360p',
                'url': 'https://example.com/video-vettam-mal-360-web.mp4',
              },
            ],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 150,
        client: client,
      );
      expect(result.success, isTrue);
      expect(
          result.videoLinks!.map((link) => link.quality).toList(),
          ['720p', '360p']);
      // Android wins the 360p tie: the WEB copy of the same height is
      // not offered alongside it.
      expect(result.videoLinks![1].url,
          'https://example.com/video-vettam-mal-360.mp4');
    });

    test('beta143: best-quality upload wins over the first-ranked 360p one',
        () async {
      // The old upload ranks first (its duration matches the TMDB
      // runtime exactly) but tops out at 360p; the remastered upload
      // ranks second and carries a DASH manifest whose ladder reaches
      // 1080p. The remastered copy must be the one that plays.
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-old',
            title: 'Vettam Malayalam Full Movie',
            length: '2:38:00',
            channelId: 'UCold',
            owner: 'Old Movies',
          ),
          _videoRenderer(
            videoId: 'vettam-remaster',
            title: 'Vettam Malayalam Full Movie 4K Remastered',
            length: '2:43:00',
            channelId: 'UCremaster',
            owner: 'Remastered Movies',
          ),
        ]),
        players: {
          'vettam-old': _playerJson(
            videoId: 'vettam-old',
            channelId: 'UCold',
            author: 'Old Movies',
          ),
          'vettam-remaster': _playerJson(
            videoId: 'vettam-remaster',
            channelId: 'UCremaster',
            author: 'Remastered Movies',
            dashManifestUrl: 'https://example.com/vettam-remaster.mpd',
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 158,
        client: client,
      );
      expect(result.success, isTrue);
      final urls =
          result.videoLinks!.map((link) => link.url).toList();
      expect(urls, contains('https://example.com/video-vettam-remaster-360.mp4'));
      expect(urls,
          isNot(contains('https://example.com/video-vettam-old-360.mp4')));
      expect(urls, contains('https://example.com/vettam-remaster.mpd'));
    });

    test('beta143: highest muxed MP4 wins when no manifest exists',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-old',
            title: 'Vettam Malayalam Full Movie',
            length: '2:38:00',
            channelId: 'UCold',
            owner: 'Old Movies',
          ),
          _videoRenderer(
            videoId: 'vettam-hi',
            title: 'Vettam Malayalam Full Movie HD',
            length: '2:43:00',
            channelId: 'UChi',
            owner: 'HD Movies',
          ),
        ]),
        players: {
          'vettam-old': _playerJson(
            videoId: 'vettam-old',
            channelId: 'UCold',
            author: 'Old Movies',
          ),
          'vettam-hi': _playerJson(
            videoId: 'vettam-hi',
            channelId: 'UChi',
            author: 'HD Movies',
            formats: [
              {
                'itag': 22,
                'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                'width': 1280,
                'height': 720,
                'qualityLabel': '720p',
                'url': 'https://example.com/video-vettam-hi-720.mp4',
              },
              {
                'itag': 18,
                'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                'width': 640,
                'height': 360,
                'qualityLabel': '360p',
                'url': 'https://example.com/video-vettam-hi-360.mp4',
              },
            ],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 158,
        client: client,
      );
      expect(result.success, isTrue);
      final urls =
          result.videoLinks!.map((link) => link.url).toList();
      expect(urls, contains('https://example.com/video-vettam-hi-720.mp4'));
      expect(urls,
          isNot(contains('https://example.com/video-vettam-old-360.mp4')));
    });

    test('beta145: a description mentioning songs no longer kills a '
        'real upload', () async {
      // The beta144 on-device log: the 1080p Central Talkies
      // Ravanaprabhu upload died at gate 2 on the word "songs" in its
      // description. The title is clean and the description only
      // lists songs — that is a real movie, not a narrated story.
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'ravanaprabhu-central',
            title: 'Ravanaprabhu Malayalam Movie | Mohanlal | Vasundhara Das',
            length: '2:49:04',
            channelId: 'UCcentral',
            owner: 'Central Talkies',
          ),
        ]),
        players: {
          'ravanaprabhu-central': _playerJson(
            videoId: 'ravanaprabhu-central',
            channelId: 'UCcentral',
            author: 'Central Talkies',
            shortDescription: 'Ravanaprabhu (2001) Malayalam full movie. '
                'Songs: Harimuraleeravam, ...',
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 240160,
        title: 'Ravanaprabhu',
        releaseYear: 2001,
        runtimeMinutes: 156,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/video-ravanaprabhu-central-360.mp4');
    });

    test('beta145: a description saying the story is explained still '
        'fails gate 2', () async {
      // The narrowed description list keeps the narrated-story trap:
      // "full story explained" in the description still kills the
      // upload even when the title itself is clean.
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'sneaky2',
            title: 'Minnaram Malayalam Full Movie',
            length: '2:01:30',
            owner: 'Movie House',
          ),
        ]),
        players: {
          'sneaky2': _playerJson(
            videoId: 'sneaky2',
            channelId: '',
            author: 'Movie House',
            shortDescription:
                'Minnaram full story explained in Malayalam',
            formats: const [],
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 280268,
        title: 'Minnaram',
        releaseYear: 1994,
        runtimeMinutes: 121,
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.videoLinks, isNull);
    });

    test('beta145: the upload with the taller adaptive ladder wins '
        'even with no manifest', () async {
      // Beta144 log: no manifest URL is ever returned, but the
      // adaptive formats carry the ladder (1080p on most uploads).
      // The score must count it, or every upload ties at 3600 and
      // the first one tried wins.
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-old',
            title: 'Vettam Malayalam Full Movie',
            length: '2:38:00',
            channelId: 'UCold',
            owner: 'Old Movies',
          ),
          _videoRenderer(
            videoId: 'vettam-remaster',
            title: 'Vettam Malayalam Full Movie',
            length: '2:43:00',
            channelId: 'UCremaster',
            owner: 'Remastered Movies',
          ),
        ]),
        players: {
          'vettam-old': _playerJson(
            videoId: 'vettam-old',
            channelId: 'UCold',
            author: 'Old Movies',
            adaptiveFormats: [
              {
                'itag': 134,
                'mimeType': 'video/mp4; codecs="avc1.4d401e"',
                'width': 640,
                'height': 360,
                'url':
                    'https://example.com/video-vettam-old-360-adaptive.mp4',
              },
            ],
          ),
          'vettam-remaster': _playerJson(
            videoId: 'vettam-remaster',
            channelId: 'UCremaster',
            author: 'Remastered Movies',
            adaptiveFormats: [
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'url':
                    'https://example.com/video-vettam-remaster-1080-adaptive.mp4',
              },
            ],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 158,
        client: client,
      );
      expect(result.success, isTrue);
      final urls = result.videoLinks!.map((link) => link.url).toList();
      expect(urls,
          contains('https://example.com/video-vettam-remaster-360.mp4'));
      expect(urls,
          isNot(contains('https://example.com/video-vettam-old-360.mp4')));
    });

    test('rejects a narrated story even when it is the only long video',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'narrated1',
            title: 'Azhakiya Ravanan Full Movie Explained in Malayalam',
            length: '3:30:00',
            owner: 'Story Time',
            description: 'The full story of Azhakiya Ravanan explained',
          ),
        ]),
        players: const {},
      );
      final result = await YouTube.loadMovie(
        tmdbId: 237724,
        title: 'Azhakiya Ravanan',
        releaseYear: 1996,
        runtimeMinutes: 153,
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.videoLinks, isNull);
      expect(result.errorMessage, contains('Travancore'));
    });

    test('duration must be close to the TMDB runtime, not merely long',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'long1',
            title: 'Azhakiya Ravanan Malayalam Full Movie',
            length: '3:30:00',
            owner: 'Long Movies',
          ),
          _videoRenderer(
            videoId: 'right1',
            title: 'Azhakiya Ravanan Malayalam Full Movie HD',
            length: '2:35:00',
            owner: 'Movie House',
          ),
        ]),
        players: {
          'right1': _playerJson(
            videoId: 'right1',
            channelId: '',
            author: 'Movie House',
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 237724,
        title: 'Azhakiya Ravanan',
        releaseYear: 1996,
        runtimeMinutes: 153,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/video-right1-360.mp4');
    });

    test('blocklist catches katha, vivaranam and review in title or '
        'description', () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'katha1',
            title: 'Azhakiya Ravanan Katha',
            length: '2:33:00',
            owner: 'Katha Channel',
          ),
          _videoRenderer(
            videoId: 'viv1',
            title: 'Azhakiya Ravanan Full Movie',
            length: '2:33:00',
            owner: 'Movie House',
            description: 'Vivaranam of the classic film',
          ),
          _videoRenderer(
            videoId: 'rev1',
            title: 'Azhakiya Ravanan Movie Review',
            length: '2:33:00',
            owner: 'Review Channel',
          ),
        ]),
        players: const {},
      );
      final result = await YouTube.loadMovie(
        tmdbId: 237724,
        title: 'Azhakiya Ravanan',
        releaseYear: 1996,
        runtimeMinutes: 153,
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.videoLinks, isNull);
    });

    test('a narrated story hidden in the full description is rejected '
        'at resolve time', () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'sneaky1',
            title: 'Minnaram Malayalam Full Movie',
            length: '2:01:30',
            owner: 'Movie House',
          ),
        ]),
        players: {
          'sneaky1': _playerJson(
            videoId: 'sneaky1',
            channelId: '',
            author: 'Movie House',
            shortDescription: 'Minnaram full story narration in Malayalam',
            formats: const [],
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 280268,
        title: 'Minnaram',
        releaseYear: 1994,
        runtimeMinutes: 121,
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.videoLinks, isNull);
    });

    test('an official upload bypasses the full-description gate '
        '(beta124)', () async {
      // The real Kireedam upload died at gate 2 on-device: the
      // official channel's own description trips the blocklist
      // (song lists contain "songs"). Official channels never post
      // narrated stories, so they skip gate 2 entirely.
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'aJ7SwSTsiqE',
            title: 'KIREEDAM Malayalam Evergreen Super Hit Full Movie',
            length: '2:01:59',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
            description: 'Kireedam Malayalam full movie',
          ),
        ]),
        players: {
          'aJ7SwSTsiqE': _playerJson(
            videoId: 'aJ7SwSTsiqE',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            shortDescription:
                'Kireedam (1989) full movie. Songs: Kanneer Poovinte, '
                'Paaduvan ...',
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 1,
        title: 'Kireedam',
        releaseYear: 1989,
        runtimeMinutes: 121,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/video-aJ7SwSTsiqE-360.mp4');
    });

    test('candidates after gate failures are tried, not just the top 2 '
        '(beta124)', () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'bad1',
            title: 'Minnaram Malayalam Full Movie',
            length: '2:01:30',
            owner: 'Story Time',
          ),
          _videoRenderer(
            videoId: 'bad2',
            title: 'Minnaram Malayalam Full Movie HD',
            length: '2:00:00',
            owner: 'Story Time 2',
          ),
          _videoRenderer(
            videoId: 'good3',
            title: 'Minnaram Malayalam Full Movie',
            length: '2:03:00',
            owner: 'Movie House',
          ),
        ]),
        players: {
          'bad1': _playerJson(
            videoId: 'bad1',
            channelId: '',
            author: 'Story Time',
            shortDescription: 'Minnaram full story explained in Malayalam',
            formats: const [],
            captions: const [],
          ),
          'bad2': _playerJson(
            videoId: 'bad2',
            channelId: '',
            author: 'Story Time 2',
            shortDescription: 'Minnaram movie story narration',
            formats: const [],
            captions: const [],
          ),
          'good3': _playerJson(
            videoId: 'good3',
            channelId: '',
            author: 'Movie House',
            shortDescription: 'Minnaram (1994) full movie',
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 280268,
        title: 'Minnaram',
        releaseYear: 1994,
        runtimeMinutes: 121,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/video-good3-360.mp4');
    });

    test('a gate-2 rejection logs the videoId and the matched phrase '
        '(beta124)', () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'sneaky1',
            title: 'Minnaram Malayalam Full Movie',
            length: '2:01:30',
            owner: 'Movie House',
          ),
        ]),
        players: {
          'sneaky1': _playerJson(
            videoId: 'sneaky1',
            channelId: '',
            author: 'Movie House',
            shortDescription: 'Minnaram full story narration in Malayalam',
            formats: const [],
            captions: const [],
          ),
        },
      );
      await withCapturedLogs((logs) async {
        final result = await YouTube.loadMovie(
          tmdbId: 280268,
          title: 'Minnaram',
          releaseYear: 1994,
          runtimeMinutes: 121,
          client: client,
        );
        expect(result.success, isFalse);
        expect(
          logs.any((line) =>
              line.contains('sneaky1') && line.contains('full story')),
          isTrue,
        );
      });
    });

    test('without a runtime it falls back to strict mode', () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'short1',
            title: 'Kireedam Full Movie',
            length: '45:00',
            owner: 'Clips Daily',
          ),
          _videoRenderer(
            videoId: 'ok1',
            title: 'Kireedam Malayalam Full Movie',
            length: '2:05:00',
            owner: 'Movie House',
          ),
        ]),
        players: {
          'ok1': _playerJson(
            videoId: 'ok1',
            channelId: '',
            author: 'Movie House',
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 1,
        title: 'Kireedam',
        releaseYear: 1989,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/video-ok1-360.mp4');
    });

    test('strict fallback rejects an unofficial video whose title does '
        'not start with the film title', () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'mid1',
            title: 'Malayalam Full Movie | Kireedam',
            length: '2:05:00',
            owner: 'Random Uploads',
          ),
        ]),
        players: const {},
      );
      final result = await YouTube.loadMovie(
        tmdbId: 1,
        title: 'Kireedam',
        releaseYear: 1989,
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.videoLinks, isNull);
    });

    test('official channels rank first when both pass', () async {
      // Beta143: best-of resolution now tries every passing upload,
      // so the mock's last-called videoId no longer says which upload
      // was chosen — the chosen links do.
      final client = MockClient((http.Request request) async {
        if (request.url.path.contains('/search')) {
          return http.Response(
            _searchJson([
              _videoRenderer(
                videoId: 'unofficial1',
                title: 'Traffic Malayalam Full Movie',
                length: '1:57:00',
                owner: 'Random Uploads',
              ),
              _videoRenderer(
                videoId: 'official1',
                title: 'Traffic Malayalam Full Movie',
                length: '1:56:57',
                channelId: 'UCohACvzMUuJhJ7llReBHRag',
                owner: 'TVNXT Malayalam',
              ),
            ]),
            200,
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final resolvedVideoId = body['videoId']?.toString() ?? '';
        return http.Response(
          _playerJson(
            videoId: resolvedVideoId,
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'TVNXT Malayalam',
            captions: const [],
          ),
          200,
        );
      });
      final result = await YouTube.loadMovie(
        tmdbId: 142948,
        title: 'Traffic',
        releaseYear: 2011,
        runtimeMinutes: 117,
        client: client,
      );
      expect(result.success, isTrue);
      final urls = result.videoLinks!.map((link) => link.url).toList();
      expect(urls, contains('https://example.com/video-official1-360.mp4'));
      expect(urls,
          isNot(contains('https://example.com/video-unofficial1-360.mp4')));
    });

    test('an unplayable first candidate falls through to the next',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'blocked1',
            title: 'Uthara Swayamvaram Malayalam Full Movie',
            length: '2:26:56',
            channelId: 'UCD85jumzboZE1k_tsbPzuVQ',
            owner: 'Vee Malayalam',
          ),
          _videoRenderer(
            videoId: 'good1',
            title: 'Uthara Swayamvaram Full Movie',
            length: '2:23:00',
            owner: 'Movie House',
          ),
        ]),
        players: {
          'good1': _playerJson(
            videoId: 'good1',
            channelId: '',
            author: 'Movie House',
            captions: const [],
          ),
        },
      );
      final result = await YouTube.loadMovie(
        tmdbId: 472116,
        title: 'Uthara Swayamvaram',
        releaseYear: 2009,
        runtimeMinutes: 143,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/video-good1-360.mp4');
    });

    test('a search failure is a graceful not-found, not a throw',
        () async {
      final client = MockClient((_) async => http.Response('boom', 500));
      final result = await YouTube.loadMovie(
        tmdbId: 1,
        title: 'Kireedam',
        releaseYear: 1989,
        runtimeMinutes: 121,
        client: client,
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('Travancore'));
    });

    test('an empty title fails without any HTTP call', () async {
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('{}', 200);
      });
      final result = await YouTube.loadMovie(
        tmdbId: 1,
        title: '   ',
        client: client,
      );
      expect(result.success, isFalse);
      expect(calls, 0);
    });

    test('TV episodes fail fast with no HTTP call', () async {
      // loadEpisode takes no client and performs no network call.
      final result = await YouTube.loadEpisode(
        tvId: 1,
        seasonNumber: 1,
        episodeNumber: 1,
        title: 'Some Show',
      );
      expect(result.success, isFalse);
      expect(result.errorMessage, contains('TV episodes'));
    });

    test('the provider loader routes direct:youtube to Travancore',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'aJ7SwSTsiqE',
            title: 'KIREEDAM Malayalam Full Movie',
            length: '2:01:59',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
        ]),
        players: {
          'aJ7SwSTsiqE': _playerJson(
            videoId: 'aJ7SwSTsiqE',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            captions: const [],
          ),
        },
      );
      final result = await ProviderLoader.loadMovieFromProvider(
        provider: VideoProvider.directYoutube,
        movieId: 1,
        scraperApiUrl: 'https://scraper.example',
        title: 'Kireedam',
        releaseYear: 1989,
        runtimeMinutes: 121,
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.url,
          'https://example.com/video-aJ7SwSTsiqE-360.mp4');
    });

    test('Travancore is a single constant: Travancore, direct:youtube',
        () {
      expect(VideoProvider.directYoutube.displayName, 'Travancore');
      expect(VideoProvider.directYoutube.codeName, 'direct:youtube');
      expect(VideoProvider.directYoutube.type,
          VideoProviderType.directYoutube);
      expect(VideoProvider.defaultOrder, contains('direct:youtube'));
    });
  });
}
