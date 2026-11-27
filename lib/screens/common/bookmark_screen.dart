import 'package:easy_localization/easy_localization.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:phosphor_flutter/phosphor_flutter.dart';
import 'package:provider/provider.dart';

import '../../catalog/home_feed_controller.dart';
import '../../catalog/media_item.dart';
import '../../constants/app_constants.dart';
import '../../design/app_palette.dart';
import '../../design/app_tokens.dart';
import '../../mobile/my_list.dart';
import '../../mobile/widgets/page_kit.dart';
import '../../mobile/widgets/poster_grid.dart';
import '../../mobile/widgets/skeletons.dart';
import '../../provider/bookmark_provider.dart';
import '../../services/bookmark_sync_service.dart';
import '../../services/globle_method.dart';
import '../../widgets/liquid_glass.dart';
import '/screens/common/sync_screen.dart';
import '../../widgets/hosted_ads_banner.dart';

class BookmarkScreen extends StatefulWidget {
  const BookmarkScreen({this.embedded = false, super.key});

  final bool embedded;

  @override
  State<BookmarkScreen> createState() => _BookmarkScreenState();
}

class _BookmarkScreenState extends State<BookmarkScreen> {
  final FirebaseAuth _auth = FirebaseAuth.instance;
  User? user;
  int _selectedKind = 0;

  @override
  void initState() {
    super.initState();
    getData();
    _triggerAutoSync();
  }

  void _triggerAutoSync() async {
    if (BookmarkSyncService.instance.canSync) {
      await BookmarkSyncService.instance.autoSyncIfSignedIn();
      if (mounted) {
        context.read<BookmarkProvider>().fetchBookmarks();
      }
    }
  }

  void getData() async {
    user = _auth.currentUser;
  }

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final bookmarkProvider = Provider.of<BookmarkProvider>(context);
    final gutter = AppSpace.gutter(context);

    return Scaffold(
      backgroundColor: palette.page,
      body: SafeArea(
        bottom: false,
        // Beta110 item 5: the header floats over the scrolling grid,
        // transparent like Home's — the back circle, the "Bookmarks"
        // title pill and the sync circle float, and the grid runs under
        // them. The content starts below the floating block (8 + 48),
        // keeping its 12 dp gap under the header.
        child: Stack(
          children: <Widget>[
            Positioned.fill(
              top: AppSpace.sm + 48.0,
              child: Column(
                children: <Widget>[
                  // A little narrower than full width, and dropped down from
                  // the header so the two never read as glued together. The
                  // rail stays 52 dp tall: shorter would drop its segments
                  // under the 48 dp tap-target floor.
                  const SizedBox(height: AppSpace.md),
                  Padding(
                    padding: EdgeInsets.symmetric(horizontal: gutter + 16),
                    child: SegmentSwitch<int>(
                      selected: _selectedKind,
                      onChanged: (value) =>
                          setState(() => _selectedKind = value),
                      segments: <Segment<int>>[
                        Segment<int>(0, tr('movies'),
                            icon: PhosphorIcons.filmStrip()),
                        Segment<int>(1, tr('tv_series'),
                            icon: PhosphorIcons.television()),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.xs),
                  RemoteHostedAdsBanner(
                    placement: 'bookmarks',
                  ),
                  Expanded(
                    // Only the selected tab is built: an IndexedStack built both
                    // grids at once, so the hidden tab fired all of its poster
                    // image requests concurrently with the visible one and the
                    // visible grid's posters queued behind them (beta87).
                    child: _selectedKind == 0
                        ? _SavedGrid(
                            items: MyList.items(context,
                                filter: HomeFilter.movies),
                            loading: bookmarkProvider.isLoading,
                            emptyMessage: tr('no_movies_bookmarked'),
                          )
                        : _SavedGrid(
                            items: MyList.items(context,
                                filter: HomeFilter.series),
                            loading: bookmarkProvider.isLoading,
                            emptyMessage: tr('no_tv_bookmarked'),
                          ),
                  ),
                ],
              ),
            ),
            Positioned(
              top: AppSpace.sm,
              left: gutter,
              right: gutter,
              // Header model: back circle / "Bookmarks" title pill / sync
              // circle, each its own pill. The circles are 40 dp (was 48)
              // and the sync circle is a true circle, so there is clear
              // breathing room down to the toggle below.
              child: GlassHeaderRow(
                glass: true,
                title: tr('bookmarks'),
                leading: widget.embedded || !Navigator.of(context).canPop()
                    ? const SizedBox.square(dimension: 48)
                    : const GlassBackButton(size: 40),
                trailing: GlassRoundButton(
                  glass: true,
                  tooltip: tr('sync'),
                  icon: PhosphorIcons.arrowsClockwise(),
                  size: 40,
                  onPressed: _syncBookmarks,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _syncBookmarks() {
    if (user == null || user!.isAnonymous) {
      GlobalMethods.showCustomScaffoldMessage(
        SnackBar(
          content: Text(
            tr('bookmark_feature_notice'),
            style: kTextVerySmallBodyStyle,
            maxLines: 6,
          ),
        ),
        context,
      );
      return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const SyncScreen()),
    ).then((_) {
      if (!mounted) return;
      context.read<BookmarkProvider>().fetchBookmarks();
    });
  }
}

/// One kind of saved titles: the browse grid while there are any, its
/// skeleton while the first read is on its way, and the empty state after.
class _SavedGrid extends StatelessWidget {
  const _SavedGrid({
    required this.items,
    required this.loading,
    required this.emptyMessage,
  });

  final List<MediaItem> items;
  final bool loading;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty && loading) return const PosterGridSkeleton();
    if (items.isEmpty) {
      return EmptyState(
        icon: PhosphorIcons.bookmarkSimple(),
        title: tr('bookmarks'),
        message: emptyMessage,
      );
    }
    return PosterGrid(items: items);
  }
}
