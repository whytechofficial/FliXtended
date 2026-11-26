import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flixquest/screens/common/player/player_watch_page.dart';
import 'package:flixquest/widgets/liquid_glass.dart';

/// Beta111: Aadil's beta110 on-device verdicts (Nov 27, 2026) — the login
/// wordmark flips cream → gold (no widget test, landing needs Firebase
/// auth), the Live TV pill shrinks to its neighbours' height (no test —
/// the screen is too heavy to pump), New & Hot's header goes centre in
/// a pill, Home's header becomes the standing model, Discover's heading
/// goes back in a pill with Home's filter pills for the rail (see the
/// beta110 file's Discover group, rewritten for the reversal), the
/// fullscreen bottom row stays labelled pills (fork-side — see the
/// fork's better_player_labelled_actions_test.dart), and the portrait
/// player action chips get visible pills.
///
/// What these tests pin down:
/// - GlassHeaderRow's hugTitle sizes the pill to its text and centres
///   it, instead of stretching across the slot;
/// - a non-primary WatchActionChip is a visible pill now
///   (surfaceContainerHigh + hairline, glass off) — the same
///   invisible-pill bug beta110 item 8 fixed in PillButton — while the
///   primary chip keeps its accent tint and glass.
void main() {
  /// A dark scheme where the container roles are all distinct, so a fill
  /// of surfaceContainerHigh can't be confused with surfaceContainer.
  ColorScheme scheme() => const ColorScheme(
        brightness: Brightness.dark,
        primary: Color(0xFFD89838),
        onPrimary: Colors.black,
        secondary: Color(0xFFD89838),
        onSecondary: Colors.black,
        error: Colors.red,
        onError: Colors.white,
        surface: Color(0xFF141516),
        onSurface: Color(0xFFE6E6E6),
        surfaceContainerLowest: Color(0xFF0E0F10),
        surfaceContainerLow: Color(0xFF17181A),
        surfaceContainer: Color(0xFF1E1F22),
        surfaceContainerHigh: Color(0xFF26272B),
        surfaceContainerHighest: Color(0xFF2E2F33),
      );

  group('beta111: GlassHeaderRow hugTitle', () {
    testWidgets('hugTitle: the pill hugs its text and sits centred',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: GlassHeaderRow(
                title: 'Live TV',
                titleHeight: 40,
                hugTitle: true,
                leading: const SizedBox(width: 40),
                trailing: const SizedBox(width: 40),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final header = tester.widget<GlassHeaderRow>(
        find.byType(GlassHeaderRow),
      );
      expect(header.hugTitle, isTrue);
      expect(header.titleHeight, 40);
      final pillSize = tester.getSize(find.byType(LiquidGlass));
      expect(pillSize.height, 40);
      // Hugging, not stretched: much narrower than the row.
      final rowWidth = tester.getSize(find.byType(GlassHeaderRow)).width;
      expect(pillSize.width, lessThan(rowWidth - 100));
      // Centred in the row: the gaps on both sides match.
      final pillLeft = tester.getTopLeft(find.byType(LiquidGlass)).dx;
      final pillRight = tester.getTopRight(find.byType(LiquidGlass)).dx;
      expect(
        pillLeft - 16,
        closeTo(16 + rowWidth - pillRight, 1.0),
      );
    });

    testWidgets('stretched title pill still fills the middle slot',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: GlassHeaderRow(
                title: 'Live TV',
                leading: const SizedBox(width: 40),
                trailing: const SizedBox(width: 40),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final pillSize = tester.getSize(find.byType(LiquidGlass));
      final rowWidth = tester.getSize(find.byType(GlassHeaderRow)).width;
      // 40 + 10 + pill + 10 + 40 across a 358 dp row.
      expect(pillSize.width, closeTo(rowWidth - 100, 1.0));
      expect(pillSize.height, 48);
    });
  });

  group('beta111 item 5: portrait player action chips get pills', () {
    testWidgets('non-primary WatchActionChip is a visible pill',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: Center(
              child: WatchActionChip(
                action: WatchAction(
                  icon: Icons.subtitles,
                  label: 'Subtitles',
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
      // The unselected background one step up the container ladder, so
      // the chip reads on the page — and a hairline marking the edge.
      expect(glass.tint, scheme().surfaceContainerHigh);
      expect(glass.borderColor, isNotNull);
      // Glass itself is off for it: an opaque tint has no blur to show.
      expect(glass.glass, isFalse);
      // And it reads as a pill: wider than tall.
      final size = tester.getSize(find.byType(LiquidGlass));
      expect(size.width, greaterThan(size.height));
    });

    testWidgets('primary WatchActionChip keeps its accent tint and glass',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(colorScheme: scheme()),
          home: Scaffold(
            body: Center(
              child: WatchActionChip(
                action: WatchAction(
                  icon: Icons.play_arrow,
                  label: 'Play',
                  primary: true,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
      expect(glass.glass, isTrue);
      expect(
        glass.tint,
        scheme().primary.withValues(alpha: 0.22),
      );
      expect(
        glass.borderColor,
        scheme().primary.withValues(alpha: 0.5),
      );
    });
  });
}
