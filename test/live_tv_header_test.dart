import 'package:flixquest/constants/theme_data.dart';
import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/mobile/widgets/page_kit.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

/// Beta100 item 3: the Live TV header circles.
///
/// The screen itself is not pumped here — its stack mounts a real
/// WebView and loads a live catalog, neither of which runs in a widget
/// test. Instead this pumps the exact header the screen builds (a
/// [PageAppBar] with no explicit leading, so the default back button
/// applies, and the source pill + 40px refresh circle as actions) and
/// locks in the properties the screenshot showed broken: true 40px
/// circles, a centred icon in each, and a gap between the pill and the
/// refresh button.
Widget _headerPage() => Scaffold(
      appBar: PageAppBar(
        title: 'Live TV',
        actions: <Widget>[
          ChoicePill(
            spec: FilterChipSpec(
              label: 'Awash',
              icon: PhosphorIcons.televisionSimple(),
              dropdown: true,
              onTap: () {},
            ),
          ),
          const SizedBox(width: 8),
          GlassRoundButton(
            icon: PhosphorIcons.arrowsClockwise(),
            size: 40,
            tooltip: 'Refresh',
            onPressed: () {},
          ),
        ],
      ),
      body: const SizedBox(),
    );

Widget _headerApp() => Builder(
      builder: (context) => MaterialApp(
        theme: Styles.themeData(
          appThemeMode: 'dark',
          isM3Enabled: true,
          lightDynamicColor: null,
          darkDynamicColor: null,
          context: context,
          appColor: AppColorsList().appColors(true).first,
        ),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => _headerPage()),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  testWidgets('Live TV header: 40px circles, centred icons, pill gap',
      (tester) async {
    await tester.pumpWidget(_headerApp());
    // Push the header route over the home page so it can pop.
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    // The default leading is the standard 40px back button — the
    // hand-rolled 48px circle left its arrow sitting up-left.
    final back = find.byType(GlassBackButton);
    expect(back, findsOneWidget);
    expect(tester.widget<GlassBackButton>(back).size, 40);

    // The refresh button's visual circle is exactly 40x40.
    final refresh = find.byType(GlassRoundButton).last;
    final circle = find.descendant(
      of: refresh,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SizedBox && widget.width == 40 && widget.height == 40,
      ),
    );
    expect(circle, findsOneWidget);
    expect(tester.getSize(circle), const Size(40, 40));

    // Its icon sits dead-centre in that circle.
    final icon = find.descendant(
      of: refresh,
      matching: find.byType(Icon),
    );
    expect(icon, findsOneWidget);
    expect(tester.getCenter(icon), tester.getCenter(circle));

    // The back arrow is centred in its circle too.
    final backCircle = find.descendant(
      of: back,
      matching: find.byWidgetPredicate(
        (widget) =>
            widget is SizedBox && widget.width == 40 && widget.height == 40,
      ),
    );
    expect(backCircle, findsOneWidget);
    final backIcon = find.descendant(
      of: back,
      matching: find.byType(Icon),
    );
    expect(backIcon, findsOneWidget);
    expect(tester.getCenter(backIcon), tester.getCenter(backCircle));

    // The source pill and the refresh button do not touch: 8px between
    // them (the old layout had zero gap, so the circle read as merged
    // with the pill).
    final pillRect = tester.getRect(find.byType(ChoicePill));
    final refreshRect = tester.getRect(refresh);
    expect(refreshRect.left - pillRect.right, 8);
  });
}
