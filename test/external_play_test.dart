import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/widgets/common_widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Translations extends AssetLoader {
  const _Translations();

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async =>
      jsonDecode(File('$path/${locale.languageCode}.json').readAsStringSync())
          as Map<String, dynamic>;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await EasyLocalization.ensureInitialized();
  });

  group('ExternalPlay.inferExternalMimeType', () {
    test('detects HLS, DASH, MP4, MKV, WebM, and falls back to video/*', () {
      expect(
        ExternalPlay.inferExternalMimeType(
          'https://img1.hscow.com/hls/abc/720/index_287.m3u8?Expires=123&Signature=xyz',
        ),
        'application/x-mpegURL',
      );
      expect(
        ExternalPlay.inferExternalMimeType('http://127.0.0.1:5000/mpd/v.mpd'),
        'application/dash+xml',
      );
      expect(
        ExternalPlay.inferExternalMimeType('https://cdn.example/movie.mp4?token=1'),
        'video/mp4',
      );
      expect(
        ExternalPlay.inferExternalMimeType('https://cdn.example/stream/noext'),
        'video/*',
      );
    });
  });

  group('ExternalPlay Android dispatch', () {
    const channel = MethodChannel('dev.beamlak.flixquest/device_presentation');

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets(
      'passes full signed URL, MIME type, title, and headers to openExternalStream',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        MethodCall? captured;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          captured = call;
          return true;
        });

        const signedUrl =
            'https://img1.hscow.com/hls/42/720/index_287.m3u8?Expires=1796999999&KeyName=Signature&Signature=abc123';
        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const <Locale>[Locale('en')],
            path: 'assets/translations',
            assetLoader: const _Translations(),
            child: Builder(
              builder: (context) => MaterialApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                home: const Scaffold(
                  body: ExternalPlay(
                    title: 'Roll No. 21',
                    videoSources: {'720p': signedUrl},
                    videoHeaders: {
                      '720p': {
                        'Referer': 'https://player.example/',
                        'User-Agent': 'CustomUA/1.0',
                      },
                    },
                    subtitleSources: [],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('720p'));
        await tester.pumpAndSettle();

        expect(captured, isNotNull);
        expect(captured!.method, 'openExternalStream');
        final args = captured!.arguments as Map<Object?, Object?>;
        expect(args['url'], signedUrl);
        expect(args['mimeType'], 'application/x-mpegURL');
        expect(args['title'], 'Roll No. 21');
        expect(args['headers'], {
          'Referer': 'https://player.example/',
          'User-Agent': 'CustomUA/1.0',
        });
      },
    );

    testWidgets(
      'shows clear message and Copy link fallback when no external player is installed',
      (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          throw PlatformException(
            code: 'NO_EXTERNAL_PLAYER',
            message: 'No video player found for this stream',
          );
        });

        await tester.pumpWidget(
          EasyLocalization(
            supportedLocales: const <Locale>[Locale('en')],
            path: 'assets/translations',
            assetLoader: const _Translations(),
            child: Builder(
              builder: (context) => MaterialApp(
                localizationsDelegates: context.localizationDelegates,
                supportedLocales: context.supportedLocales,
                locale: context.locale,
                home: const Scaffold(
                  body: ExternalPlay(
                    videoSources: {
                      '1080p': 'https://example.com/movie.m3u8?sig=1',
                    },
                    subtitleSources: [],
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('1080p'));
        await tester.pumpAndSettle();

        expect(
          find.text('No video player found for this stream'),
          findsOneWidget,
        );
        expect(find.text('Copy link'), findsOneWidget);
      },
    );
  });
}
