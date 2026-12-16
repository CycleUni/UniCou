import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/realtime/live_controller.dart';
import '../../core/realtime/live_socket.dart' show LiveEnvelope;
import 'projector_cursor.dart';
import 'projector_page.dart';

/// The projector as the phone remote drives it (SDD §22.51.1): it starts on the route's activity, follows the
/// remote to another activity or item, and reports its own steps (keys, clicker) so the remote stays in step.
/// One [ProjectorPage] throughout, so full screen and the awake screen survive a change of question.
class ProjectorStage extends ConsumerStatefulWidget {
  const ProjectorStage({super.key, required this.courseId, required this.activityId, this.initialItem = 0});
  final String courseId;
  final String activityId;
  final int initialItem;

  @override
  ConsumerState<ProjectorStage> createState() => _ProjectorStageState();
}

class _ProjectorStageState extends ConsumerState<ProjectorStage> {
  late String _aid = widget.activityId;
  late int _item = widget.initialItem;

  /// The remote brought us here: a question nobody has opened yet stays covered.
  bool _byRemote = false;
  StreamSubscription<LiveEnvelope>? _events;

  /// Own writes still on the way: their echoes (and anything between them) are older than the screen.
  int _sending = 0;

  /// The last write failed: after a reconnect the screen wins over the stored cursor.
  bool _unsent = false;
  bool _announced = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _events = ref.read(liveProvider(widget.courseId).notifier).events.listen(_onEvent);
      _send();
    });
  }

  @override
  void dispose() {
    unawaited(_events?.cancel());
    super.dispose();
  }

  void _onEvent(LiveEnvelope e) {
    if (e.type == projectorCursorEvent) {
      if (_sending == 0) _follow(ProjectorCursor.fromJson(e.data));
    } else if (e.type == 'snapshot' && _announced) {
      // Reconnected: catch up with what the remote did meanwhile.
      _unsent ? _send() : unawaited(_catchUp());
    }
  }

  void _follow(ProjectorCursor c) {
    final aid = c.activityId;
    if (!mounted || aid == null || (aid == _aid && c.item == _item)) return;
    setState(() {
      if (aid != _aid) _byRemote = true;
      _aid = aid;
      _item = c.item;
    });
  }

  Future<void> _send() async {
    _sending++;
    try {
      await ref.read(projectorRepositoryProvider).move(widget.courseId, _aid, _item);
      _unsent = false;
      _announced = true;
    } on Object {
      // The projector works without the remote.
      _unsent = true;
    } finally {
      _sending--;
    }
  }

  Future<void> _catchUp() async {
    try {
      final c = await ref.read(projectorRepositoryProvider).get(widget.courseId);
      if (mounted && _sending == 0) _follow(c);
    } on Object {
      // The next command or reconnect catches up.
    }
  }

  @override
  Widget build(BuildContext context) => ProjectorPage(
    courseId: widget.courseId,
    activityId: _aid,
    initialItem: _item,
    holdUntilOpen: _byRemote,
    onItemChanged: (i) {
      _item = i;
      unawaited(_send());
    },
  );
}
