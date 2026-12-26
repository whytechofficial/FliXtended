import 'package:flixquest/mobile/widgets/filter_chips.dart';
import 'package:flixquest/widgets/liquid_glass.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

void main() {
  Widget buildBar({
    required String selected,
    required double width,
    required void Function(String) onSelect,
    required VoidCallback onSurprise,
  }) {
    final specs = <FilterChipSpec>[
      FilterChipSpec(
        label: 'All',
        icon: PhosphorIcons.squaresFour(),
        selected: selected == 'All',
        onTap: () => onSelect('All'),
      ),
      FilterChipSpec(
        label: 'Movies',
        icon: PhosphorIcons.filmSlate(),
        selected: selected == 'Movies',
        onTap: () => onSelect('Movies'),
      ),
      FilterChipSpec(
        label: 'Series',
        icon: PhosphorIcons.television(),
        selected: selected == 'Series',
        onTap: () => onSelect('Series'),
      ),
      FilterChipSpec(
        label: 'Live TV',
        icon: PhosphorIcons.broadcast(),
        onTap: () {},
      ),
      FilterChipSpec(
        label: 'Categories',
        icon: PhosphorIcons.listDashes(),
        dropdown: true,
        onTap: () {},
      ),
      FilterChipSpec(
        label: 'Surprise',
        icon: PhosphorIcons.diceFive(),
        onTap: onSurprise,
      ),
    ];
    return MaterialApp(
      theme: ThemeData.dark().copyWith(
        colorScheme: const ColorScheme.dark(primary: LiquidGlass.gold),
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: width,
            child: ExpandingFilterBar(chips: specs),
          ),
        ),
      ),
    );
  }

  for (final width in [360.0, 412.0]) {
    testWidgets('grouped pill bar + separate Surprise dice fit without scroll at ${width}dp', (tester) async {
      var selected = 'All';
      var surpriseTapped = 0;

      await tester.pumpWidget(
        StatefulBuilder(
          builder: (context, setState) => buildBar(
            selected: selected,
            width: width,
            onSelect: (v) => setState(() => selected = v),
            onSurprise: () => surpriseTapped++,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // No horizontal ListView / SingleChildScrollView inside ExpandingFilterBar.
      expect(find.byType(ListView), findsNothing);
      expect(find.byType(SingleChildScrollView), findsNothing);

      // Exactly ONE grouped LiquidGlass pill container holding the 5 nav/filter chips.
      final containerFinder = find.byType(LiquidGlass);
      expect(containerFinder, findsOneWidget);
      final containerSize = tester.getSize(containerFinder);
      final surpriseSize = tester.getSize(find.bySemanticsLabel('Surprise'));

      // Selected pill shows its label text; unselected pills are icon-only.
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Movies'), findsNothing);
      expect(find.text('Surprise'), findsNothing);

      // Surprise is separate from the grouped container and uses the dice icon.
      expect(
        find.descendant(of: containerFinder, matching: find.bySemanticsLabel('Surprise')),
        findsNothing,
      );
      expect(find.byIcon(PhosphorIcons.diceFive()), findsOneWidget);
      expect(surpriseSize.width, greaterThanOrEqualTo(48.0));
      expect(surpriseSize.height, greaterThanOrEqualTo(48.0));

      // Container hugs content (strictly narrower than the full row minus Surprise).
      final usableWidth = width - 32.0; // 16dp gutters each side
      expect(containerSize.width, lessThanOrEqualTo(usableWidth - 10.0 - 48.0));
      // ignore: avoid_print
      print(
        '[PillMeasure] viewport=${width}dp All container=${containerSize.width.toStringAsFixed(1)}dp '
        'surprise=${surpriseSize.width.toStringAsFixed(1)}dp',
      );
      expect(tester.takeException(), isNull);

      // Tapping Movies expands Movies and collapses All.
      await tester.tap(find.bySemanticsLabel('Movies'));
      await tester.pumpAndSettle();
      expect(find.text('Movies'), findsOneWidget);
      expect(find.text('All'), findsNothing);
      final moviesContainerSize = tester.getSize(containerFinder);
      // ignore: avoid_print
      print(
        '[PillMeasure] viewport=${width}dp Movies container=${moviesContainerSize.width.toStringAsFixed(1)}dp',
      );
      expect(tester.takeException(), isNull);

      // Tapping Surprise fires action and does NOT change selected pill.
      await tester.tap(find.bySemanticsLabel('Surprise'));
      await tester.pumpAndSettle();
      expect(surpriseTapped, 1);
      expect(find.text('Movies'), findsOneWidget);
      expect(find.text('Surprise'), findsNothing);
    });
  }
}
