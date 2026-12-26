import 'dart:convert';
import 'dart:io';

import 'package:better_player_plus/better_player.dart';
import 'package:better_player_plus/src/dash/better_player_dash_utils.dart';
import 'package:flixquest/functions/video_utils.dart';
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
  Map<String, String> reelPlayers = const {},
  Map<String, String> visionOsPlayers = const {},
}) {
  return MockClient((http.Request request) async {
    if (request.url.path.contains('/search')) {
      return http.Response(search, 200);
    }
    if (request.url.path.contains('/reel/reel_item_watch')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final videoId = body['videoId']?.toString() ?? '';
      final reelFixture = reelPlayers[videoId];
      if (reelFixture != null) return http.Response(reelFixture, 200);
      return http.Response('not found', 404);
    }
    if (request.url.path.contains('/player')) {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final videoId = body['videoId']?.toString() ?? '';
      final clientName =
          body['context']?['client']?['clientName']?.toString() ?? '';
      if (clientName == 'VISIONOS') {
        final visionFixture = visionOsPlayers[videoId];
        if (visionFixture != null) return http.Response(visionFixture, 200);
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
  tearDownAll(() => YouTube.disposeMpdServer());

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

    test('beta141/155: DASH manifest becomes a named height entry (never Adaptive)',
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
            dashManifestUrl: 'https://example.invalid/video-vettam-mal.mpd',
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
      final dashEntries =
          result.videoLinks!.where((link) => link.isDash == true).toList();
      expect(dashEntries, hasLength(1));
      expect(dashEntries.first.quality, '1080p');
      expect(dashEntries.first.url,
          'https://example.invalid/video-vettam-mal.mpd');
      expect(dashEntries.first.isM3U8, isFalse);
      expect(result.videoLinks!.first.quality, '360p');
      expect(
        result.videoLinks!.any((l) =>
            const {'auto', 'automatic', 'adaptive'}
                .contains((l.quality ?? '').toLowerCase())),
        isFalse,
      );
    });

    test('beta141/155: HLS manifest becomes per-height entries (no Auto/Adaptive)',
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
            hlsManifestUrl: 'https://example.invalid/video-vettam-mal.m3u8',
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
      final hlsEntries =
          result.videoLinks!.where((link) => link.isM3U8 == true).toList();
      expect(hlsEntries, hasLength(1));
      expect(hlsEntries.first.quality, '720p');
      expect(hlsEntries.first.isDash, isNot(true));
    });

    test('beta142/155: VISIONOS manifest adds higher-quality ladder when ANDROID gives none',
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
        visionOsPlayers: {
          'vettam-mal': _playerJson(
            videoId: 'vettam-mal',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Malayalam Movies',
            formats: const [],
            dashManifestUrl:
                'https://example.invalid/video-vettam-mal-vision.mpd',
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
      final dashEntries =
          result.videoLinks!.where((link) => link.isDash == true).toList();
      expect(dashEntries, hasLength(1));
      expect(dashEntries.first.quality, '1080p');
      expect(dashEntries.first.url,
          'https://example.invalid/video-vettam-mal-vision.mpd');
    });

    test('beta142/155: itag 22 (720p) wins default muxed when ANDROID returns both 22 and 18',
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
            formats: [
              {
                'itag': 18,
                'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                'width': 640,
                'height': 360,
                'qualityLabel': '360p',
                'url': 'https://example.invalid/video-vettam-mal-360.mp4',
              },
              {
                'itag': 22,
                'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                'width': 1280,
                'height': 720,
                'qualityLabel': '720p',
                'url': 'https://example.invalid/video-vettam-mal-720.mp4',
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
        ['720p', '360p'],
      );
      expect(result.videoLinks![0].url,
          'https://example.invalid/video-vettam-mal-720.mp4');
      expect(result.videoLinks![1].url,
          'https://example.invalid/video-vettam-mal-360.mp4');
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
        visionOsPlayers: {
          'vettam-old': _playerJson(
            videoId: 'vettam-old',
            channelId: 'UCold',
            author: 'Old Movies',
            formats: const [],
          ),
          'vettam-remaster': _playerJson(
            videoId: 'vettam-remaster',
            channelId: 'UCremaster',
            author: 'Remastered Movies',
            formats: const [],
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
            length: '2:39:04',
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
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 134,
                'mimeType': 'video/mp4; codecs="avc1.4d401e"',
                'width': 640,
                'height': 360,
                'bitrate': 600000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url':
                    'https://example.com/video-vettam-old-360-adaptive.mp4?a=1&b=2',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'audioSampleRate': '44100',
                'audioChannels': 2,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/audio-vettam-old.mp4',
              },
            ],
          ),
          'vettam-remaster': _playerJson(
            videoId: 'vettam-remaster',
            channelId: 'UCremaster',
            author: 'Remastered Movies',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'fps': 24,
                'bitrate': 2800000,
                'initRange': {'start': '0', 'end': '720'},
                'indexRange': {'start': '721', 'end': '1400'},
                'url':
                    'https://example.com/video-vettam-remaster-1080-adaptive.mp4?id=1&sig=ok',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'audioSampleRate': '44100',
                'audioChannels': 2,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/audio-vettam-remaster.mp4',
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
      expect(result.videoLinks, hasLength(1));
      final link = result.videoLinks!.single;
      expect(link.quality, '1080p');
      expect(link.isDash, isTrue);
      expect(link.url, startsWith('http://127.0.0.1:'));
      expect(link.url, endsWith('.mpd'));

      final mpdResponse = await http.get(Uri.parse(link.url!));
      expect(mpdResponse.statusCode, 200);
      expect(mpdResponse.body,
          contains('video-vettam-remaster-1080-adaptive.mp4?id=1&amp;sig=ok'));
      expect(mpdResponse.body, isNot(contains('vettam-old')));
    });

    test('synthesizes unified video/webm AdaptationSet for 4K VP9 and excludes AV1/HDR',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-4k',
            title: 'Vettam Malayalam Full Movie',
            length: '2:38:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'TVNXT Malayalam',
          ),
        ]),
        players: {
          'vettam-4k': _playerJson(
            videoId: 'vettam-4k',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'TVNXT Malayalam',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2500000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/v1080.mp4',
              },
              {
                'itag': 247,
                'mimeType': 'video/webm; codecs="vp9"',
                'width': 1280,
                'height': 720,
                'bitrate': 1500000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.com/v720.webm',
              },
              {
                'itag': 313,
                'mimeType': 'video/webm; codecs="vp9"',
                'width': 3840,
                'height': 2160,
                'bitrate': 12000000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.com/v2160.webm',
              },
              {
                'itag': 337,
                'mimeType': 'video/webm; codecs="vp09.02.10.10.01.09.16.09.00"',
                'width': 3840,
                'height': 2160,
                'qualityLabel': '2160p HDR',
                'bitrate': 15000000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.com/v2160-hdr.webm',
              },
              {
                'itag': 399,
                'mimeType': 'video/mp4; codecs="av01.0.08M.08"',
                'width': 1920,
                'height': 1080,
                'bitrate': 1800000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/v1080-av1.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/audio.mp4',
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
      expect(result.videoLinks!.map((l) => l.quality).toList(),
          ['2160p', '1080p', '720p']);
      final mpd2160 = (await http.get(Uri.parse(result.videoLinks!.first.url!))).body;
      expect(RegExp(r'<AdaptationSet\b[^>]*contentType="video"').allMatches(mpd2160),
          hasLength(1));
      expect(mpd2160, contains('mimeType="video/webm"'));
      expect(mpd2160, isNot(contains('mimeType="video/mp4"')));
      expect(mpd2160, contains('v2160.webm'));
      expect(mpd2160, isNot(contains('v2160-hdr.webm')));
      expect(mpd2160, isNot(contains('v1080-av1.mp4')));
      final mpd1080 = (await http.get(Uri.parse(result.videoLinks![1].url!))).body;
      expect(mpd1080, contains('v1080.mp4'));
      expect(mpd1080, isNot(contains('v1080-av1.mp4')));
      final mpd720 = (await http.get(Uri.parse(result.videoLinks![2].url!))).body;
      expect(mpd720, contains('v720.webm'));
    });

    test('resolves all languages even when the primary language hits 1080p',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'mal-1080',
            title: 'Vettam Malayalam Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'TVNXT Malayalam',
          ),
          _videoRenderer(
            videoId: 'tam-1080',
            title: 'Vettam Tamil Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Tamil Movies',
          ),
          _videoRenderer(
            videoId: 'hin-720',
            title: 'Vettam Hindi Full Movie',
            length: '2:30:00',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            owner: 'Hindi Movies',
          ),
        ]),
        players: {
          'mal-1080': _playerJson(
            videoId: 'mal-1080',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'TVNXT Malayalam',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2800000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/mal-1080.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/mal-a.mp4',
              },
            ],
          ),
          'tam-1080': _playerJson(
            videoId: 'tam-1080',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Tamil Movies',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2600000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/tam-1080.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/tam-a.mp4',
              },
            ],
          ),
          'hin-720': _playerJson(
            videoId: 'hin-720',
            channelId: 'UCohACvzMUuJhJ7llReBHRag',
            author: 'Hindi Movies',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 136,
                'mimeType': 'video/mp4; codecs="avc1.4d401f"',
                'width': 1280,
                'height': 720,
                'bitrate': 1600000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/hin-720.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/hin-a.mp4',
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
        ['Malayalam · 1080p', 'Tamil · 1080p', 'Hindi · 720p'],
      );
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

    test('Thandavam (2002) rejects 4m songs, 20m clips, and conflicting years deterministically',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'song-4m',
            title: 'Thandavam 2002 Video Song',
            length: '4:12',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
          _videoRenderer(
            videoId: 'clip-20m',
            title: 'Thandavam Malayalam Movie Best Action Scenes',
            length: '20:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
          _videoRenderer(
            videoId: 'remake-2012',
            title: 'Thandavam (2012) Tamil Full Movie',
            length: '2:25:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
          _videoRenderer(
            videoId: 'short-cut',
            title: 'Thandavam Malayalam Full Movie',
            length: '1:50:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
          _videoRenderer(
            videoId: 'thandavam-2002-full',
            title: 'Thandavam (2002) Malayalam Full Movie',
            length: '2:25:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
        ]),
        players: {
          'song-4m': _playerJson(
            videoId: 'song-4m',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
          ),
          'clip-20m': _playerJson(
            videoId: 'clip-20m',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
          ),
          'remake-2012': _playerJson(
            videoId: 'remake-2012',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
          ),
          'short-cut': _playerJson(
            videoId: 'short-cut',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: const [],
          ),
          'thandavam-2002-full': _playerJson(
            videoId: 'thandavam-2002-full',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2800000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/thandavam-2002-1080.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/thandavam-2002-audio.mp4',
              },
            ],
          ),
        },
      );

      // Run repeatedly with known runtime (145m) and with missing/0 runtime.
      for (final runtime in <int?>[145, null, 0]) {
        for (var attempt = 0; attempt < 3; attempt++) {
          final result = await YouTube.loadMovie(
            tmdbId: 99001,
            title: 'Thandavam',
            releaseYear: 2002,
            runtimeMinutes: runtime,
            client: client,
          );
          expect(result.success, isTrue);
          expect(result.videoLinks, hasLength(1));
          expect(result.videoLinks!.single.quality, '1080p');
          final mpd =
              (await http.get(Uri.parse(result.videoLinks!.single.url!))).body;
          expect(mpd, contains('thandavam-2002-1080.mp4'));
          expect(mpd, isNot(contains('song-4m')));
          expect(mpd, isNot(contains('clip-20m')));
          expect(mpd, isNot(contains('remake-2012')));
          expect(mpd, isNot(contains('short-cut')));
        }
      }
    });

    test('rejects 4m song and 20m clip even when runtimeMinutes is missing or 0',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'song-only',
            title: 'Thandavam 2002 Full',
            length: '4:05',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
          _videoRenderer(
            videoId: 'clip-only',
            title: 'Thandavam 2002 Part 1',
            length: '20:30',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
        ]),
        players: const {},
      );

      for (final runtime in <int?>[null, 0, -5]) {
        final result = await YouTube.loadMovie(
          tmdbId: 99002,
          title: 'Thandavam',
          releaseYear: 2002,
          runtimeMinutes: runtime,
          client: client,
        );
        expect(result.success, isFalse);
        expect(result.videoLinks, isNull);
      }
    });

    test('rejects <3000s uploads even if runtimeMinutes is bogus small or player lengthSeconds is short',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          // Search snippet lies and says 2:25:00, but /player reveals 4m18s (258s).
          _videoRenderer(
            videoId: 'sneaky-song',
            title: 'Thandavam 2002 Malayalam Full Movie',
            length: '2:25:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
        ]),
        players: {
          'sneaky-song': jsonEncode({
            'playabilityStatus': {'status': 'OK'},
            'videoDetails': {
              'videoId': 'sneaky-song',
              'title': 'Thandavam 2002 Tamil Video Song',
              'lengthSeconds': '258',
              'channelId': _millenniumChannel,
              'author': 'Millennium Cinemas',
            },
            'streamingData': {
              'formats': [
                {
                  'itag': 18,
                  'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                  'width': 640,
                  'height': 360,
                  'qualityLabel': '360p',
                  'url': 'https://example.com/song-258.mp4',
                },
              ],
            },
          }),
        },
      );

      // Even with a bogus runtime of 4 minutes (or missing), 258s cannot pass.
      final res1 = await YouTube.loadMovie(
        tmdbId: 99003,
        title: 'Thandavam',
        releaseYear: 2002,
        runtimeMinutes: 145,
        client: client,
      );
      expect(res1.success, isFalse);

      final res2 = await YouTube.loadMovie(
        tmdbId: 99003,
        title: 'Thandavam',
        releaseYear: 2002,
        runtimeMinutes: 4,
        client: client,
      );
      expect(res2.success, isFalse);
    });

    test('maps originalLanguage, puts original language first, labels untagged uploads, and keeps all dubs',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          // Official Hindi channel ranks higher by channel boost, but Malayalam is originalLanguage='ml'!
          _videoRenderer(
            videoId: 'vettam-hi',
            title: 'Vettam (2004) Hindi Dubbed Full Movie',
            length: '2:38:00',
            channelId: _millenniumChannel,
            owner: 'Goldmines',
          ),
          // Untagged Malayalam upload (no "Malayalam" word in title) must be labeled Malayalam, never Original.
          _videoRenderer(
            videoId: 'vettam-ml',
            title: 'Vettam (2004) Full Movie | Dileep',
            length: '2:38:00',
            channelId: 'UCunofficial',
            owner: 'Movie World',
          ),
          _videoRenderer(
            videoId: 'vettam-ta',
            title: 'Vettam (2004) Malayalam Movie Tamil Dubbed Full Movie',
            length: '2:38:00',
            channelId: 'UCtamil',
            owner: 'Tamil Movies',
          ),
        ]),
        players: {
          'vettam-hi': _playerJson(
            videoId: 'vettam-hi',
            channelId: _millenniumChannel,
            author: 'Goldmines',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2500000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/hi-1080.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/hi-a.mp4',
              },
            ],
          ),
          'vettam-ml': _playerJson(
            videoId: 'vettam-ml',
            channelId: 'UCunofficial',
            author: 'Movie World',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 135,
                'mimeType': 'video/mp4; codecs="avc1.4d401e"',
                'width': 854,
                'height': 480,
                'bitrate': 900000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/ml-480.mp4',
              },
              {
                'itag': 136,
                'mimeType': 'video/mp4; codecs="avc1.4d401f"',
                'width': 1280,
                'height': 720,
                'bitrate': 1600000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/ml-720.mp4',
              },
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2500000,
                'initRange': {'start': '0', 'end': '700'},
                'indexRange': {'start': '701', 'end': '1200'},
                'url': 'https://example.com/ml-1080.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.com/ml-a.mp4',
              },
            ],
          ),
          'vettam-ta': _playerJson(
            videoId: 'vettam-ta',
            channelId: 'UCtamil',
            author: 'Tamil Movies',
          ),
        },
      );

      final result = await YouTube.loadMovie(
        tmdbId: 2,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 158,
        originalLanguage: 'ml',
        client: client,
      );
      expect(result.success, isTrue);
      expect(
        result.videoLinks!.map((link) => link.quality).toList(),
        [
          'Malayalam · 1080p',
          'Malayalam · 720p',
          'Malayalam · 480p',
          'Hindi · 1080p',
          'Tamil · 360p',
        ],
      );
      expect(
        result.videoLinks!.any((l) => (l.quality ?? '').contains('Original')),
        isFalse,
      );

      // Verify BetterPlayerDashUtils parses the per-height representation & audio language cleanly.
      final mpdUrl = result.videoLinks!.first.url!;
      final mpdBody = (await http.get(Uri.parse(mpdUrl))).body;
      final parsed = await BetterPlayerDashUtils.parse(mpdBody, mpdUrl);
      expect(
        parsed.tracks?.map((t) => t.height).toList(),
        [0, 1080],
      );
      expect(parsed.audios, hasLength(1));
      expect(parsed.audios!.single.label, 'Malayalam');
      expect(parsed.audios!.single.language, 'ml');
    });

    test('single-language upload with originalLanguage is labeled with language name, never unlabelled 360p',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'hallo-ml',
            title: 'Hallo (2007) Full Movie',
            length: '2:25:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
        ]),
        players: {
          'hallo-ml': _playerJson(
            videoId: 'hallo-ml',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
          ),
        },
      );

      final result = await YouTube.loadMovie(
        tmdbId: 55112,
        title: 'Hallo',
        releaseYear: 2007,
        runtimeMinutes: 145,
        originalLanguage: 'ml',
        client: client,
      );
      expect(result.success, isTrue);
      expect(result.videoLinks!.single.quality, 'Malayalam · 360p');
    });

    test('explicitly dubbed versions with song-trimmed runtimes still appear in Audio while non-dub cuts stay rejected',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'vettam-ml',
            title: 'Vettam Malayalam Full Movie',
            length: '2:43:02',
            channelId: _millenniumChannel,
            owner: 'Matinee Now',
          ),
          _videoRenderer(
            videoId: 'vettam-ml-cut',
            title: 'Vettam Malayalam Full Movie',
            length: '2:17:12',
            channelId: 'UCcut',
            owner: 'Cut Channel',
          ),
          _videoRenderer(
            videoId: 'vettam-hi-dub',
            title: 'The Real De Dana Dan (Vettam) Hindi Dubbed Full Movie',
            length: '2:17:12',
            channelId: 'UCyoXW-Dse7fURq30EWl_CUA',
            owner: 'Goldmines',
          ),
          _videoRenderer(
            videoId: 'vettam-ta-dub',
            title: 'Vettam Full Movie Tamil dubbed',
            length: '2:21:49',
            channelId: 'UCtamil',
            owner: 'AG Cinemas',
          ),
        ]),
        players: {
          'vettam-ml': _playerJson(
            videoId: 'vettam-ml',
            channelId: _millenniumChannel,
            author: 'Matinee Now',
          ),
          'vettam-ml-cut': _playerJson(
            videoId: 'vettam-ml-cut',
            channelId: 'UCcut',
            author: 'Cut Channel',
          ),
          'vettam-hi-dub': _playerJson(
            videoId: 'vettam-hi-dub',
            channelId: 'UCyoXW-Dse7fURq30EWl_CUA',
            author: 'Goldmines',
          ),
          'vettam-ta-dub': _playerJson(
            videoId: 'vettam-ta-dub',
            channelId: 'UCtamil',
            author: 'AG Cinemas',
          ),
        },
      );

      final result = await YouTube.loadMovie(
        tmdbId: 285945,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 161,
        originalLanguage: 'ml',
        client: client,
      );
      expect(result.success, isTrue);
      expect(
        result.videoLinks!.map((l) => l.quality).toList(),
        ['Malayalam · 360p', 'Hindi · 360p', 'Tamil · 360p'],
      );
      expect(
        result.videoLinks!.first.url,
        'https://example.com/video-vettam-ml-360.mp4',
      );
    });

    test('beta154: ANDROID muxed is default playback and download while Quality sheet exposes all 144p..2160p qualities',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'narasimham',
            title: 'Narasimham (2000) Malayalam Full Movie',
            length: '2:45:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
        ]),
        visionOsPlayers: {
          'narasimham': _playerJson(
            videoId: 'narasimham',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: const [],
            adaptiveFormats: [
              {
                'itag': 313,
                'mimeType': 'video/webm; codecs="vp9"',
                'width': 3840,
                'height': 2160,
                'bitrate': 12000000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-2160.webm',
              },
              {
                'itag': 271,
                'mimeType': 'video/webm; codecs="vp9"',
                'width': 2560,
                'height': 1440,
                'bitrate': 6000000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-1440.webm',
              },
              {
                'itag': 137,
                'mimeType': 'video/mp4; codecs="avc1.640028"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2800000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-1080.mp4',
              },
              {
                'itag': 136,
                'mimeType': 'video/mp4; codecs="avc1.4d401f"',
                'width': 1280,
                'height': 720,
                'bitrate': 1500000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-720.mp4',
              },
              {
                'itag': 135,
                'mimeType': 'video/mp4; codecs="avc1.4d401e"',
                'width': 854,
                'height': 480,
                'bitrate': 900000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-480.mp4',
              },
              {
                'itag': 134,
                'mimeType': 'video/mp4; codecs="avc1.4d401e"',
                'width': 640,
                'height': 360,
                'bitrate': 600000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-360-adaptive.mp4',
              },
              {
                'itag': 133,
                'mimeType': 'video/mp4; codecs="avc1.4d4015"',
                'width': 426,
                'height': 240,
                'bitrate': 300000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-240.mp4',
              },
              {
                'itag': 160,
                'mimeType': 'video/mp4; codecs="avc1.4d400c"',
                'width': 256,
                'height': 144,
                'bitrate': 150000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/narasimham-144.mp4',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.invalid/narasimham-a.mp4',
              },
            ],
          ),
        },
        players: {
          'narasimham': _playerJson(
            videoId: 'narasimham',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: [
              {
                'itag': 18,
                'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                'width': 640,
                'height': 360,
                'qualityLabel': '360p',
                'url': 'https://example.com/narasimham-android-360.mp4',
              },
            ],
          ),
        },
      );

      final result = await YouTube.loadMovie(
        tmdbId: 40001,
        title: 'Narasimham',
        releaseYear: 2000,
        runtimeMinutes: 165,
        originalLanguage: 'ml',
        client: client,
      );
      expect(result.success, isTrue);
      final orderedSources = VideoUtils.reverseVideoQualityMap(
        VideoUtils.convertVideoLinksToMap(result.videoLinks!),
      );
      final orderedFormats = VideoUtils.reverseVideoQualityMap(
        VideoUtils.convertVideoFormatsToMap(result.videoLinks!),
      );
      final scoped = VideoUtils.scopeSourcesToLanguage(
        sources: orderedSources,
        videoFormats: orderedFormats,
        videoHeaders: const {},
      );
      expect(scoped.activeLanguage, 'Malayalam');
      expect(
        scoped.sources.keys.toList(),
        ['2160p', '1440p', '1080p', '720p', '480p', '360p', '240p', '144p'],
      );
      // ANDROID muxed 360p is chosen as default playback (never WEB, never MPD).
      final defaultPick = YouTube.preferredMuxedSource(
        scoped.sources,
        videoFormats: scoped.videoFormats,
      );
      expect(defaultPick?.key, '360p');
      expect(
        defaultPick?.value,
        'https://example.com/narasimham-android-360.mp4',
      );
      expect(
        result.videoLinks!
            .firstWhere((l) => (l.quality ?? '').endsWith('360p'))
            .headers?['User-Agent'],
        contains('com.google.android.youtube'),
      );
      // Beta 156: Download includes progressive MP4s and adaptive DASH/HLS streams.
      final dl = YouTube.downloadableSources<BetterPlayerVideoFormat>(
        sources: orderedSources,
        videoFormats: orderedFormats,
        videoHeaders: const {},
        videoSizeTokens: const {},
      );
      expect(dl.sources.keys.toList(), orderedSources.keys.toList());
      expect(
        dl.sources['Malayalam · 360p'],
        'https://example.com/narasimham-android-360.mp4',
      );
    });

    test('beta153/155: HLS emits per-height entries (no Auto/Adaptive) alongside adaptive heights',
        () async {
      final client = _youtubeClient(
        search: _searchJson([
          _videoRenderer(
            videoId: 'hallo-hls',
            title: 'Hallo (2007) Malayalam Full Movie',
            length: '2:25:00',
            channelId: _millenniumChannel,
            owner: 'Millennium Cinemas',
          ),
        ]),
        players: {
          'hallo-hls': _playerJson(
            videoId: 'hallo-hls',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: const [],
          ),
        },
        visionOsPlayers: {
          'hallo-hls': _playerJson(
            videoId: 'hallo-hls',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: const [],
            hlsManifestUrl: 'https://example.invalid/hallo.m3u8',
            adaptiveFormats: [
              {
                'itag': 248,
                'mimeType': 'video/webm; codecs="vp9"',
                'width': 1920,
                'height': 1080,
                'bitrate': 2500000,
                'initRange': {'start': '0', 'end': '200'},
                'indexRange': {'start': '201', 'end': '500'},
                'url': 'https://example.invalid/hallo-1080.webm',
              },
              {
                'itag': 140,
                'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                'bitrate': 128000,
                'initRange': {'start': '0', 'end': '600'},
                'indexRange': {'start': '601', 'end': '1100'},
                'url': 'https://example.invalid/hallo-a.mp4',
              },
            ],
          ),
        },
      );

      final result = await YouTube.loadMovie(
        tmdbId: 40002,
        title: 'Hallo',
        releaseYear: 2007,
        runtimeMinutes: 145,
        client: client,
      );
      expect(result.success, isTrue);
      expect(
        result.videoLinks!.map((l) => l.quality).toList(),
        ['1080p', '720p', '360p'],
      );
      expect(
        result.videoLinks!.any((l) =>
            const {'auto', 'automatic', 'adaptive'}
                .contains((l.quality ?? '').toLowerCase())),
        isFalse,
      );
      expect(
        result.videoLinks!.where((l) => l.quality == '720p').single.isM3U8,
        isTrue,
      );
    });

    test('beta153: local proxy transparently refreshes DASH & muxed streams on HTTP 403 and fast-refreshes without search',
        () async {
      var resolveRound = 1;
      var searchCalls = 0;
      late HttpServer fakeCdn;
      fakeCdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        YouTube.testHttpClient = null;
        await fakeCdn.close(force: true);
      });

      final cdnBase = 'http://127.0.0.1:${fakeCdn.port}';
      fakeCdn.listen((request) async {
        final token = request.uri.queryParameters['token'] ?? '';
        if (token == 'v1') {
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        const payload = '0123456789ABCDEF';
        final bytes = utf8.encode(payload);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes 0-${bytes.length - 1}/${bytes.length}',
        );
        request.response.headers.contentLength = bytes.length;
        request.response.add(bytes);
        await request.response.close();
      });

      YouTube.testHttpClient = MockClient((http.Request request) async {
        if (request.url.path.contains('/search')) {
          searchCalls++;
          return http.Response(
            _searchJson([
              _videoRenderer(
                videoId: 'proxy-dash',
                title: 'Narasimham Malayalam Full Movie',
                length: '2:45:00',
                channelId: _millenniumChannel,
                owner: 'Millennium Cinemas',
              ),
            ]),
            200,
          );
        }
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final clientName =
            body['context']?['client']?['clientName']?.toString() ?? '';
        final token = resolveRound == 1 ? 'v1' : 'v2';
        if (clientName == 'ANDROID' && resolveRound == 1) {
          // Bump to v2 as soon as the refresh batch runs.
          Future<void>.microtask(() {});
        }
        return http.Response(
          _playerJson(
            videoId: 'proxy-dash',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: const [],
            adaptiveFormats: clientName == 'WEB'
                ? null
                : [
                    {
                      'itag': 248,
                      'mimeType': 'video/webm; codecs="vp9"',
                      'width': 1920,
                      'height': 1080,
                      'bitrate': 2500000,
                      'initRange': {'start': '0', 'end': '200'},
                      'indexRange': {'start': '201', 'end': '500'},
                      'url': '$cdnBase/video.webm?token=$token',
                    },
                    {
                      'itag': 140,
                      'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                      'bitrate': 128000,
                      'initRange': {'start': '0', 'end': '100'},
                      'indexRange': {'start': '101', 'end': '300'},
                      'url': '$cdnBase/audio.mp4?token=$token',
                    },
                  ],
          ),
          200,
        );
      });

      final result = await YouTube.loadMovie(
        tmdbId: 40003,
        title: 'Narasimham',
        releaseYear: 2000,
        runtimeMinutes: 165,
      );
      expect(result.success, isTrue);
      final mpdUrl = result.videoLinks!.single.url!;
      expect(YouTube.isLocalProxyUrl(mpdUrl), isTrue);

      final mpdBody = (await http.get(Uri.parse(mpdUrl))).body;
      final segMatch = RegExp(r'<BaseURL>([^<]+/seg/[^<]+)</BaseURL>')
          .firstMatch(mpdBody);
      expect(segMatch, isNotNull);
      final segUrl = segMatch!.group(1)!.replaceAll('&amp;', '&');

      // Flip the mock InnerTube response to v2 so the proxy's 403 refresh
      // receives working URLs and transparently returns 206 bytes.
      resolveRound = 2;
      final segResp = await http.get(
        Uri.parse(segUrl),
        headers: {'Range': 'bytes=0-15'},
      );
      expect(segResp.statusCode, HttpStatus.partialContent);
      expect(segResp.body, '0123456789ABCDEF');

      final searchesBefore = searchCalls;
      final refreshed = await YouTube.refreshLinksForSources([mpdUrl]);
      expect(refreshed?.success, isTrue);
      expect(searchCalls, searchesBefore);
    });

    test('beta153: progressive MP4 proxy recovers from 403 and mid-stream drop seamlessly',
        () async {
      var resolveRound = 1;
      late HttpServer fakeCdn;
      fakeCdn = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() async {
        YouTube.testHttpClient = null;
        await fakeCdn.close(force: true);
      });

      final cdnBase = 'http://127.0.0.1:${fakeCdn.port}';
      final fullBytes = utf8.encode('0123456789ABCDEF');
      fakeCdn.listen((request) async {
        final token = request.uri.queryParameters['token'] ?? '';
        if (token == 'v1') {
          request.response.statusCode = HttpStatus.forbidden;
          await request.response.close();
          return;
        }
        final range = request.headers.value(HttpHeaders.rangeHeader) ?? '';
        if (token == 'v2' && range == 'bytes=0-') {
          // Simulate YouTube closing the TCP socket mid-transfer at byte 8.
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            'bytes 0-${fullBytes.length - 1}/${fullBytes.length}',
          );
          request.response.headers.contentLength = fullBytes.length;
          final socket = await request.response.detachSocket(writeHeaders: true);
          socket.add(fullBytes.sublist(0, 8));
          await socket.flush();
          await socket.close();
          return;
        }
        final match = RegExp(r'bytes=(\d+)-').firstMatch(range);
        final start = int.tryParse(match?.group(1) ?? '') ?? 0;
        final slice = fullBytes.sublist(start);
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(
          HttpHeaders.contentRangeHeader,
          'bytes $start-${fullBytes.length - 1}/${fullBytes.length}',
        );
        request.response.headers.contentLength = slice.length;
        request.response.add(slice);
        await request.response.close();
      });

      YouTube.testHttpClient = MockClient((http.Request request) async {
        if (request.url.path.contains('/search')) {
          return http.Response(
            _searchJson([
              _videoRenderer(
                videoId: 'proxy-muxed',
                title: 'Vettam Malayalam Full Movie',
                length: '2:38:00',
                channelId: _millenniumChannel,
                owner: 'Millennium Cinemas',
              ),
            ]),
            200,
          );
        }
        final token = resolveRound == 1
            ? 'v1'
            : (resolveRound == 2 ? 'v2' : 'v3');
        return http.Response(
          _playerJson(
            videoId: 'proxy-muxed',
            channelId: _millenniumChannel,
            author: 'Millennium Cinemas',
            formats: [
              {
                'itag': 22,
                'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                'width': 1280,
                'height': 720,
                'qualityLabel': '720p',
                'url': '$cdnBase/web720.mp4?token=$token',
              },
            ],
          ),
          200,
        );
      });

      final result = await YouTube.loadMovie(
        tmdbId: 40004,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 158,
      );
      expect(result.success, isTrue);
      final publicUrl = result.videoLinks!.first.url!;
      expect(publicUrl, startsWith('$cdnBase/web720.mp4'));
      final proxyUrl = YouTube.proxiedPlaybackUrl(publicUrl);
      expect(YouTube.isLocalProxyUrl(proxyUrl), isTrue);

      // v1 fails with 403 -> proxy refreshes to v2 (which drops at byte 8) ->
      // proxy refreshes to v3 and seamlessly resumes at bytes=8-!
      resolveRound = 2;
      final client = HttpClient();
      try {
        final req = await client.getUrl(Uri.parse(proxyUrl));
        req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-');
        // Bump resolveRound to v3 as soon as v2 starts streaming.
        Future<void>.delayed(
          const Duration(milliseconds: 20),
          () => resolveRound = 3,
        );
        final resp = await req.close();
        expect(resp.statusCode, HttpStatus.partialContent);
        final body = await utf8.decodeStream(resp);
        expect(body, '0123456789ABCDEF');
      } finally {
        client.close(force: true);
      }
    });

    test('beta155 (§3/§4): emits per-client diagnostics without leaking URLs/visitorData, executes ANDROID->REEL->VISIONOS hunt, and enforces muxed-only downloads',
        () async {
      YouTube.resetSessionVisitorDataForTesting();
      final logs = <String>[];
      final oldDebugPrint = debugPrint;
      debugPrint = (String? message, {int? wrapWidth}) {
        if (message != null) logs.add(message);
      };
      addTearDown(() {
        debugPrint = oldDebugPrint;
        YouTube.resetSessionVisitorDataForTesting();
      });

      final seenClients = <String>[];
      final seenHeaders = <Map<String, String>>[];
      var vettamAndroidCalls = 0;
      var visionCallCount = 0;

      final client = MockClient((http.Request request) async {
        if (request.url.path.contains('/search')) {
          final searchBody = jsonDecode(request.body) as Map<String, dynamic>;
          final q = (searchBody['query']?.toString() ?? '').toLowerCase();
          if (q.contains('malayalam')) {
            return http.Response(
              _searchJson([
                _videoRenderer(
                  videoId: 'Wi178BjPG8s',
                  title: 'Narasimham (2000) Malayalam Full Movie',
                  length: '2:45:00',
                  channelId: _millenniumChannel,
                  owner: 'Millennium Cinemas',
                ),
                _videoRenderer(
                  videoId: '40nfhLC7i84',
                  title: 'Vettam (2004) Malayalam Full Movie',
                  length: '2:38:00',
                  channelId: _millenniumChannel,
                  owner: 'Millennium Cinemas',
                ),
                _videoRenderer(
                  videoId: 'tyJ2O3Y6qk0',
                  title: 'Hallo (2007) Malayalam Full Movie',
                  length: '2:25:00',
                  channelId: _millenniumChannel,
                  owner: 'Millennium Cinemas',
                ),
                _videoRenderer(
                  videoId: '0EXH7qioBLU',
                  title: 'Thandavam (2002) Malayalam Full Movie',
                  length: '2:25:00',
                  channelId: _millenniumChannel,
                  owner: 'Millennium Cinemas',
                ),
              ]),
              200,
            );
          }
          return http.Response(_searchJson([]), 200);
        }

        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final videoId = body['videoId']?.toString() ?? '';
        final c = body['context']?['client']?['clientName']?.toString() ?? '';
        seenHeaders.add(Map<String, String>.from(request.headers));

        if (request.url.path.contains('/reel/reel_item_watch')) {
          seenClients.add('ANDROID_REEL:$videoId');
          if (videoId == 'tyJ2O3Y6qk0') {
            return http.Response(
              jsonEncode({
                'playerResponse': jsonDecode(_playerJson(
                  videoId: videoId,
                  channelId: _millenniumChannel,
                  author: 'Millennium Cinemas',
                  formats: [
                    {
                      'itag': 18,
                      'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                      'width': 640,
                      'height': 360,
                      'url': 'https://example.invalid/hallo-reel-18.mp4',
                    },
                  ],
                )),
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'playerResponse': {
                'playabilityStatus': {'status': 'OK'},
                'videoDetails': {
                  'videoId': videoId,
                  'title': 'Thandavam (2002)',
                  'lengthSeconds': '8700',
                  'channelId': _millenniumChannel,
                },
                'streamingData': {'formats': []},
              },
            }),
            200,
          );
        }

        seenClients.add('$c:$videoId');
        // Fail loudly if deprecated clients are ever queried for player streams.
        expect(const {'IOS', 'WEB', 'ANDROID_VR'}.contains(c), isFalse);

        if (c == 'ANDROID') {
          if (videoId == '40nfhLC7i84') vettamAndroidCalls++;
          if (videoId == 'Wi178BjPG8s') {
            return http.Response(
              _playerJson(
                videoId: videoId,
                channelId: _millenniumChannel,
                author: 'Millennium Cinemas',
                formats: [
                  {
                    'itag': 18,
                    'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                    'height': 360,
                    'isDrc': true,
                    'url': 'https://example.invalid/narasimham-drc.mp4',
                  },
                  {
                    'itag': 18,
                    'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                    'height': 360,
                    'audioTrack': {
                      'id': 'ml.4',
                      'displayName': 'Malayalam original',
                      'audioIsDefault': false,
                    },
                    'url': 'https://example.invalid/narasimham-orig.mp4',
                  },
                ],
              ),
              200,
            );
          }
          if (videoId == '40nfhLC7i84') {
            // Attempt 1 returns no formats + visitorData; retry returns itag 18.
            final sentVisitor =
                body['context']?['client']?['visitorData']?.toString() ?? '';
            return http.Response(
              jsonEncode({
                'responseContext': {'visitorData': 'SECRET_VISITOR_BLOB_123'},
                'playabilityStatus': {'status': 'OK'},
                'videoDetails': {
                  'videoId': videoId,
                  'title': 'Vettam (2004) Malayalam Full Movie',
                  'lengthSeconds': '9480',
                  'channelId': _millenniumChannel,
                },
                'streamingData': {
                  'formats': sentVisitor == 'SECRET_VISITOR_BLOB_123'
                      ? [
                          {
                            'itag': 18,
                            'mimeType':
                                'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                            'url': 'https://example.invalid/vettam-18.mp4',
                          },
                        ]
                      : [],
                  'serverAbrStreamingUrl':
                      'https://example.invalid/sabr?pot=SECRET_POT_VAL',
                },
              }),
              200,
            );
          }
          if (videoId == 'tyJ2O3Y6qk0') {
            return http.Response(
              jsonEncode({
                'playabilityStatus': {'status': 'LOGIN_REQUIRED'},
                'streamingData': {'formats': []},
              }),
              200,
            );
          }
          // 0EXH7qioBLU: cipher-only + nParam + 3gpp + height-missing => no clean muxed!
          return http.Response(
            _playerJson(
              videoId: videoId,
              channelId: _millenniumChannel,
              author: 'Millennium Cinemas',
              formats: [
                {
                  'itag': 22,
                  'mimeType': 'video/mp4; codecs="avc1.64001F, mp4a.40.2"',
                  'height': 720,
                  'signatureCipher': 's=abc&url=https://example.invalid/cipher',
                },
                {
                  'itag': 18,
                  'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                  'height': 360,
                  'url': 'https://example.invalid/with-n.mp4?n=unsolved&pot=XYZ',
                },
                {
                  'itag': 17,
                  'mimeType': 'video/3gpp',
                  'height': 144,
                  'url': 'https://example.invalid/legacy.3gp',
                },
                {
                  'itag': 999,
                  'mimeType': 'video/mp4; codecs="avc1.42001E, mp4a.40.2"',
                  'url': 'https://example.invalid/noheight.mp4',
                },
              ],
            ),
            200,
          );
        }

        if (c == 'VISIONOS') {
          visionCallCount++;
          return http.Response(
            _playerJson(
              videoId: videoId,
              channelId: _millenniumChannel,
              author: 'Millennium Cinemas',
              formats: const [],
              adaptiveFormats: [
                {
                  'itag': 137,
                  'mimeType': 'video/mp4; codecs="avc1.640028"',
                  'width': 1920,
                  'height': 1080,
                  'bitrate': 2500000,
                  'initRange': {'start': '0', 'end': '700'},
                  'indexRange': {'start': '701', 'end': '1200'},
                  'url': 'https://example.invalid/$videoId-1080.mp4',
                },
                {
                  'itag': 140,
                  'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
                  'bitrate': 128000,
                  'initRange': {'start': '0', 'end': '600'},
                  'indexRange': {'start': '601', 'end': '1100'},
                  'url': 'https://example.invalid/$videoId-audio.mp4',
                },
              ],
            ),
            200,
          );
        }
        return http.Response('unexpected client', 400);
      });

      // 1. Vettam: visitorData retry on ANDROID + SABR diagnostics.
      final vettam = await YouTube.loadMovie(
        tmdbId: 50001,
        title: 'Vettam',
        releaseYear: 2004,
        runtimeMinutes: 158,
        originalLanguage: 'ml',
        client: client,
      );
      expect(vettam.success, isTrue);
      expect(vettamAndroidCalls, 2);
      expect(seenClients.where((s) => s == 'ANDROID_REEL:40nfhLC7i84'), isEmpty);
      expect(vettam.videoLinks!.first.quality, 'Malayalam · 360p');

      // 2. Hallo: ANDROID LOGIN_REQUIRED -> falls back to ANDROID_REEL -> gets muxed 360p.
      YouTube.resetSessionVisitorDataForTesting();
      final hallo = await YouTube.loadMovie(
        tmdbId: 50002,
        title: 'Hallo',
        releaseYear: 2007,
        runtimeMinutes: 145,
        originalLanguage: 'ml',
        client: client,
      );
      expect(hallo.success, isTrue);
      expect(seenClients, contains('ANDROID_REEL:tyJ2O3Y6qk0'));
      expect(hallo.videoLinks!.first.url,
          'https://example.invalid/hallo-reel-18.mp4');

      // 3. Narasimham: original non-DRC muxed track wins over DRC variant.
      final narasimham = await YouTube.loadMovie(
        tmdbId: 50003,
        title: 'Narasimham',
        releaseYear: 2000,
        runtimeMinutes: 165,
        originalLanguage: 'ml',
        client: client,
      );
      expect(narasimham.success, isTrue);
      expect(narasimham.videoLinks!.first.url,
          'https://example.invalid/narasimham-orig.mp4');

      // 4. Thandavam: no clean muxed -> adaptive 1080p chosen=mpd, beta 156 downloadableSources keeps adaptive!
      final thandavam = await YouTube.loadMovie(
        tmdbId: 50004,
        title: 'Thandavam',
        releaseYear: 2002,
        runtimeMinutes: 145,
        originalLanguage: 'ml',
        client: client,
      );
      expect(thandavam.success, isTrue);
      expect(visionCallCount, greaterThan(0));
      final dlAdaptive = YouTube.downloadableSources<BetterPlayerVideoFormat>(
        sources: VideoUtils.convertVideoLinksToMap(thandavam.videoLinks!),
        videoFormats: VideoUtils.convertVideoFormatsToMap(thandavam.videoLinks!),
        videoHeaders: VideoUtils.convertVideoHeadersToMap(thandavam.videoLinks!),
        videoSizeTokens: const {},
      );
      expect(dlAdaptive.sources, isNotEmpty);

      // Diagnostics verification: required client lines present, and NEVER leak secrets.
      final diagLines =
          logs.where((l) => l.startsWith('Travancore: client=')).toList();
      final resolveLines =
          logs.where((l) => l.startsWith('Travancore: resolve ')).toList();
      expect(diagLines, isNotEmpty);
      expect(resolveLines.any((l) => l.contains('chosen=muxed')), isTrue);
      expect(resolveLines.any((l) => l.contains('chosen=mpd')), isTrue);
      expect(
        diagLines.any((l) =>
            l.contains('videoId=0EXH7qioBLU') &&
            l.contains('formatsCipherOnly=1') &&
            l.contains('nParam=1') &&
            l.contains('nonMp4=1') &&
            l.contains('heightMissing=1')),
        isTrue,
      );
      expect(
        logs.any((l) =>
            l.contains('https://') ||
            l.contains('SECRET_VISITOR_BLOB_123') ||
            l.contains('pot=')),
        isFalse,
      );
      expect(
        seenHeaders.every((h) =>
            h['Origin'] == 'https://www.youtube.com' &&
            h['Accept-Language'] == 'en-US,en;q=0.5' &&
            (h['X-YouTube-Client-Name']?.isNotEmpty ?? false) &&
            (h['X-YouTube-Client-Version']?.isNotEmpty ?? false)),
        isTrue,
      );
    });
  });
}
