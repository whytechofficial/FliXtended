import 'dart:io';

import 'package:flixquest/catalog/home_feed_controller.dart';
import 'package:flixquest/catalog/media_item.dart';
import 'package:flixquest/mobile/widgets/episode_row.dart';
import 'package:flixquest/mobile/widgets/india_top_ten_row.dart';
import 'package:flixquest/models/tv.dart';
import 'package:flixquest/services/release_reminder_service.dart';
import 'package:flixquest/video_providers/common.dart';
import 'package:flixquest/video_providers/kanchipuram.dart';
import 'package:flixquest/video_providers/netmirror.dart';
import 'package:flixquest/video_providers/somnath.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

void main() {
  group('ProviderDiag classification & redaction', () {
    test('classifies DNS, TLS, connect-reset, timeout, 429, 4xx, 5xx', () {
      expect(
        ProviderDiag.classifyError(const SocketException('Failed host lookup: example.com')),
        'DNS',
      );
      expect(
        ProviderDiag.classifyError(const HandshakeException('TLS handshake error')),
        'TLS',
      );
      expect(
        ProviderDiag.classifyError(const SocketException('Connection reset by peer')),
        'connect-reset',
      );
      expect(
        ProviderDiag.classifyError(Exception('TimeoutException after 0:00:20')),
        'timeout',
      );
      expect(ProviderDiag.classifyStatus(429), '429');
      expect(ProviderDiag.classifyStatus(403), 'HTTP 4xx');
      expect(ProviderDiag.classifyStatus(503), 'HTTP 5xx');
      expect(ProviderDiag.isRetryableStatus(429), isTrue);
      expect(ProviderDiag.isRetryableStatus(403), isFalse);
      expect(
        ProviderDiag.isRetryableError(const SocketException('Connection reset by peer')),
        isTrue,
      );
      expect(
        ProviderDiag.isRetryableError(const SocketException('Failed host lookup: example.com')),
        isFalse,
      );
    });

    test('hostOnly strips paths, query params, and tokens', () {
      expect(
        ProviderDiag.hostOnly('https://cdn.example.com/v1/stream.m3u8?token=SECRET'),
        'cdn.example.com',
      );
      expect(ProviderDiag.hostOnly('net78.cc'), 'net78.cc');
      expect(ProviderDiag.hostOnly(''), '-');
    });
  });

  group('RC empty/blank fallback defaults', () {
    test('Somnath, Kanchipuram, and NetMirror preserve defaults on empty RC strings', () {
      Somnath.configure(apiBase: '', referer: '   ', enabled: true);
      expect(Somnath.apiBase, Somnath.defaultApiBase);
      expect(Somnath.referer, Somnath.defaultReferer);

      Kanchipuram.configure(
        hosts: Kanchipuram.parseHostList(''),
        identities: Kanchipuram.parseIdentityList('   '),
        playerDomainFallback: '',
        resolveHost: '',
        timezone: '  ',
        requestLang: '',
        enabled: true,
      );
      expect(Kanchipuram.configuredHosts, Kanchipuram.defaultApiHosts);
      expect(Kanchipuram.configuredIdentities, Kanchipuram.defaultHostIdentities);
      expect(
        Kanchipuram.playerDomainFallback,
        Kanchipuram.defaultPlayerDomainFallback,
      );
      expect(Kanchipuram.resolveHost, Kanchipuram.defaultResolveHost);
      expect(Kanchipuram.timezone, Kanchipuram.defaultTimezone);
      expect(Kanchipuram.requestLang, Kanchipuram.defaultRequestLang);

      NetMirror.configureHosts(NetMirror.parseHostList(''));
      NetMirror.configureClassic(
        searchHost: '',
        playHosts: NetMirror.parseHostList('   '),
      );
      expect(NetMirror.classicSearchHost, NetMirror.defaultClassicSearchHost);
      expect(NetMirror.classicPlayHosts, NetMirror.defaultClassicPlayHosts);
    });
  });

  group('Top 10 in India Today media types', () {
    test('Indian languages fetch movies only across filters', () {
      for (final lang in ['ml', 'ta', 'hi', 'te', 'kn', 'bn', 'mr']) {
        for (final filter in HomeFilter.values) {
          final kinds = indiaTopTenMediaKinds(lang, filter);
          expect(kinds.movies, isTrue, reason: '$lang/$filter should include movies');
          expect(kinds.series, isFalse, reason: '$lang/$filter must exclude series');
        }
      }
    });

    test('English, Japanese, Korean mix movies and series on All filter', () {
      for (final lang in ['en', 'ja', 'ko']) {
        final allKinds = indiaTopTenMediaKinds(lang, HomeFilter.all);
        expect(allKinds.movies, isTrue, reason: '$lang/all should include movies');
        expect(allKinds.series, isTrue, reason: '$lang/all should include series');
        final movieOnly = indiaTopTenMediaKinds(lang, HomeFilter.movies);
        expect(movieOnly.movies, isTrue);
        expect(movieOnly.series, isFalse);
        final seriesOnly = indiaTopTenMediaKinds(lang, HomeFilter.series);
        expect(seriesOnly.movies, isFalse);
        expect(seriesOnly.series, isTrue);
      }
    });
  });

  group('Episode notify bell in download slot', () {
    const series = MediaItem(
      kind: MediaKind.series,
      id: 12345,
      title: 'The Secret Diary of Adrian Mole',
      overview: '',
      posterPath: null,
      backdropPath: null,
      rating: null,
      releaseDate: null,
    );

    test('episode notification IDs are distinct from movie/series IDs and deterministic', () {
      final movieId = ReleaseReminderService.notificationIdFor('movie', 12345);
      final tvId = ReleaseReminderService.notificationIdFor('tv', 12345);
      final ep3 = ReleaseReminderService.notificationIdFor(
        ReleaseReminderService.episodeMediaType(1, 3),
        12345,
      );
      final ep4 = ReleaseReminderService.notificationIdFor(
        ReleaseReminderService.episodeMediaType(1, 4),
        12345,
      );
      expect(ep3, isNot(equals(movieId)));
      expect(ep3, isNot(equals(tvId)));
      expect(ep3, isNot(equals(ep4)));
      expect(ep3, greaterThanOrEqualTo(30000000));
    });

    testWidgets('unreleased episode shows bell, scheduled fills bell, released shows download', (tester) async {
      final epType = ReleaseReminderService.episodeMediaType(1, 3);
      addTearDown(
        () => ReleaseReminderService.instance.setScheduledForTest(epType, series.id, false),
      );
      final ep3 = EpisodeList(
        episodeId: 3003,
        seasonNumber: 1,
        episodeNumber: 3,
        name: 'Episode 3',
        airDate: '2026-12-23',
      );
      final nowBefore = DateTime(2026, 12, 22, 12, 0);
      final nowAfter = DateTime(2026, 12, 24, 12, 0);

      // Before air date: bell shown, download button absent.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeRow(
              series: series,
              episode: ep3,
              aired: false,
              progress: null,
              canPlay: true,
              canDownload: true,
              onPlay: () {},
              onDownload: () {},
              now: nowBefore,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byIcon(PhosphorIcons.bell()), findsOneWidget);
      expect(find.byIcon(PhosphorIcons.downloadSimple()), findsNothing);

      // Scheduled state switches bell to filled bellRinging icon.
      ReleaseReminderService.instance.setScheduledForTest(epType, series.id, true);
      await tester.pump();
      expect(
        find.byIcon(PhosphorIcons.bellRinging(PhosphorIconsStyle.fill)),
        findsOneWidget,
      );

      // After air date: download button replaces bell automatically.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EpisodeRow(
              series: series,
              episode: ep3,
              aired: true,
              progress: null,
              canPlay: true,
              canDownload: true,
              onPlay: () {},
              onDownload: () {},
              now: nowAfter,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.byIcon(PhosphorIcons.downloadSimple()), findsOneWidget);
      expect(find.byIcon(PhosphorIcons.bell()), findsNothing);
      expect(
        find.byIcon(PhosphorIcons.bellRinging(PhosphorIconsStyle.fill)),
        findsNothing,
      );
    });
  });
}
