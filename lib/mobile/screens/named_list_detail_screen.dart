import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/media_item.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../models/list_theme.dart';
import '../../provider/app_dependency_provider.dart';
import '../../provider/named_lists_provider.dart';
import '../../widgets/list_theme_symbols.dart';
import '../../widgets/liquid_glass.dart';
import '../../widgets/occasional_effect_overlay.dart';
import '../widgets/named_list_cover_sheet.dart';
import '../widgets/named_list_dialogs.dart';
import '../widgets/page_kit.dart';
import '../widgets/poster_card.dart';
import '../widgets/poster_grid.dart';

/// One named list: its titles as posters, each with a remove button.
/// Tapping a poster opens its details, as everywhere else; the list
/// itself is renamed, deleted and given a new cover from the actions above.
///
/// Beta90 item 20: a list whose title matches a [ListTheme] keyword
/// (Marvel, horror, Oscar…) takes that theme inside this screen ONLY —
/// its colours as the background tint and kicker accent, plus the FULL
/// effects overlay ([OccasionalEffectOverlay] with the theme's effect,
/// the same overlay the seasonal effects use), scoped to this screen.
/// Beta91 item 5: the theme's OWN symbols float around too — the
/// subject's icons ([ListThemeSymbolsOverlay]: Batman's bat, Superman's
/// S, the Flash bolt, Iron Man's arc reactor, Captain America's shield,
/// lightsabers, John Wick's coat, gun, bullets and pencil), drawn as
/// simple original shapes. The rest of the app stays on the default
/// charcoal+gold, and generic titles ("my favorites", "watch later")
/// match no theme, so this screen is exactly as before for them. Both
/// overlays honour the user's effects toggle and reduced motion, like
/// the seasonal one does.
class NamedListDetailScreen extends StatelessWidget {
  const NamedListDetailScreen({required this.listId, super.key});

  final String listId;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final lists = context.watch<NamedListsProvider>();
    final list = lists.listById(listId);
    final theme = ListTheme.detect(list?.name ?? '');
    final occasionalTheme = theme?.toOccasionalTheme();
    // The user's effects toggle gates the list effects, as it gates the
    // seasonal ones; a missing provider (a bare widget test) leaves
    // them on rather than breaking the screen.
    var effectsEnabled = true;
    try {
      effectsEnabled =
          context.watch<AppDependencyProvider>().occasionalEffectsEnabled;
    } catch (_) {
      effectsEnabled = true;
    }
    final background = theme == null
        ? palette.page
        : theme.backgroundFor(Theme.of(context).brightness);

