import 'dart:async';

import 'package:better_player_plus/better_player_plus.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';

import '../../../design/app_tokens.dart';
import '../../../ui_components/app_ui_components.dart';
import '../../../widgets/playback_action.dart';
import '../../../widgets/liquid_glass.dart';

final Expando<ThemeData> _playerThemes = Expando<ThemeData>('playerTheme');
final Expando<ThemeData> _videoThemes = Expando<ThemeData>('videoTheme');

/// The player's look for what it opens (sheets, the portrait page): it
/// follows the app, light in Light and dark otherwise, with ink pills and the
/// accent kept for progress. Shared with the controls' own panels.
ThemeData playerSheetTheme(BuildContext context) {
  final app = Theme.of(context);
  return _playerThemes[app] ??= _figtreePanelTheme(app);
}

/// The dark panel theme whatever the mode, for anything drawn over the video
/// itself (error screens), which is dark in every theme.
ThemeData playerVideoTheme(BuildContext context) {
  final app = Theme.of(context);
  return _videoThemes[app] ??= _figtreePanelTheme(app, dark: true);
}

ThemeData _figtreePanelTheme(ThemeData app, {bool dark = false}) {
  // Navigator overlays and fullscreen routes may inherit a default theme.
  // Keep the app's typography explicit on every player-owned surface.
  return betterPlayerPanelTheme(
    app.copyWith(
      textTheme: app.textTheme.apply(fontFamily: AppType.regular).copyWith(
            labelLarge: AppType.button,
          ),
    ),
    dark: dark,
  );
}

/// Puts [child] in the player's theme: the one that follows the app, or with
/// [onVideo] the dark one for things drawn over the picture.
class PlayerTheme extends StatelessWidget {
  const PlayerTheme({required this.child, this.onVideo = false, super.key});

  final Widget child;
  final bool onVideo;

  @override
  Widget build(BuildContext context) {
    final theme =
        onVideo ? playerVideoTheme(context) : playerSheetTheme(context);
    return Theme(
      data: theme,
      // OverlayEntry has no Material ancestor. Replace MaterialApp's red,
      // double-underlined fallback style before text merges its own style.
      child: DefaultTextStyle(
        style: theme.textTheme.bodyMedium!.copyWith(
          inherit: false,
          decoration: TextDecoration.none,
        ),
        child: child,
      ),
    );
  }
}

/// Closes the sheets, dialogs and menus open over the player, so Picture in
/// Picture shows the video alone. They can sit on the player's own navigator
/// or, over Better Player's fullscreen route, on the root one.
void closePlayerPopups(BuildContext context) {
  final navigators = {
    Navigator.maybeOf(context),
    Navigator.maybeOf(context, rootNavigator: true),
  }.whereType<NavigatorState>();
  for (final navigator in navigators) {
    navigator.popUntil((route) => route is! PopupRoute);
  }
}

/// A sheet from the player: a panel in the app's mode, rounded at the top
/// and never wider than a tablet column.
Future<T?> showPlayerSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool useRootNavigator = false,
  bool isDismissible = true,
}) {
  final theme = playerSheetTheme(context);
  return showModalBottomSheet<T>(
    context: context,
    useRootNavigator: useRootNavigator,
    useSafeArea: true,
    isScrollControlled: true,
    isDismissible: isDismissible,
    // Transparent: the glass skin below blurs the player through.
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black54,
    constraints: const BoxConstraints(maxWidth: 720),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => Theme(
      data: theme,
      child: _PlayerSheetLift(
        child: LiquidGlassSheet(child: Builder(builder: builder)),
      ),
    ),
  );
}

