import 'package:flixquest/design/outline_mark.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/models/provider_load_state.dart';
import 'package:flixquest/provider/app_dependency_provider.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/animated_splash.dart';
import 'package:flixquest/widgets/app_logo.dart';
import 'package:flixquest/widgets/playback_loading_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

/// Beta108 item 5: the old ribbon logo is gone, and every in-app logo
/// follows the theme colour — the dynamic colour when Material 3 theming
/// is on, the default gold when it is off.
void main() {
  setUpAll(() {
    dotenv.testLoad(fileInput: 'FLIXQUEST_API_URL=https://example.com');
  });

  SvgPicture markPicture(WidgetTester tester) =>
      tester.widget<SvgPicture>(find.byType(SvgPicture));

  group('the old ribbon logo is gone', () {
    testWidgets('OutlineMark draws the current vector F', (tester) async {
      const color = Color(0xFF123456);
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: OutlineMark(height: 48, color: color),
          ),
        ),
      );
      final picture = markPicture(tester);
      expect(
        (picture.bytesLoader as SvgAssetLoader).assetName,
        'assets/images/flixtended_mark.svg',
      );
      expect(
        picture.colorFilter,
        const ColorFilter.mode(color, BlendMode.srcIn),
      );
    });

    testWidgets('AppLogo falls back to the current vector F', (tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AppDependencyProvider(),
          child: MaterialApp(
            theme: ThemeData(
              colorScheme: AppColor.flixtendedDefault(true),
            ),
            home: const Scaffold(body: AppLogo(height: 26)),
          ),
        ),
      );
      await tester.pump();
      final picture = markPicture(tester);
      expect(
        (picture.bytesLoader as SvgAssetLoader).assetName,
        'assets/images/flixtended_mark.svg',
      );
    });
  });

  group('in-app logos follow the theme colour', () {
    testWidgets('AppLogo tints the mark gold on the default theme',
        (tester) async {
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AppDependencyProvider(),
          child: MaterialApp(
            theme: ThemeData(
              colorScheme: AppColor.flixtendedDefault(true),
            ),
            home: const Scaffold(body: AppLogo(height: 26)),
          ),
        ),
      );
      await tester.pump();
      expect(
        markPicture(tester).colorFilter,
        const ColorFilter.mode(Color(0xFFD89838), BlendMode.srcIn),
      );
    });

    testWidgets('AppLogo tints the mark blue on a dynamic-colour theme',
        (tester) async {
      const blue = Color(0xFF1565C0);
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => AppDependencyProvider(),
          child: MaterialApp(
            theme: ThemeData(
              colorScheme: const ColorScheme.dark(primary: blue),
            ),
            home: const Scaffold(body: AppLogo(height: 26)),
          ),
        ),
      );
      await tester.pump();
      expect(
        markPicture(tester).colorFilter,
        const ColorFilter.mode(blue, BlendMode.srcIn),
      );
    });

    testWidgets(
        'playback loading screen shows the current F in the theme accent',
        (tester) async {
      const blue = Color(0xFF1565C0);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider(create: (_) => SettingsProvider()),
            ChangeNotifierProvider(create: (_) => AppDependencyProvider()),
          ],
          child: MaterialApp(
            theme: ThemeData(
              colorScheme: const ColorScheme.dark(primary: blue),
            ),
            home: Scaffold(
              body: PlaybackLoadingScreen(
                title: 'Azhakiya Ravanan',
                providers: <ProviderLoadState>[
                  ProviderLoadState(
                    codeName: 'karamara',
                    fullName: 'Karamara',
                    status: ProviderStatus.loading,
                  ),
                ],
                currentProviderIndex: 0,
                // No ad slot: its rotation timer outlives the test.
                adsBuilder: (_) => const SizedBox.shrink(),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final marks = find.byType(SvgPicture);
      expect(marks, findsOneWidget);
      final picture = markPicture(tester);
      expect(
        (picture.bytesLoader as SvgAssetLoader).assetName,
        'assets/images/flixtended_mark.svg',
      );
      expect(
        picture.colorFilter,
        const ColorFilter.mode(blue, BlendMode.srcIn),
      );
    });

    testWidgets('splash F builds under a themed app', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: const ColorScheme.dark(
              primary: Color(0xFF1565C0),
            ),
          ),
          home: const SplashGate(child: SizedBox.shrink()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(AnimatedSplash), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);
    });
  });
}
