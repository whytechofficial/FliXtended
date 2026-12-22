import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/models/movie_stream_metadata.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/screens/common/player.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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
    dotenv.testLoad(fileInput: '''
      TMDB_API_KEY=test
      MIXPANEL_API_KEY=test
      FLIXQUEST_API_URL=https://example.invalid
    ''');
  });

  testWidgets(
      'PlayerOne initializes without calling Theme.of in initState and handles lifecycle transitions cleanly',
      (tester) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const methodChannels = [
      'dev.beamlak.flixquest/streaming_dnd',
      'dev.beamlak.flixquest/stream_downloads',
      'com.mixpanel/mixpanel_flutter',
      'wakelock_plus_platform_interface',
      'better_player_channel',
    ];
    for (final name in methodChannels) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        if (call.method == 'getDownloads') return <Object?>[];
        if (call.method == 'isSupported') return false;
        return null;
      });
    }

    final settings = SettingsProvider();
    final deps = AppDependencyProvider();

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppDependencyProvider>.value(value: deps),
        ],
        child: EasyLocalization(
          supportedLocales: const <Locale>[Locale('en')],
          path: 'assets/translations',
          assetLoader: const _Translations(),
          child: Builder(
            builder: (context) => MaterialApp(
              localizationsDelegates: context.localizationDelegates,
              supportedLocales: context.supportedLocales,
              locale: context.locale,
              home: PlayerOne(
                sources: const {
                  'Malayalam · 1080p': 'http://127.0.0.1:1/mpd/ml.mpd',
                  'Hindi · 2160p': 'http://127.0.0.1:1/mpd/hi.mpd',
                },
                subs: const [],
                colors: const [Color(0xFFD89838), Colors.black],
                settings: settings,
                mediaType: MediaType.movie,
                subtitleStyle: null,
                movieMetadata: MovieStreamMetadata(
                  backdropPath: null,
                  elapsed: 0,
                  movieId: 280184,
                  movieName: 'Hallo',
                  posterPath: null,
                  releaseYear: 2007,
                  isAdult: false,
                  releaseDate: '2007-07-06',
                  runtime: 145,
                  originalLanguage: 'ml',
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Simulate backgrounding / foregrounding while player is open.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(tester.takeException(), isNull);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(tester.takeException(), isNull);

    // Unmount cleanly without LateInitializationError in dispose().
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
