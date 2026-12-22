import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/countdown.dart';
import '../activities/activity_labels.dart';
import '../activities/activity_models.dart';
import 'learning_repository.dart';

/// Change across two rounds: each option's share in the first vote and in the second. The key is marked only when [showCorrect].
class RoundsChart extends StatelessWidget {
  const RoundsChart({super.key, required this.options, required this.first, required this.second, required this.showCorrect});

  final List<ActivityOption> options;
  final VoteRound first;
  final VoteRound second;
  final bool showCorrect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Wrap(
      key: const ValueKey('rounds-chart'),
      spacing: 20,
      runSpacing: 4,
      children: [
        Text(l10n.learnRoundsHeader),
        for (var i = 0; i < options.length; i++)
          Text(
            '${optionLetter(i)}${showCorrect && options[i].isCorrect == true ? ' ✓' : ''} '
            '${first.percentOf(options[i].id)}% → ${second.percentOf(options[i].id)}%',
            key: ValueKey('rounds-option-$i'),
            style: showCorrect && options[i].isCorrect == true ? TextStyle(color: context.appColors.success) : null,
          ),
      ],
    );
  }
}

/// The projector between the two votes: no distribution on screen (it would pull everyone to the biggest bar).
class ProjectorRoundWait extends StatelessWidget {
  const ProjectorRoundWait({
    super.key,
    required this.discussionEndsAt,
    required this.offsetMs,
    required this.discussing,
    required this.onDone,
  });

  final int discussionEndsAt;
  final int offsetMs;
  final bool discussing;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return Center(
      key: ValueKey(discussing ? 'projector-discussion' : 'projector-revote'),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(discussing ? l10n.learnDiscussTitle : l10n.learnRevoteOpen, style: theme.textTheme.headlineMedium),
            if (discussing) ...[
              const SizedBox(height: 16),
              Countdown(
                key: ValueKey('projector-discuss-$discussionEndsAt'),
                endsAt: discussionEndsAt,
                offsetMs: offsetMs,
                style: theme.textTheme.displayLarge,
                onDone: onDone,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Under the projector's bars once the key is shown: how the class moved between the votes. Nothing for a question
/// that was voted once (or has no breakdown).
class ProjectorRounds extends ConsumerStatefulWidget {
  const ProjectorRounds({super.key, required this.activityId, required this.options});

  final String activityId;
  final List<ActivityOption> options;

  @override
  ConsumerState<ProjectorRounds> createState() => _ProjectorRoundsState();
}

class _ProjectorRoundsState extends ConsumerState<ProjectorRounds> {
  LearningReport? _report;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(learningRepositoryProvider).report(widget.activityId);
      if (mounted) setState(() => _report = r);
    } on Object {
      // The bars above are the result; this line is extra.
    }
  }

  @override
  Widget build(BuildContext context) {
    final first = _report?.first;
    final second = _report?.second;
    if (first == null || second == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: DefaultTextStyle.merge(
        style: Theme.of(context).textTheme.titleLarge,
        child: RoundsChart(options: widget.options, first: first, second: second, showCorrect: true),
      ),
    );
  }
}
