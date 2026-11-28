import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/widgets/pill_button.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/screens/common/update_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/tv_localization.dart';

void main() {
  initializeTvTranslations();
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDependencyProvider config;
  const url = 'https://example.com/mobile-update-test.apk';
  const directory = '/tmp/flixquest-mobile-update-action-bar-tests';

  Widget app(Widget child) => MultiProvider(
        providers: [
          ChangeNotifierProvider<AppDependencyProvider>.value(value: config),
          ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ],
        child: MaterialApp(theme: ThemeData.dark(), home: child),
      );

  setUpAll(() {
    dotenv.testLoad(fileInput: '''TMDB_API_KEY=<redacted>
FLIXQUEST_API_URL=https://example.com
''');
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    PackageInfo.setMockInitialValues(
        appName: 'FlixQuest',
        packageName: 'com.test.fq',
        version: '4.0.0',
        buildNumber: '1',
        buildSignature: '');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => directory);
    config = AppDependencyProvider();
    config.setUpdateConfiguration(
        forced: true,
        latestVersion: '4.2.0',
        latestBuild: 2,
        minimumBuild: 0,
        downloadUrl: url,
        changeLog: 'Better navigation\nMore reliable playback');
  });

  testWidgets(
      'the Download button stays a 48dp pill and the body stays visible',
      (tester) async {
    await tester.pumpWidget(app(const UpdateScreen(isForced: true)));
    await tester.pumpAndSettle();

    // Beta131: the glass PillButton's inner Container centres its label
    // with alignment, so under the bottom bar's loose height it used to
    // stretch to the full screen — a giant grey pill with only
    // "Download update" in it, and the hero, notice and changelog
    // squeezed to zero height. The button must stay a 48dp pill.
    expect(find.text('Download update'), findsOneWidget);
    expect(find.byType(PillButton), findsOneWidget);
    expect(tester.getSize(find.byType(PillButton)).height, 48.0);

    // The body must keep its space: hero, required notice, changelog.
    expect(find.text('FliXtended 4.2.0'), findsOneWidget);
    expect(find.text('Better navigation'), findsOneWidget);
    expect(find.text('More reliable playback'), findsOneWidget);
  });
}
