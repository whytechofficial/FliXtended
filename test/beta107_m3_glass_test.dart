import 'package:flixquest/mobile/widgets/pill_button.dart';
import 'package:flixquest/models/app_colors.dart';
import 'package:flixquest/screens/common/player/player_watch_page.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

void main() {
  // Beta107 item 4 (Aadil, Nov 26, "let the Material D3 completely
  // take over the app"): the app is Material 3 — flat tonal surfaces,
  // NO glass blur and NO glass fill anywhere — EXCEPT the circled
  // areas, which keep their glass exactly as it is now (the hero Play
  // button gets liquid-glass blur; the details action chips and the
  // player controls stay as they are). These tests pin the boundary:
  // every non-exempt surface is flat, and every exempt one still
  // blurs. (The player controls live in the fork; their shape-matched
  // blur is pinned by better_player_glass_blur_test.dart there.)
  // Beta115 (Aadil, Nov 27, "we will enable it on pills"): the
  // boundary moves — EVERY pill is frosted at the pill standard
  // (Android 17 frosted strength), the player untouched. The pill
  // below is the one blur in this column; the card, sheet, header,
  // button and round button stay flat.

  testWidgets('beta115: pills blur, non-pill chrome stays flat',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: const Scaffold(
          body: SingleChildScrollView(
            child: Column(
              children: [
                GlassCard(child: Text('card')),
                GlassChip(selected: true, child: Text('chip')),
                LiquidGlassPill(child: Text('pill')),
                LiquidGlassSheet(child: Text('sheet')),
                GlassHeaderRow(title: 'Title'),
                GlassPillButton(label: 'Confirm', onPressed: null),
                GlassRoundButton(icon: Icons.add, onPressed: null),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // Exactly three BackdropFilters in the column — the selected
    // chip, the pill and the header's back circle (all pills, all
    // frosted at the pill standard, beta115). Beta119: the selected
    // chip blurs like every other pill now — its frosted accent fill
    // lets the blur show through. The card, sheet, header title pill
    // (flat without glass), button and round button stay flat.
    expect(find.byType(BackdropFilter), findsNWidgets(3));
  });

  testWidgets('beta107: hero Play button has liquid-glass blur',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        // The brand theme: the accent IS the title gold, so the
        // button's tint is gold (solidGoldOf keeps the accent's hue).
        theme: ThemeData(colorScheme: AppColor.flixtendedDefault(true)),
        home: Scaffold(
          body: Center(
            child: PillButton(
              label: 'Play',
              icon: PhosphorIcons.play(PhosphorIconsStyle.fill),
              glass: true,
              primary: true,
              onArtwork: true,
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // The one hero exception: the Play button blurs the artwork
    // behind it, with the title gold as its tint.
    expect(find.byType(BackdropFilter), findsOneWidget);
    final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
    expect(glass.glass, isTrue);
    expect(glass.tint, isNotNull);
    expect(
      HSLColor.fromColor(glass.tint!).hue,
      inInclusiveRange(30, 50),
    );
  });

  testWidgets('beta107: details action chips keep their glass',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Center(
            child: WatchActionChip(
              action: WatchAction(
                icon: PhosphorIcons.play(),
                label: 'Hampi',
                primary: true,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    // The circled chip row stays exactly as it is now: glass with
    // its blur, primary tint and gold edge.
    expect(find.byType(BackdropFilter), findsOneWidget);
    final glass = tester.widget<LiquidGlass>(find.byType(LiquidGlass));
    expect(glass.glass, isTrue);
    expect(glass.tint, isNotNull);
    expect(glass.borderColor, isNotNull);
  });

  testWidgets('beta107: a plain hero Watchlist button is glass too',
      (tester) async {
    // The hero action row is one circled area: the Play button gets
    // the blur, and the Watchlist button beside it keeps the glass
    // it already had (it was never solid gold).
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(brightness: Brightness.dark),
        home: Scaffold(
          body: Center(
            child: PillButton(
              label: 'Watchlist',
              icon: PhosphorIcons.plus(),
              glass: true,
              onArtwork: true,
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(BackdropFilter), findsOneWidget);
  });
}
