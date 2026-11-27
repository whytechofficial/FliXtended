import 'dart:async';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../catalog/continue_watching.dart';
import '../../catalog/media_item.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../models/wellness_insights.dart';
import '../../models/wellness_recap_story.dart';
import '../../widgets/liquid_glass.dart';
import '../../provider/bookmark_provider.dart';
import '../../provider/named_lists_provider.dart';
import '../../provider/offline_download_provider.dart';
import '../../provider/recently_watched_provider.dart';
import '../../provider/settings_provider.dart';
import '../../provider/wellness_provider.dart';
import '../../services/tmdb_list_import.dart';
import '../../screens/common/about.dart';
import '../../screens/common/bookmark_screen.dart';
import '../../screens/common/downloads_screen.dart';
import '../../screens/common/server_status_screen.dart';
import '../../screens/common/tv_sign_in_approval_screen.dart';
import '../widgets/named_list_dialogs.dart';
import 'named_list_detail_screen.dart';
import 'named_lists_screen.dart';
import '../../screens/common/settings.dart' as app_settings;
import '../../screens/common/sync_screen.dart';
import '../../screens/common/update_screen.dart';
import '../../screens/user/edit_profile.dart';
import '../../screens/wellness/wellness_screen.dart';
import '../../services/auth_navigation_service.dart';
import '../../services/flixquest_auth_service.dart';
import '../widgets/list_cards.dart';
import '../widgets/media_rows.dart';
import '../widgets/page_kit.dart';

/// The phone library and account tab. Local media is useful immediately and
/// remote profile data only enhances the header when it is available.
class MyFlixQuestScreen extends StatefulWidget {
  const MyFlixQuestScreen({super.key});

  @override
  State<MyFlixQuestScreen> createState() => _MyFlixQuestScreenState();
}

class _MyFlixQuestScreenState extends State<MyFlixQuestScreen> {
  User? _user;

  /// Leaving the guest session waits on the network; the pill spins until
  /// the sign-in page takes over.
  bool _signingIn = false;