/// Lifts a player sheet off the video in Light mode (beta91 item 4b).
/// The core glass skin's light shadow (black 0.14, blur 16) and hairline
/// (onSurface 0.14) are too faint over a dark video, so the sheet reads
/// as a flat grey slab pasted on. This wrapper — in the player-sheet
/// layer, not LiquidGlass core — adds a stronger hairline around the
/// sheet's top edge and a soft shadow cast upward over the video, so
/// the sheet lifts off the background. Dark mode keeps the core's own
/// strong shadow and is left alone.
class _PlayerSheetLift extends StatelessWidget {
  const _PlayerSheetLift({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (Theme.of(context).brightness == Brightness.dark) return child;
    final hairline =
        Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.16);
    return Container(
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
        border: Border(
          top: BorderSide(color: hairline),
          left: BorderSide(color: hairline),
          right: BorderSide(color: hairline),
        ),
        boxShadow: const <BoxShadow>[
          BoxShadow(
            color: Color(0x40000000),
            blurRadius: 28,
            offset: Offset(0, -8),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// A player sheet's frame: a handle, the title with a muted line under it,
/// the sheet's own actions at the end, then its content and an optional
/// footer.
///
/// With [glassHeader] (beta89 item 22, External Subtitles) the header
/// follows the header model instead: the title sits centred in its own
/// glass pill, and the caller passes its actions as [PlayerSheetGlassAction]
/// circles — one pill per action, never a combined bar. The pill and the
/// circles skip the blur: the sheet is already glass, and a second blur
/// on top of it goes muddy.
class PlayerSheetScaffold extends StatelessWidget {
  const PlayerSheetScaffold({
    required this.title,
    required this.child,
    this.subtitle,
    this.actions = const [],
    this.footer,
    this.showDragHandle = true,
    this.fitContent = false,
    this.subtitleMaxLines = 1,
    this.glassHeader = false,
    this.onHeaderVerticalDragUpdate,
    this.onHeaderVerticalDragEnd,
    super.key,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget child;
  final Widget? footer;
  final bool showDragHandle;
  final bool fitContent;
  final int subtitleMaxLines;
  final bool glassHeader;
  final GestureDragUpdateCallback? onHeaderVerticalDragUpdate;
  final GestureDragEndCallback? onHeaderVerticalDragEnd;

  @override
  Widget build(BuildContext context) {
    final colors = BetterPlayerPanelColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = Theme.of(context).colorScheme.primary;
    return AppResponsiveContent(
      maxWidth: 760,
      padding: EdgeInsets.zero,
      child: Column(
        mainAxisSize: fitContent ? MainAxisSize.min : MainAxisSize.max,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragUpdate: onHeaderVerticalDragUpdate,
            onVerticalDragEnd: onHeaderVerticalDragEnd,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (showDragHandle)
                  Padding(
                    padding: const EdgeInsets.only(top: 8, bottom: 4),
                    child: Container(
                      key: const Key('player_sheet_drag_handle'),
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: colors.track,
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                if (glassHeader)
                  Padding(
                    padding:
                        const EdgeInsetsDirectional.fromSTEB(20, 10, 20, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: SizedBox(
                            height: 48,
                            child: LiquidGlass(
                              borderRadius: BorderRadius.circular(999),
                              blur: false,
                              // Beta91 item 4b: the header pill needs
                              // contrast against the sheet — an accent
                              // wash + accent hairline, not the plain
                              // white frost (solid white on light grey
                              // in Light mode).
                              tint: accent.withValues(
                                alpha: dark ? 0.10 : 0.13,
                              ),
                              borderColor: accent.withValues(
                                alpha: dark ? 0.45 : 0.38,
                              ),
                              child: Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        color: colors.foreground,
                                        fontFamily: 'FigtreeBold',
                                        fontSize: 16,
                                        height: 1.2,
                                      ),
                                    ),
                                    if (subtitle?.isNotEmpty == true)
                                      Text(
                                        subtitle!,
                                        maxLines: subtitleMaxLines,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: colors.muted,
                                          fontSize: 12,
                                          height: 1.2,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                        for (final action in actions) ...[
                          const SizedBox(width: 10),
                          action,
                        ],
                      ],
                    ),
                  )
                else
                  Padding(
                    padding:
                        const EdgeInsetsDirectional.fromSTEB(20, 10, 8, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: colors.foreground,
                                  fontFamily: 'FigtreeBold',
                                  fontSize: 19,
                                  height: 1.2,
                                ),
                              ),
                              if (subtitle?.isNotEmpty == true) ...[
                                const SizedBox(height: 2),
                                Text(
                                  subtitle!,
                                  maxLines: subtitleMaxLines,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: colors.muted,
                                    fontSize: 13,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                        ...actions,
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (fitContent) child else Expanded(child: child),
          if (footer != null) footer!,
        ],
      ),
    );
  }
}

/// One choice in a player sheet: an optional picture at the start, the name,
/// a muted detail and two lines of description. The chosen one is lifted and
/// checked in ink; watch progress runs along the picture in the accent.
class PlayerChoiceCard extends StatelessWidget {
  const PlayerChoiceCard({
    required this.title,
    required this.onTap,
    this.thumbnail,
    this.subtitle,
    this.description,
    this.selected = false,
    this.progress,
    this.trailing,
    this.kicker,
    super.key,
  });

  final String title;
  final FutureOr<void> Function()? onTap;
  final Widget? thumbnail;
  final String? subtitle;
  final String? description;
  final bool selected;
  final double? progress;
  final Widget? trailing;

  /// A small uppercase line over the title ("NOW PLAYING").
  final String? kicker;

  @override
  Widget build(BuildContext context) {
    final action = onTap;
    if (action == null) return _buildCard(context, false, null);
    return PlaybackAction(
      onStart: action,
      builder: (context, busy, start) =>
          _buildCard(context, busy, busy ? null : start),
    );
  }

  Widget _buildCard(BuildContext context, bool busy, VoidCallback? activate) {
    final colors = BetterPlayerPanelColors.of(context);
    final accent = Theme.of(context).colorScheme.primary;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      selected: selected,
      button: onTap != null,
      enabled: onTap != null && !busy,
      child: Container(
        // Beta91 item 4b: the chosen row needs a clear tint — the old
        // ink wash (0.06–0.08) barely read in Light mode. Accent wash
        // + accent hairline.
        //
        // Beta110 item 8: unselected rows get the pill treatment too —
        // the unselected background one step up the container ladder
        // with the faint neutral hairline (beta96) — instead of staying
        // flat and bare like every other popup control was.
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(8),
          color: selected ? null : scheme.surfaceContainerHigh,
          border: Border.all(
            color: selected
                ? accent.withValues(alpha: dark ? 0.55 : 0.45)
                : dark
                    ? Colors.white.withValues(alpha: 0.14)
                    : scheme.onSurface.withValues(alpha: 0.14),
          ),
        ),
        child: Material(
          color: selected
              ? accent.withValues(alpha: dark ? 0.22 : 0.15)
              : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: activate,
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 12, 10),
              child: Row(
                children: [
                  if (thumbnail != null) ...[
                    Stack(
                      children: [
                        thumbnail!,
                        if (progress != null)
                          PositionedDirectional(
                            start: 0,
                            end: 0,
                            bottom: 0,
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(6),
                              ),
                              child: LinearProgressIndicator(
                                value: progress!.clamp(0, 1),
                                minHeight: 3,
                                color: accent,
                                // On the still, which is artwork in every mode.
                                backgroundColor: Colors.white24,
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (kicker != null) ...[
                          Text(
                            kicker!.toUpperCase(),
                            style: TextStyle(
                              color: colors.muted,
                              fontFamily: 'FigtreeSB',
                              fontSize: 10.5,
                              letterSpacing: 1.3,
                            ),
                          ),
                          const SizedBox(height: 3),
                        ],
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color:
                                selected ? colors.foreground : colors.secondary,
                            fontFamily: selected ? 'FigtreeBold' : 'FigtreeSB',
                            fontSize: 15,
                            height: 1.25,
                          ),
                        ),
                        if (subtitle?.isNotEmpty == true) ...[
                          const SizedBox(height: 3),
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style:
                                TextStyle(color: colors.muted, fontSize: 12.5),
                          ),
                        ],
                        if (description?.isNotEmpty == true) ...[
                          const SizedBox(height: 6),
                          Text(
                            description!,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.muted,
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  if (busy)
                    SizedBox.square(
                      dimension: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.foreground,
                      ),
                    )
                  else
                    trailing ??
                        (selected
                            ? Icon(
                                PhosphorIcons.check(PhosphorIconsStyle.bold),
                                color: colors.foreground,
                                size: 20,
                              )
                            : onTap == null
                                ? const SizedBox.shrink()
                                : Icon(
                                    PhosphorIcons.caretRight(),
                                    color: colors.muted,
                                    size: 18,
                                  )),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A sheet's bottom bar: what is chosen, and the pill that applies it.
///
/// Beta89 item 22: the bar is glass and Apply is a glass pill — the old
/// flat panel with a solid FilledButton is gone. The bar skips the blur
/// (the sheet behind it is already glass). The local-subtitles sheet
/// shares this footer, so it gets the same bar.
class PlayerSheetFooter extends StatelessWidget {
  const PlayerSheetFooter({
    required this.label,
    required this.actionLabel,
    required this.onPressed,
    super.key,
  });

  final String label;
  final String actionLabel;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = BetterPlayerPanelColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    // Beta91 item 4b: the bar needs its own surface — a hairline
    // divider above it, a lighter wash than the sheet body, and a soft
    // shadow cast up over the list — so it reads as a bar, not a flat
    // strip of the sheet.
    return Container(
      decoration: BoxDecoration(
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.30 : 0.10),
            blurRadius: 12,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(height: 1, color: colors.hairline),
          LiquidGlass(
            borderRadius: BorderRadius.zero,
            blur: false,
            tint: dark
                ? Colors.white.withValues(alpha: 0.05)
                : Colors.white.withValues(alpha: 0.35),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsetsDirectional.fromSTEB(20, 12, 16, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(label,
                          style: TextStyle(color: colors.secondary)),
                    ),
                    GlassPillButton(
                      label: actionLabel,
                      primary: true,
                      height: 40,
                      onPressed: onPressed,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A picture in a player sheet: a still, a poster or a flag, on a raised tile
/// while it loads.
class PlayerThumbnail extends StatelessWidget {
  const PlayerThumbnail({
    required this.child,
    this.width = 112,
    this.height = 70,
    super.key,
  });

  final Widget child;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final colors = BetterPlayerPanelColors.of(context);
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: ColoredBox(
        color: colors.raised,
        child: IconTheme(
          data: IconThemeData(color: colors.muted),
          child: SizedBox(width: width, height: height, child: child),
        ),
      ),
    );
  }
}

/// A plain icon button for a sheet's header.
class PlayerSheetAction extends StatelessWidget {
  const PlayerSheetAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.busy = false,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      color: BetterPlayerPanelColors.of(context).foreground,
      onPressed: onPressed,
      icon: busy
          ? const SizedBox.square(
              dimension: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Icon(icon),
    );
  }
}

/// A sheet header action as its own light-tinted glass circle (beta89
/// item 22): the sync and close buttons of the External Subtitles
/// sheet's glass header. The tint stays light and the blur stays off,
/// so the circle reads as glass on top of the sheet's own glass
/// instead of going muddy.
class PlayerSheetGlassAction extends StatelessWidget {
  const PlayerSheetGlassAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.size = 40,
    super.key,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final double size;

  @override
  Widget build(BuildContext context) {
    final colors = BetterPlayerPanelColors.of(context);
    final enabled = onPressed != null;
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 160),
      opacity: enabled ? 1 : .45,
      child: SizedBox.square(
        dimension: size,
        child: LiquidGlass(
          borderRadius: BorderRadius.circular(999),
          blur: false,
          tint: Colors.white.withValues(alpha: 0.06),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: enabled ? onPressed : null,
              child: Tooltip(
                message: tooltip,
                child: Center(
                  child: Icon(icon, size: 20, color: colors.foreground),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