    return Scaffold(
      backgroundColor: background,
      body: SafeArea(
        bottom: false,
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            // A wash of the theme's primary behind the posters, fading
            // out down the screen — the colour half of the theming.
            if (theme != null)
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: <Color>[
                      theme.primary.withValues(alpha: .14),
                      theme.primary.withValues(alpha: 0),
                    ],
                    stops: const <double>[0, .45],
                  ),
                ),
              ),
            if (list == null)
              EmptyState(
                icon: PhosphorIcons.listDashes(),
                title: tr('my_lists'),
                message: tr('list_not_found'),
              )
            else if (list.items.isEmpty)
              EmptyState(
                icon: PhosphorIcons.listDashes(),
                title: list.name,
                message: tr('list_is_empty'),
              )
            else
              // Beta110 item 5: the content starts below the floating
              // header block (8 + 48 + 8).
              Padding(
                padding: const EdgeInsets.only(
                    top: AppSpace.sm + 48.0 + AppSpace.sm),
                child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (list.description.isNotEmpty)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        AppSpace.gutter(context),
                        AppSpace.sm,
                        AppSpace.gutter(context),
                        AppSpace.sm,
                      ),
                      child: Text(
                        list.description,
                        style:
                            AppType.body.copyWith(color: palette.mutedText),
                      ),
                    ),
                  Expanded(
                    child: GridView.builder(
                      padding: EdgeInsets.fromLTRB(
                        AppSpace.gutter(context),
                        AppSpace.sm,
                        AppSpace.gutter(context),
                        AppSpace.xxl + MediaQuery.paddingOf(context).bottom,
                      ),
                      gridDelegate: posterGridDelegate(context),
                      itemCount: list.items.length,
                      itemBuilder: (context, index) {
                        final entry = list.items[index];
                        final item = entry.toMediaItem();
                        return LayoutBuilder(
                          builder: (context, constraints) => Stack(
                            children: <Widget>[
                              PosterCard(
                                item: item,
                                width: constraints.maxWidth,
                              ),
                              PositionedDirectional(
                                top: 6,
                                end: 6,
                                child: _RemoveButton(
                                  onPressed: () =>
                                      _remove(context, list.id, item),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
                ),
              ),
            // Beta110 item 5: the header floats over the scrolling
            // posters, transparent like Home's — the back circle, the
            // list-name title pill (the theme's name as the kicker over
            // it) and the four action circles float, and the grid runs
            // under them.
            Positioned(
              top: AppSpace.sm,
              left: AppSpace.gutter(context),
              right: AppSpace.gutter(context),
              child: GlassHeaderRow(
                glass: true,
                title: list?.name ?? tr('my_lists'),
                // The theme's name as the kicker: "Marvel" over the list name.
                subtitle: theme?.displayName,
                trailing: list == null
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          // Beta90 item 9: every header action — back,
                          // cover, share, rename, delete — sits in its
                          // own glass circle (40dp, the beta89 header
                          // standard), never a bare icon.
                          GlassRoundButton(
                            glass: true,
                            size: 40,
                            icon: PhosphorIcons.image(),
                            tooltip: tr('change_cover'),
                            onPressed: () =>
                                showChangeCoverSheet(context, list),
                          ),
                          const SizedBox(width: AppSpace.sm),
                          GlassRoundButton(
                            glass: true,
                            size: 40,
                            icon: PhosphorIcons.shareNetwork(),
                            tooltip: tr('share_list'),
                            onPressed: () =>
                                showListShareSheet(context, list),
                          ),
                          const SizedBox(width: AppSpace.sm),
                          GlassRoundButton(
                            glass: true,
                            size: 40,
                            icon: PhosphorIcons.pencilSimple(),
                            tooltip: tr('rename_list'),
                            onPressed: () => _rename(
                                context, list.name, list.description),
                          ),
                          const SizedBox(width: AppSpace.sm),
                          GlassRoundButton(
                            glass: true,
                            size: 40,
                            icon: PhosphorIcons.trash(),
                            tooltip: tr('delete_list'),
                            iconColor:
                                Theme.of(context).colorScheme.error,
                            onPressed: () => _delete(context, list.name),
                          ),
                        ],
                      ),
              ),
            ),
            // The full effects overlay, scoped to this screen and above
            // the posters like the seasonal overlay sits above the app:
            // non-interactive, so taps pass straight through to the grid.
            if (occasionalTheme != null)
              Positioned.fill(
                child: OccasionalEffectOverlay(
                  theme: occasionalTheme,
                  enabled: effectsEnabled,
                ),
              ),
            // The theme's own floating symbols (beta91 item 5), above
            // the generic effects: the subject's icons drifting around
            // the screen, non-interactive like the overlay above.
            if (theme != null)
              Positioned.fill(
                child: ListThemeSymbolsOverlay(
                  theme: theme,
                  enabled: effectsEnabled,
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _rename(
    BuildContext context,
    String currentName,
    String currentDescription,
  ) async {
    final form = await showNamedListNameDialog(
      context,
      title: tr('rename_list'),
      confirmLabel: tr('save'),
      initialName: currentName,
      initialDescription: currentDescription,
    );
    if (form == null || !context.mounted) return;
    await context.read<NamedListsProvider>().updateListDetails(
          listId,
          form.name,
          form.description,
        );
  }

  Future<void> _delete(BuildContext context, String name) async {
    final confirmed = await showConfirmDialog(
      context,
      icon: PhosphorIcons.trash(),
      title: tr('delete_list'),
      message: tr(
        'delete_list_message',
        namedArgs: <String, String>{'name': name},
      ),
      confirmLabel: tr('delete'),
      destructive: true,
    );
    if (confirmed != true || !context.mounted) return;
    await context.read<NamedListsProvider>().deleteList(listId);
    if (context.mounted) Navigator.of(context).pop();
  }

  Future<void> _remove(
    BuildContext context,
    String listId,
    MediaItem item,
  ) async {
    await context.read<NamedListsProvider>().removeFromList(
          listId,
          item.kind,
          item.id,
        );
    if (!context.mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(tr('removed_from_list')),
          duration: const Duration(seconds: 2),
        ),
      );
  }
}

/// The small close button over a poster. A plain icon would vanish on a
/// bright poster, so it sits on a dimmed circle.
class _RemoveButton extends StatelessWidget {
  const _RemoveButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black.withValues(alpha: .55),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onPressed,
        child: const Padding(
          padding: EdgeInsets.all(6),
          child: Icon(Icons.close, size: 16, color: Colors.white),
        ),
      ),
    );
  }
}
