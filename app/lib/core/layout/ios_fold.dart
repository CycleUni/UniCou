import 'dart:async';
import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Where an iPhone or iPad folds (SDD §22.84). Flutter reports folds on Android only, so on iOS the runner tells what UIKit
/// reserves for the hinge (`FoldRegions` in ios/Runner/AppDelegate.swift), and this puts it into the [MediaQuery] as the
/// same kind of display feature: everything below (panes, dialogs, menus) follows it as on Android.
class IosFold extends StatefulWidget {
  const IosFold({super.key, required this.child});

  final Widget child;

  static const channelName = 'com.cycleuni.unicou/fold';
  static const _events = EventChannel(channelName);

  @override
  State<IosFold> createState() => _IosFoldState();
}

class _IosFoldState extends State<IosFold> {
  StreamSubscription<Object?>? _sub;
  Size _window = Size.zero;
  List<Rect> _folds = const [];

  @override
  void initState() {
    super.initState();
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return;
    // No answer (tests, an older system): there is no fold to follow.
    _sub = IosFold._events.receiveBroadcastStream().listen(_read, onError: (Object _) {});
  }

  void _read(Object? event) {
    if (event is! List || event.length < 2) return;
    final n = [for (final v in event) (v as num).toDouble()];
    setState(() {
      _window = Size(n[0], n[1]);
      _folds = [for (var i = 2; i + 3 < n.length; i += 4) Rect.fromLTRB(n[i], n[i + 1], n[i + 2], n[i + 3])];
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_sub == null) return widget.child;
    final mq = MediaQuery.of(context);
    // The two sides hear of a fold or a turn one after the other; a region of the old window says nothing about the new one.
    final fits = (mq.size.width - _window.width).abs() < 1 && (mq.size.height - _window.height).abs() < 1;
    final bounds = Offset.zero & mq.size;
    return MediaQuery(
      data: mq.copyWith(
        displayFeatures: [
          ...mq.displayFeatures,
          if (fits)
            for (final f in _folds)
              DisplayFeature(bounds: f.intersect(bounds), type: DisplayFeatureType.fold, state: DisplayFeatureState.postureHalfOpened),
        ],
      ),
      child: widget.child,
    );
  }
}
