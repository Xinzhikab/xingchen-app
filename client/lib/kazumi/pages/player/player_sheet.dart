import 'package:material_ui/material_ui.dart';
import 'package:xingchen/kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/dialog/dialog.dart';
import 'package:xingchen/kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:xingchen/kazumi/bean/widget/side_panel_transition.dart';
import 'package:xingchen/kazumi/pages/video/video_side_panel.dart';

enum PlayerSheet {
  details,
  autoNext,
  skip,
  timer,
  expiry,
  resolution,
  compatibility,
  destination,
  source,
  danmakuSettings,
  subtitles,
  audioTracks,
  cast;

  static final _open = Expando<Set<PlayerSheet>>();

  Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    bool? useSidePanel,
    WidgetBuilder? landscapeDialog,
    bool disableAnimations = false,
    KazumiDialogHandle<T>? handle,
  }) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    final open = _open[navigator] ??= <PlayerSheet>{};
    if (!open.add(this)) return null;
    final orientation = MediaQuery.orientationOf(context);
    final side = useSidePanel ?? orientation == Orientation.landscape;
    final buildContent = side && landscapeDialog != null
        ? landscapeDialog
        : builder;
    final owner = handle ?? KazumiDialogHandle<T>();
    Widget content(BuildContext context) {
      // Route constraints are fixed at push time. On rotation dismiss only
      // this route so reopening uses the new layout.
      if (MediaQuery.orientationOf(context) != orientation) {
        owner.dismiss();
        return const SizedBox.shrink();
      }
      return buildContent(context);
    }

    try {
      if (!side) {
        final view = MediaQueryData.fromView(View.of(context));
        return await showAdaptiveBottomSheet<T>(
          context: context,
          useRootNavigator: true,
          handle: owner,
          maxHeightFactor: 0.75,
          // VideoPageLayout consumes the top safe area before the player.
          reservedTop:
              view.padding.top + MediaQuery.sizeOf(context).width * 9 / 16,
          routeSettings: KazumiDialog.routeSettings,
          builder: content,
        );
      }
      if (landscapeDialog != null) {
        return await KazumiDialog.show<T>(
          context: context,
          handle: owner,
          builder: content,
        );
      }
      return await KazumiDialog.show<T>(
        context: context,
        handle: owner,
        useSafeArea: false,
        clickMaskDismiss: false,
        transitionDuration:
            disableAnimations || MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : SidePanelTransition.duration,
        transitionBuilder: (context, animation, _, child) => Stack(
          fit: StackFit.expand,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => owner.dismiss(),
            ),
            Align(
              alignment: Alignment.centerRight,
              child: SidePanelTransition(animation: animation, child: child),
            ),
          ],
        ),
        builder: (context) => LayoutBuilder(
          builder: (context, constraints) => VideoSidePanelSurface(
            width: constraints.maxWidth,
            child: Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Builder(builder: content),
            ),
          ),
        ),
      );
    } finally {
      open.remove(this);
    }
  }
}

/// Keep the header and controls reachable even above a landscape keyboard.
class PlayerSheetBody extends StatelessWidget {
  const PlayerSheetBody({
    super.key,
    required this.header,
    required this.children,
  });
  final MaterialBottomSheetHeader header;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: SingleChildScrollView(
      primary: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          header,
          Padding(
            padding: materialBottomSheetContentPadding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: children,
            ),
          ),
        ],
      ),
    ),
  );
}
