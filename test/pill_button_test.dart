import 'package:flixquest/constants/app_constants.dart';
import 'package:flixquest/mobile/widgets/details_header.dart';
import 'package:flixquest/mobile/widgets/pill_button.dart';
import 'package:flixquest/provider/settings_provider.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('right to left, Play still points forward; other icons mirror',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Directionality(
          textDirection: TextDirection.rtl,
          child: Column(
            children: <Widget>[
              PillButton(
                label: 'Play',
                icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
                onPressed: () {},
              ),
              PillButton(
                label: 'My List',
                icon: PhosphorIcons.plus(),
                onPressed: () {},
              ),
            ],
          ),
        ),
      ),
    );
    TextDirection directionOf(IconData icon) => Directionality.of(
          tester.element(find.byIcon(icon)),
        );
    expect(directionOf(PhosphorIcons.play(PhosphorIconsStyle.fill)),
        TextDirection.ltr);
    expect(directionOf(PhosphorIcons.plus()), TextDirection.rtl);
  });

  /// Beta92 item 2: with glassmorphism off in light mode the glass fill is
  /// an opaque near-white panel, so a white label/icon on artwork vanishes
  /// on it. The three on-artwork glass buttons fall back to dark ink there
  /// and keep white otherwise.
  Future<void> pumpArtworkButton(
    WidgetTester tester,
    Widget child, {
    required bool glassOff,
  }) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    sharedPrefsSingleton = await SharedPreferences.getInstance();
    final settings = SettingsProvider();
    settings.glassmorphismEnabled = !glassOff;
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(body: Center(child: child)),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('glass off + light mode: hero Watchlist label goes dark',
      (tester) async {
    await pumpArtworkButton(
      tester,
      PillButton(
        label: 'Watchlist',
        icon: PhosphorIcons.plus(),
        glass: true,
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: true,
    );
    final color = tester.widget<Text>(find.text('Watchlist')).style!.color!;
    expect(color.computeLuminance(), lessThan(0.5));
    // The primary Play button keeps its black label in both states.
    await pumpArtworkButton(
      tester,
      PillButton(
        label: 'Play',
        icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
        glass: true,
        primary: true,
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: true,
    );
    expect(tester.widget<Text>(find.text('Play')).style!.color,
        const Color(0xFF000000));
  });

  testWidgets('glass on + light mode: hero Watchlist label stays white',
      (tester) async {
    await pumpArtworkButton(
      tester,
      PillButton(
        label: 'Watchlist',
        icon: PhosphorIcons.plus(),
        glass: true,
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: false,
    );
    expect(tester.widget<Text>(find.text('Watchlist')).style!.color,
        const Color(0xFFFFFFFF));
  });

  testWidgets('glass off + light mode: white round-button icon goes dark',
      (tester) async {
    await pumpArtworkButton(
      tester,
      GlassRoundButton(
        icon: PhosphorIcons.trash(),
        iconColor: const Color(0xFFFFFFFF),
        onPressed: () {},
      ),
      glassOff: true,
    );
    final color =
        tester.widget<Icon>(find.byIcon(PhosphorIcons.trash())).color!;
    expect(color.computeLuminance(), lessThan(0.5));
  });

  testWidgets('glass off + light mode: details back button goes dark',
      (tester) async {
    await pumpArtworkButton(
      tester,
      DetailsRoundButton(
        icon: PhosphorIcons.caretLeft(),
        tooltip: 'Back',
        onArtwork: true,
        onPressed: () {},
      ),
      glassOff: true,
    );
    final color = tester.widget<IconButton>(find.byType(IconButton)).color!;
    expect(color.computeLuminance(), lessThan(0.5));
  });
}
