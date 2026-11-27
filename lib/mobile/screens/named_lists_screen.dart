import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../models/named_list.dart';
import '../../provider/named_lists_provider.dart';
import '../../services/tmdb_list_import.dart';
import '../../widgets/liquid_glass.dart';
import '../widgets/list_cards.dart';
import '../widgets/named_list_cover_sheet.dart';
import '../widgets/named_list_dialogs.dart';
import '../widgets/poster_card.dart';
import 'named_list_detail_screen.dart';

/// Every named list, past the four the My screen shows inline. Reached
/// from the lists section's See all link once there are five or more.
///
/// Beta89 items 4, 5 and 17: the lists are poster cards in a grid —
/// three across on a phone, more as the screen widens — each card the
/// list's cover poster with its name (ellipsis when long) and title
/// count under it. No more rows. The header follows the header model:
/// a 40 dp back circle, a centred "Your lists" title pill, and a true
/// 40 dp + circle of its own. Long-pressing a card changes its cover.
class NamedListsScreen extends StatelessWidget {
  const NamedListsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final namedLists = context.watch<NamedListsProvider>();
    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        bottom: false,
        // Beta110 item 5: the header floats over the scrolling lists,
        // transparent like Home's — the back circle, the "My Lists"
        // title pill and the "+" circle float, and the grid runs under
        // them. The content starts below the floating block (8 + 48),
        // keeping its 12 dp gap under the header.
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              top: AppSpace.sm + 48.0,
              child: Column(
                children: <Widget>[
                  const SizedBox(height: AppSpace.md),
                  Expanded(
                    child: namedLists.lists.isEmpty
                        ? Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: AppSpace.gutter(context),
                              vertical: AppSpace.md,
                            ),
                            child: Align(
                              alignment: Alignment.topLeft,
                              child: Text(
                                tr('no_lists_yet'),
                                style: AppType.body
                                    .copyWith(color: palette.mutedText),
                              ),
                            ),
                          )
                        : _ListsGrid(lists: namedLists.lists),
                  ),
                ],
              ),
            ),
            Positioned(
              top: AppSpace.sm,
              left: AppSpace.gutter(context),
              right: AppSpace.gutter(context),
              child: GlassHeaderRow(
                glass: true,
                title: tr('my_lists'),
                leading: Navigator.of(context).canPop()
                    ? const GlassBackButton(size: 40)
                    : const SizedBox.square(dimension: 48),
                trailing: GlassRoundButton(
                  glass: true,
                  icon: PhosphorIcons.plus(),
                  size: 40,
                  onPressed: () => showNamedListPlusSheet(
                    context,
                    onNewList: () => _createList(context),
                    onImport: () => _importList(context),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _createList(BuildContext context) async {
    final form = await showNamedListNameDialog(
      context,
      title: tr('new_list'),
      confirmLabel: tr('create'),
    );
    if (form == null || !context.mounted) return;
    final created = await context.read<NamedListsProvider>().createList(
          form.name,
          description: form.description,
        );
    if (created == null || !context.mounted) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => NamedListDetailScreen(listId: created.id),
      ),
    );
  }

  Future<void> _importList(BuildContext context) async {
    final link = await showImportTmdbListDialog(context);
    if (link == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final list = await importListFromLink(context, link);
      if (!context.mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => NamedListDetailScreen(listId: list.id),
        ),
      );
    } on TmdbListImportException catch (error) {
      if (!context.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              tr(switch (error.error) {
                TmdbListImportError.invalidLink => 'import_invalid_link',
                TmdbListImportError.fetchFailed => 'import_failed',
                TmdbListImportError.emptyList => 'import_empty_list',
              }),
            ),
          ),
        );
    } catch (_) {
      if (!context.mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('import_failed'))));
    }
  }
}

/// The lists as poster cards in a grid: three across on a phone, five
/// from tablet width and six on a wide screen, the app's poster-grid
/// columns. Each cell is exactly a poster tall plus the name and count
/// lines under it, so the grid measures from the poster's own width.
class _ListsGrid extends StatelessWidget {
  const _ListsGrid({required this.lists});

  final List<NamedList> lists;

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final gutter = AppSpace.gutter(context);
    final columns = width >= AppBreakpoints.wide
        ? 6
        : width >= AppBreakpoints.tablet
            ? 5
            : 3;
    final cellWidth =
        (width - gutter * 2 - 10.0 * (columns - 1)) / columns;
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        gutter,
        AppSpace.sm,
        gutter,
        AppSpace.xxl + MediaQuery.paddingOf(context).bottom,
      ),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 14,
        crossAxisSpacing: 10,
        // Poster plus a one-line name and the count line under it.
        mainAxisExtent: cellWidth / PosterCard.aspectRatio + 44,
      ),
      itemCount: lists.length,
      itemBuilder: (context, index) {
        final list = lists[index];
        return _ListPosterCard(list: list);
      },
    );
  }
}

/// One list as a poster card: its cover, the name on one line with an
/// ellipsis when long, and the title count in small muted text under
/// it. Tap opens the list; long-press changes its cover.
class _ListPosterCard extends StatelessWidget {
  const _ListPosterCard({required this.list});

  final NamedList list;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return Pressable(
      onTap: () => Navigator.of(context).push<void>(
        MaterialPageRoute<void>(
          builder: (_) => NamedListDetailScreen(listId: list.id),
        ),
      ),
      onLongPress: () => showChangeCoverSheet(context, list),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          NamedListCover(list: list),
          const SizedBox(height: 6),
          Text(
            list.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.body.copyWith(color: palette.foreground),
          ),
          Text(
            listCountLabel(list),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppType.metadata.copyWith(color: palette.mutedText),
          ),
        ],
      ),
    );
  }
}