  @override
  void initState() {
    super.initState();
    try {
      _user = FirebaseAuth.instance.currentUser;
    } catch (_) {
      _user = null;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_loadLocalLibrary());
    });
  }

  Future<void> _loadLocalLibrary() async {
    final downloads = context.read<OfflineDownloadProvider>();
    final bookmarks = context.read<BookmarkProvider>();
    final recent = context.read<RecentProvider>();
    if (downloads.downloads.isEmpty && !downloads.loading) {
      try {
        await downloads.refresh();
      } catch (_) {
        // The existing local snapshot, even an empty one, is still usable.
      }
    }
    await Future.wait<void>(<Future<void>>[
      _quietly(bookmarks.fetchBookmarks),
      _quietly(recent.fetchMovies),
      _quietly(recent.fetchEpisodes),
    ]);
  }

  Future<void> _quietly(Future<void> Function() load) async {
    try {
      await load();
    } catch (_) {
      // My FlixQuest is an offline-first surface. A stale local section is
      // preferable to an error replacing the whole page.
    }
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final recent = context.watch<RecentProvider>();
    final bookmarks = context.watch<BookmarkProvider>();
    final namedLists = context.watch<NamedListsProvider>();
    final downloads = context.watch<OfflineDownloadProvider>().downloads;
    final continueWatching = continueWatchingItems(
      movies: recent.movies,
      episodes: recent.episodes,
      upNext: recent.upNext,
      history: recent.history,
    );
    // Beta121: the finished cards get their own row below the
    // in-progress rail instead of sitting at its far right.
    final continueSplit = splitContinueWatching(continueWatching);
    final saved = <MediaItem>[
      ...bookmarks.movies.map(MediaItem.fromMovie),
      ...bookmarks.tvShows.map(MediaItem.fromSeries),
    ];

    return ColoredBox(
      color: palette.page,
      child: SafeArea(
        bottom: false,
        // Beta109 problem 3: the "My Flix" title pill floats at the top
        // over the scrolling page with a transparent band — it carries
        // its own solid fill, and the page runs under it and shows
        // through around it. The list's top padding clears the floating
        // title, so the profile header sits exactly where it did. Only
        // the title pins: the profile row scrolls away with the page.
        child: Stack(
          fit: StackFit.expand,
          children: <Widget>[
            ListView(
              padding: EdgeInsets.only(
                top: AppSpace.md + 48.0 + AppSpace.xl,
                bottom: 112 + MediaQuery.paddingOf(context).bottom,
              ),
              children: <Widget>[
                Padding(
                  padding:
                      EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
                  child: _ProfileHeader(
                    user: _user,
                    onProfile: () => _push(const ProfileEdit()),
                    onSignIn: _leaveGuestSession,
                    signingIn: _signingIn,
                  ),
                ),
                if (continueWatching.isNotEmpty) ...<Widget>[
                  const SizedBox(height: AppSpace.xxl),
                  if (continueSplit.inProgress.isNotEmpty)
                    ContinueRow(
                      title: tr('continue_watching'),
                      items: continueSplit.inProgress,
                    ),
                  if (continueSplit.finished.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpace.xxl),
                    ContinueRow(
                      title: tr('watched'),
                      items: continueSplit.finished,
                    ),
                  ],
                ],
                if (saved.isNotEmpty) ...<Widget>[
                  const SizedBox(height: AppSpace.xxl),
                  _MyFlixSectionHeader(
                    title: tr('my_list'),
                    onSeeAll: () => _push(const BookmarkScreen()),
                  ),
                  PosterRow(
                    items: saved,
                  ),
                ],
                const SizedBox(height: AppSpace.xxl),
                _MyFlixSectionHeader(
                  title: tr('my_lists'),
                  onSeeAll: namedLists.lists.length >= 5
                      ? () => _push(const NamedListsScreen())
                      : null,
                ),
                if (namedLists.lists.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppSpace.gutter(context),
                      vertical: AppSpace.md,
                    ),
                    child: Text(
                      tr('no_lists_yet'),
                      style: AppType.body.copyWith(color: palette.mutedText),
                    ),
                  ),
                NamedListsCardRow(
                  lists: namedLists.lists.take(4).toList(),
                  onList: (list) => _push(NamedListDetailScreen(listId: list.id)),
                  onPlus: () => showNamedListPlusSheet(
                    context,
                    onNewList: _createList,
                    onImport: _importList,
                  ),
                ),
                const SizedBox(height: AppSpace.xxl),
                _MyFlixSectionHeader(
                  title: tr('downloads'),
                  onSeeAll: () => _push(const DownloadsScreen()),
                ),
                if (downloads.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: AppSpace.gutter(context),
                      vertical: AppSpace.md,
                    ),
                    child: Text(
                      tr('no_downloads_yet'),
                      style: AppType.body.copyWith(color: palette.mutedText),
                    ),
                  )
                else
                  DownloadsCardRow(
                    downloads: downloads,
                    onDownload: () => _push(const DownloadsScreen()),
                  ),
                const SizedBox(height: AppSpace.xxl),
                // Beta90 item 12: Viewing Insights as a lean pill-shaped
                // button, not the big card — a thin glass pill with the icon,
                // label and caret centred in it.
                Padding(
                  padding:
                      EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
                  child: _ViewingInsightsPill(
                    onTap: () => _push(const WellnessScreen()),
                  ),
                ),
                const SizedBox(height: AppSpace.xxl),
                Padding(
                  padding:
                      EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
                  child: _MenuCard(
                    children: <Widget>[
                      ListRow(
                        icon: PhosphorIcons.slidersHorizontal(),
                        label: tr('settings'),
                        onTap: () => _push(const app_settings.Settings()),
                      ),
                      ListRow(
                        icon: PhosphorIcons.arrowsDownUp(),
                        label: tr('sync'),
                        onTap: () => _push(const SyncScreen()),
                      ),
                      ListRow(
                        icon: PhosphorIcons.database(),
                        label: tr('check_server'),
                        onTap: () => _push(const ServerStatusScreen()),
                      ),
                      // Approving a TV needs a signed-in phone user; guests never
                      // see a row that could not work for them.
                      if (_isSignedIn)
                        ListRow(
                          icon: PhosphorIcons.qrCode(),
                          label: tr('tv_sign_in_approve_title'),
                          subtitle: tr('tv_sign_in_approve_subtitle'),
                          onTap: () => _push(const TvSignInApprovalScreen()),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: AppSpace.md),
                Padding(
                  padding:
                      EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
                  child: _MenuCard(
                    children: <Widget>[
                      ListRow(
                        icon: PhosphorIcons.arrowCircleUp(),
                        label: tr('check_for_update'),
                        onTap: () => _push(const UpdateScreen(isForced: false)),
                      ),
                      ListRow(
                        icon: PhosphorIcons.shareNetwork(),
                        label: tr('shared_the_app'),
                        showsNext: false,
                        onTap: _shareApp,
                      ),
                      ListRow(
                        icon: PhosphorIcons.info(),
                        label: tr('about'),
                        onTap: () => _push(const AboutPage()),
                      ),
                    ],
                  ),
                ),
                // Beta90 item 21: sign out as a centred pill — icon and
                // "Sign out" text together in the middle, no huge empty space
                // to the right, and a stadium shape, not a rectangle.
                // Beta113 item 3: the glass look only when the
                // glassmorphism toggle is on — with glass off the
                // sign-out is a bright red solid button instead.
                if (_isSignedIn) ...<Widget>[
                  const SizedBox(height: AppSpace.md),
                  Padding(
                    padding:
                        EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
                    child: GlassPillButton(
                      label: tr('sign_out'),
                      icon: PhosphorIcons.signOut(),
                      destructive: true,
                      solid: !context
                          .watch<SettingsProvider>()
                          .glassmorphismEnabled,
                      onPressed: _confirmSignOut,
                    ),
                  ),
                ],
              ],
            ),
            // Beta109 problem 3: the floating title — the "My Flix"
            // title in its own 48 dp pill (beta90 item 8: a bottom-nav
            // root tab, so no back button), pinned at the top over the
            // scrolling page. Section headings below stay left-aligned.
            Positioned(
              top: AppSpace.md,
              left: 0,
              right: 0,
              child: Padding(
                padding:
                    EdgeInsets.symmetric(horizontal: AppSpace.gutter(context)),
                child: SizedBox(
                  height: 48,
                  child: LiquidGlass(
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: 12,
                    // Beta115: the My Flix title pill is frosted at
                    // the pill standard when the toggle is on.
                    glass: true,
                    maxSigma: LiquidGlass.pillBlurSigma,
                    child: Center(
                      child: Text(
                        tr('my_flixquest'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: AppType.scaled(context, AppType.pageTitle)
                            .copyWith(color: palette.foreground),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool get _isSignedIn {
    final user = _user;
    return user != null && !user.isAnonymous;
  }

  Future<void> _createList() async {
    final form = await showNamedListNameDialog(
      context,
      title: tr('new_list'),
      confirmLabel: tr('create'),
    );
    if (form == null || !mounted) return;
    final created = await context.read<NamedListsProvider>().createList(
          form.name,
          description: form.description,
        );
    if (created == null || !mounted) return;
    _push(NamedListDetailScreen(listId: created.id));
  }

  Future<void> _importList() async {
    final link = await showImportTmdbListDialog(context);
    if (link == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final list = await importListFromLink(context, link);
      if (!mounted) return;
      _push(NamedListDetailScreen(listId: list.id));
    } on TmdbListImportException catch (error) {
      if (!mounted) return;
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
      if (!mounted) return;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(tr('import_failed'))));
    }
  }

  Future<void> _shareApp() async {
    context.read<SettingsProvider>().analytics.trackShare(shareType: 'App');
    await Share.share(tr('share_text'));
  }

  Future<void> _confirmSignOut() async {
    // Centred, with the exit icon and the "Sign out" title in one row:
    // the shared glass confirm dialog lays the icon above a left-aligned
    // title with a big gap between them, and this dialog is the one place
    // that gap was called out (beta89 item 7), so it carries its own
    // centred copy of the same glass dialog + glass pills.
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        final palette = AppPalette.of(dialogContext);
        final colors = Theme.of(dialogContext).colorScheme;
        return Dialog(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.hero),
          ),
          child: GlassCard(
            borderRadius: BorderRadius.circular(AppRadii.hero),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpace.xl,
                  AppSpace.xxl,
                  AppSpace.xl,
                  AppSpace.xl,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        SizedBox.square(
                          dimension: 44,
                          child: LiquidGlass(
                            borderRadius: BorderRadius.circular(999),
                            blur: false,
                            tint: colors.error.withValues(alpha: .12),
                            child: Center(
                              child: Icon(
                                PhosphorIcons.signOut(),
                                size: 22,
                                color: colors.error,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: AppSpace.md),
                        Flexible(
                          child: Text(
                            tr('sign_out'),
                            textAlign: TextAlign.center,
                            style: AppType.sectionHeader.copyWith(
                              fontFamily: AppType.bold,
                              color: palette.foreground,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpace.sm),
                    Text(
                      tr('want_to_sign_out'),
                      textAlign: TextAlign.center,
                      style: AppType.body.copyWith(color: palette.mutedText),
                    ),
                    const SizedBox(height: AppSpace.xxl),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: GlassPillButton(
                            label: tr('cancel'),
                            onPressed: () =>
                                Navigator.pop(dialogContext, false),
                          ),
                        ),
                        const SizedBox(width: AppSpace.md),
                        Expanded(
                          child: GlassPillButton(
                            label: tr('sign_out'),
                            destructive: true,
                            onPressed: () => Navigator.pop(dialogContext, true),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
    if (confirmed != true || !mounted) return;
    final analytics = context.read<SettingsProvider>().analytics;
    analytics.trackSignOut();
    analytics.resetUser();
    await _signOut();
  }

  /// Guests sign in by discarding the anonymous account, as the old profile
  /// page did.
  Future<void> _leaveGuestSession() async {
    if (_signingIn) return;
    setState(() => _signingIn = true);
    try {
      try {
        await FirebaseAuth.instance.currentUser?.delete().timeout(
              const Duration(seconds: 10),
            );
      } catch (_) {
        // A guest session can still be cleared locally when offline.
      }
      await _signOut();
    } finally {
      if (mounted) setState(() => _signingIn = false);
    }
  }

  Future<void> _signOut() async {
    await FlixQuestAuthService.signOutGoogle();
    await FirebaseAuth.instance.signOut();
    if (!mounted) return;
    await AuthNavigationService.returnToSignedOutRoot(context);
  }

  void _push(Widget page) {
    Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => page),
    );
  }
}

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({
    required this.user,
    required this.onProfile,
    required this.onSignIn,
    this.signingIn = false,
  });

  final User? user;
  final VoidCallback onProfile;
  final VoidCallback onSignIn;
  final bool signingIn;

  @override
  Widget build(BuildContext context) {
    final user = this.user;
    final guest = user == null || user.isAnonymous;
    final fallback = _ProfileSnapshot(
      name: guest ? tr('guest') : _fallbackName(user),
      photoUrl: guest ? '' : user.photoURL ?? '',
      profileId: 0,
    );
    if (guest) {
      return _ProfileHeaderContent(
        profile: fallback,
        status: tr('guest'),
        actionLabel: tr('login_signup'),
        actionIcon: PhosphorIcons.signIn(),
        onAction: onSignIn,
        busy: signingIn,
      );
    }
    return StreamBuilder<_ProfileSnapshot>(
      initialData: fallback,
      stream: _profileUpdates(user.uid, fallback),
      builder: (context, snapshot) => _ProfileHeaderContent(
        profile: snapshot.data ?? fallback,
        status: tr('signed_in'),
        actionLabel: tr('profile'),
        actionIcon: PhosphorIcons.user(),
        onAction: onProfile,
      ),
    );
  }

  static String _fallbackName(User user) {
    final displayName = user.displayName?.trim();
    if (displayName != null && displayName.isNotEmpty) return displayName;
    final email = user.email ?? '';
    final localPart = email.split('@').first.trim();
    return localPart.isEmpty ? tr('not_available') : localPart;
  }

  Stream<_ProfileSnapshot> _profileUpdates(
    String uid,
    _ProfileSnapshot fallback,
  ) async* {
    try {
      await for (final document in FirebaseFirestore.instance
          .collection('users')
          .doc(uid)
          .snapshots()) {
        final data = document.data();
        if (data == null) continue;
        yield _ProfileSnapshot(
          name: data['name']?.toString().trim().isNotEmpty == true
              ? data['name'].toString()
              : fallback.name,
          photoUrl: data['photoUrl']?.toString() ?? fallback.photoUrl,
          profileId: data['profileId'] ?? fallback.profileId,
        );
      }
    } catch (_) {
      // Keep the Firebase Auth fallback when profile metadata is unavailable.
    }
  }
}

class _ProfileHeaderContent extends StatelessWidget {
  const _ProfileHeaderContent({
    required this.profile,
    required this.status,
    required this.actionLabel,
    required this.actionIcon,
    required this.onAction,
    this.busy = false,
  });

  final _ProfileSnapshot profile;
  final String status;
  final String actionLabel;
  final IconData actionIcon;
  final VoidCallback onAction;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // The pill may take everything but the avatar and its gaps, so it
        // stays against the far end and gives way only when it must.
        final maxPill = (constraints.maxWidth -
                _ProfileAvatar.size -
                AppSpace.lg -
                AppSpace.md)
            .clamp(0.0, double.infinity);
        return Row(
          children: <Widget>[
            _ProfileAvatar(profile: profile),
            const SizedBox(width: AppSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    profile.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppType.sectionHeader.copyWith(
                      color: palette.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    status,
                    style: AppType.metadata.copyWith(color: palette.mutedText),
                  ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxPill),
              child: _GlassPillButton(
                label: actionLabel,
                icon: actionIcon,
                busy: busy,
                onPressed: onAction,
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A group of menu rows in one plain card — beta90 item 12's choice:
/// the glass comes OFF the menu groups (rectangular glass groups did
/// not look good) and they become simple One UI-style grouped rows: a
/// plain surface, hairline border, soft rounding, no glass. The grouping
/// stays; only the glass goes. [PlainGroupCard] is the same plain group
/// the beta89 Settings/About/Downloads groups already use.
class _MenuCard extends StatelessWidget {
  const _MenuCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return PlainGroupCard(
      borderRadius: BorderRadius.circular(16),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: <Widget>[
            for (var i = 0; i < children.length; i++) ...<Widget>[
              children[i],
              if (i != children.length - 1)
                Divider(height: 1, thickness: 1, color: palette.hairline),
            ],
          ],
        ),
      ),
    );
  }
}

/// A My Flix section heading (beta90 item 18): the title stays
/// left-aligned, and "See all" is a small glass pill — frosted glass in
/// the stadium shape with the label and caret centred in it — instead of
/// the old bare text link.
class _MyFlixSectionHeader extends StatelessWidget {
  const _MyFlixSectionHeader({required this.title, this.onSeeAll});

  final String title;
  final VoidCallback? onSeeAll;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final gutter = AppSpace.gutter(context);
    final onSeeAll = this.onSeeAll;
    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        gutter,
        0,
        gutter,
        AppSpace.headerGap,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: <Widget>[
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppType.sectionHeader.copyWith(
                  color: palette.foreground,
                ),
              ),
            ),
          ),
          if (onSeeAll != null)
            LiquidGlass(
              borderRadius: BorderRadius.circular(999),
              blurSigma: 12,
              // Beta115: the "See all" pill is frosted at the pill
              // standard when the toggle is on.
              glass: true,
              maxSigma: LiquidGlass.pillBlurSigma,
              child: Material(
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(999),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: onSeeAll,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Text(
                          tr('see_all'),
                          style: AppType.metadata.copyWith(
                            color: palette.foreground,
                            fontFamily: AppType.semiBold,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(width: 2),
                        Icon(
                          Directionality.of(context) == ui.TextDirection.rtl
                              ? PhosphorIcons.caretLeft()
                              : PhosphorIcons.caretRight(),
                          size: 14,
                          color: palette.foreground,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Viewing Insights as a lean pill button (beta90 item 12, beta91 item 1):
/// one thin glass pill, 48dp tall. The icon + "Viewing Insights" title stay
/// on the left, and the dead space on the right is filled with the weekly
/// summary the old card used to show — "2h 58m this week • 2 completed" —
/// right-aligned inside the pill. It is REAL data, computed the same way
/// the old card did ([WellnessInsights] for the current week from the
/// [WellnessProvider] sessions, via the existing `ins_this_week_summary`
/// string); nothing is hardcoded. With no viewing this week there is no
/// summary to show, so the pill falls back to the centred icon + title.
class _ViewingInsightsPill extends StatelessWidget {
  const _ViewingInsightsPill({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final insights = WellnessInsights.fromSessions(
      context.watch<WellnessProvider>().sessions,
      period: WellnessPeriod.forRange(WellnessRange.week, DateTime.now()),
    );
    final summary = insights.isEmpty
        ? null
        : tr('ins_this_week_summary', namedArgs: {
            'time': formatWatchedTime(insights.totalWatchedMs),
            'n': '${insights.completedTitles}',
          });
    return LiquidGlass(
      borderRadius: BorderRadius.circular(999),
      blurSigma: 12,
      // Beta115: the weekly-insights summary pill is frosted at the
      // pill standard when the toggle is on.
      glass: true,
      maxSigma: LiquidGlass.pillBlurSigma,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisAlignment: summary == null
                    ? MainAxisAlignment.center
                    : MainAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    PhosphorIcons.chartDonut(),
                    size: 20,
                    color: palette.foreground,
                  ),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      tr('viewing_insights'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: AppType.semiBold,
                        fontSize: 15,
                        height: 1.2,
                        color: palette.foreground,
                      ),
                    ),
                  ),
                  if (summary != null) ...<Widget>[
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontFamily: AppType.semiBold,
                          fontSize: 12,
                          height: 1.2,
                          color: palette.mutedText,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 6),
                  Icon(
                    Directionality.of(context) == ui.TextDirection.rtl
                        ? PhosphorIcons.caretLeft()
                        : PhosphorIcons.caretRight(),
                    size: 16,
                    color: palette.mutedText,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The profile action (Profile / Log in & sign up) as a glass pill: the
/// frosted glass panel in the stadium shape, with the icon and label
/// centred in it. Built here rather than with [PillButton] because that
/// button is a rounded rect, not a pill.
class _GlassPillButton extends StatelessWidget {
  const _GlassPillButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.busy = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    return LiquidGlass(
      borderRadius: BorderRadius.circular(999),
      blurSigma: 12,
      // Beta115: the icon-and-label pill button is frosted at the
      // pill standard when the toggle is on.
      glass: true,
      maxSigma: LiquidGlass.pillBlurSigma,
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(999),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: busy ? null : onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsetsDirectional.fromSTEB(14, 6, 16, 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  if (busy)
                    SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.foreground,
                      ),
                    )
                  else
                    Icon(icon, size: 20, color: palette.foreground),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontFamily: AppType.semiBold,
                        fontSize: 15,
                        height: 1.2,
                        color: palette.foreground,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProfileAvatar extends StatelessWidget {
  const _ProfileAvatar({required this.profile});

  static const size = 64.0;

  final _ProfileSnapshot profile;

  @override
  Widget build(BuildContext context) {
    Widget asset() => Image.asset(
          'assets/images/profiles/${profile.profileId}.png',
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Image.asset(
            'assets/images/profiles/0.png',
            fit: BoxFit.cover,
          ),
        );
    // A glass ring around the round avatar: the gold hairline in place
    // of the old hairline border, the page blurring through behind it.
    // The outer size stays 64, as the header's layout maths expects —
    // a content-sized glass panel grows by its border, so the size is
    // forced here rather than left to the panel.
    return SizedBox(
      width: size,
      height: size,
      child: LiquidGlass(
        borderRadius: BorderRadius.circular(999),
        blurSigma: 12,
        padding: const EdgeInsets.all(2),
        child: SizedBox(
          width: size - 4,
          height: size - 4,
          child: ClipOval(
            child: profile.photoUrl.trim().isEmpty
                ? asset()
                : Image.network(
                    profile.photoUrl,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => asset(),
                  ),
          ),
        ),
      ),
    );
  }
}

class _ProfileSnapshot {
  const _ProfileSnapshot({
    required this.name,
    required this.photoUrl,
    required this.profileId,
  });

  final String name;
  final String photoUrl;
  final Object profileId;
}
