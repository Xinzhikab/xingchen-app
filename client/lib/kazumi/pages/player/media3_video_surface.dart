import 'dart:async';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'media3_bridge.dart';

class Media3VideoSurface extends StatefulWidget {
  const Media3VideoSurface({
    super.key,
    required this.bridge,
    required this.fit,
  });

  final Media3Bridge bridge;
  final BoxFit fit;

  @override
  State<Media3VideoSurface> createState() => _Media3VideoSurfaceState();
}

class _Media3VideoSurfaceState extends State<Media3VideoSurface> {
  @override
  void didUpdateWidget(Media3VideoSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.fit != oldWidget.fit) {
      unawaited(widget.bridge.setFit(widget.fit.name));
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.bridge;
    return IgnorePointer(
      child: PlatformViewLink(
        key: ObjectKey(session),
        viewType: 'xingchen/media3/view',
        surfaceFactory: (_, controller) => AndroidViewSurface(
          controller: controller as AndroidViewController,
          hitTestBehavior: PlatformViewHitTestBehavior.transparent,
          gestureRecognizers: const {},
        ),
        onCreatePlatformView: (params) {
          final view = PlatformViewsService.initExpensiveAndroidView(
            id: params.id,
            viewType: params.viewType,
            layoutDirection: TextDirection.ltr,
            creationParamsCodec: const StandardMessageCodec(),
            creationParams: session.identity,
          );
          view.addOnPlatformViewCreatedListener((id) {
            if (!mounted || !identical(session, widget.bridge)) return;
            params.onPlatformViewCreated(id);
            unawaited(session.attach(id, widget.fit.name));
          });
          unawaited(
            view.create().catchError((Object _) {
              if (mounted && identical(session, widget.bridge)) {
                session.surfaceFailed();
              }
            }),
          );
          return view;
        },
      ),
    );
  }
}
