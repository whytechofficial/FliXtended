import 'package:flixquest/mobile/widgets/filter_chips.dart';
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
        icon: PhosphorIcons.shuffle(),
        onTap: onSurprise,
      ),
    ];
    return MaterialApp(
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
    testWidgets('six pills visible without horizontal scroll at ${width}dp', (tester) async {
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

      // Selected pill shows its label text; unselected pills are icon-only.
      expect(find.text('All'), findsOneWidget);
      expect(find.text('Movies'), findsNothing);
      expect(find.text('Surprise'), findsNothing);

      // Measure row width (no overflow exceptions allowed).
      expect(tester.takeException(), isNull);
      final rowBox = tester.getSize(find.byType(Row).first);
      expect(rowBox.width, lessThanOrEqualTo(width));

      // Tapping Movies expands Movies and collapses All.
      await tester.tap(find.bySemanticsLabel('Movies'));
      await tester.pumpAndSettle();
      expect(find.text('Movies'), findsOneWidget);
      expect(find.text('All'), findsNothing);

      // Tapping Surprise fires action and does NOT change selected pill.
      await tester.tap(find.bySemanticsLabel('Surprise'));
      await tester.pumpAndSettle();
      expect(surpriseTapped, 1);
      expect(find.text('Movies'), findsOneWidget);
      expect(find.text('Surprise'), findsNothing);
    });
  }
}
