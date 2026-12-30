import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/layout/selection_gate.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../ai_changes/ai_change_pages.dart';
import '../ai_changes/ai_changes_notice.dart';
import '../ai_changes/ai_changes_repository.dart';
import '../courses/course_models.dart';
import '../courses/courses_repository.dart' show coursesProvider;
import '../study/study_page.dart';
import 'question_sets_section.dart';

enum QuestionsSection {
  review,
  sets;

  static QuestionsSection? byName(String? name) => values.where((s) => s.name == name).firstOrNull;
}

/// `/questions` (SDD §22.74): the review of missed questions and the person's own question sets. Each section asks the
/// API for its data only once it is shown; the address (`?tab=`) says which one that is.
class QuestionsPage extends ConsumerStatefulWidget {
  const QuestionsPage({super.key, this.section});

  /// From the address; null = the one shown last, or at first the one that suits the person.
  final QuestionsSection? section;

  @override
  ConsumerState<QuestionsPage> createState() => _QuestionsPageState();
}

class _QuestionsPageState extends ConsumerState<QuestionsPage> {
  late QuestionsSection _current = widget.section ?? _first();
  final _opened = <QuestionsSection>{};

  /// Students start with their review; people who only teach have none. Decided from what is already known.
  QuestionsSection _first() {
    final me = ref.read(authStateProvider);
    if (me is! SignedIn || me.role == GlobalRole.student) return QuestionsSection.review;
    final courses = ref.read(coursesProvider.exists) ? ref.read(coursesProvider).value : null;
    return (courses ?? const []).any((c) => !c.role.isStaff) ? QuestionsSection.review : QuestionsSection.sets;
  }

  @override
  void didUpdateWidget(QuestionsPage old) {
    super.didUpdateWidget(old);
    _current = widget.section ?? _current;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    _opened.add(_current);
    return UPage(
      title: Text(l10n.navQuestions),
      body: URefreshAlso(
        onRefresh: () => unawaited(ref.read(aiChangesProvider(null).notifier).refresh()),
        child: Column(
          children: [
            // At the left edge of what stands under it, as wide as its labels: never across a wide page.
            PageInsets(
              width: PageWidth.columns,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              builder: (context, padding) => Padding(
                padding: padding,
                child: Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: USegmented<QuestionsSection>(
                    key: const ValueKey('questions-sections'),
                    showIcons: false,
                    selected: _current,
                    onChanged: (s) => context.go(s == QuestionsSection.review ? Routes.questionsReview : Routes.questionSets),
                    segments: [
                      USegment(value: QuestionsSection.review, label: l10n.questionsReview, key: const ValueKey('questions-review')),
                      USegment(value: QuestionsSection.sets, label: l10n.questionsMine, key: const ValueKey('questions-sets')),
                    ],
                  ),
                ),
              ),
            ),
            Expanded(
              child: AiChangesNotice(
                courseId: null,
                pages: {_current == QuestionsSection.review ? AiChangePage.study : AiChangePage.questionSets},
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    for (final s in QuestionsSection.values)
                      if (_opened.contains(s))
                        Offstage(
                          key: ValueKey(s),
                          offstage: s != _current,
                          child: SelectionGate(
                            enabled: s == _current,
                            offstage: s != _current,
                            child: TickerMode(
                              enabled: s == _current,
                              child: s == QuestionsSection.review ? const ReviewSection() : const QuestionSetsSection(),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
