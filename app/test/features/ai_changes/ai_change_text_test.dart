import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/ai_changes/ai_change.dart';
import 'package:unicou_app/features/ai_changes/ai_change_pages.dart';
import 'package:unicou_app/features/ai_changes/ai_change_text.dart';
import 'package:unicou_app/features/periods/period_models.dart';
import 'package:unicou_app/l10n/gen/app_localizations_en.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';

import '../../helpers/ai_changes_fixtures.dart';

void main() {
  final zh = AppLocalizationsZh();
  AiChange change(List<Map<String, dynamic>> fields, {String target = 'timetable', String action = 'edit'}) =>
      AiChange.fromJson(aiChangeJson('x', target: target, action: action, fields: fields));

  test('every kind of change belongs to a page: one of the person\'s own or one tab of a course', () {
    // `periods` is both: the person's own table and a course's.
    for (final t in mcpTargets) {
      final own = AiChangePage.own.where((p) => p.targets.contains(t)), course = AiChangePage.course.where((p) => p.targets.contains(t));
      expect((own.length + course.length, t), (t == 'periods' ? 2 : 1, t));
      expect(AiChangePage.own.where((p) => p.shows(t)), hasLength(1));
      expect(AiChangePage.course.where((p) => p.shows(t)), hasLength(1));
      expect(zh.aiTargetOther, isNot(aiTargetLabel(zh, t)));
    }
    expect({...AiChangePage.own, ...AiChangePage.course}, AiChangePage.values.toSet());
    expect(AiChangePage.profile.shows('something_new'), isTrue);
    expect(AiChangePage.settings.shows('something_new'), isTrue);
    // Staff: every tab that shows something; the phone's hub speaks for the tabs behind it.
    for (final p in AiChangePage.course) {
      expect(aiPagesOfCourseTab(p.name, staff: true), {p});
    }
    expect(aiPagesOfCourseTab('hub', staff: true), {AiChangePage.roster, AiChangePage.stats});
    expect(aiPagesOfCourseTab('live', staff: false), isEmpty);
  });

  test('days, periods, times and words read as people say them', () {
    final c = change([
      {'field': 'weekday', 'before': 1, 'after': 3},
      {'field': 'period_from', 'before': 0, 'after': 2},
      {'field': 'location', 'before': null, 'after': 'A101'},
      {'field': 'brand_new', 'before': true, 'after': false},
    ]);
    expect(aiChangeLines(zh, c, periods: PeriodTable.builtin), ['星期：週一 → 週三', '開始節次：第1節 → 第3節', '教室：（空白） → A101', '內容：是 → 否']);
    // A course's table is not known here: only counted.
    expect(aiChangeLines(zh, c)[1], '開始節次：第 1 個節次 → 第 3 個節次');
    final due = DateTime.utc(2026, 12, 24, 1, 5).millisecondsSinceEpoch;
    expect(
      aiChangeLines(
        zh,
        change([
          {'field': 'status', 'before': 'draft', 'after': 'published'},
          {'field': 'due_at', 'after': due},
          {'field': 'score', 'before': 7.5, 'after': 8.0},
        ], target: 'assignment'),
      ),
      ['狀態：草稿 → 繳交中', '截止時間：2026-12-24 09:05', '分數：7.5 → 8'],
    );
  });

  test('a list of students is told student by student', () {
    Map<String, dynamic> group(String name, List<String> members) => {
      'id': name,
      'name': name,
      'members': [
        for (final m in members) {'user_id': m, 'display_name': m},
      ],
    };
    final moved = change([
      {
        'field': 'groups',
        'before': [
          group('1', ['Amy', 'Ben']),
          group('2', ['Cat']),
        ],
        'after': [
          group('1', ['Amy']),
          group('2', ['Cat', 'Ben']),
          group('3', ['Dan']),
        ],
      },
    ], target: 'group');
    expect(aiChangeLines(zh, moved), ['Ben：1 → 2', 'Dan：（空白） → 3']);
    final corrected = change(
      [
        {'field': 'op', 'after': 'full_credit'},
        {
          'field': 'changes',
          'after': [
            for (var i = 0; i < 25; i++) {'display_name': 'S$i', 'total_before': 7, 'total_after': 9.5},
          ],
        },
      ],
      target: 'grade',
      action: 'create',
    );
    final lines = aiChangeLines(zh, corrected);
    expect(lines.take(2), ['更正方式：整題給滿分', 'S0：7 → 9.5']);
    expect(lines.last, '還有 5 位');
    expect(
      aiChangeLines(
        zh,
        change([
          {
            'field': 'weights',
            'before': {'exam': 100},
            'after': {'exam': 60, 'homework': 40},
          },
          {
            'field': 'frozen',
            'before': null,
            'after': {'student_count': 3},
          },
        ], target: 'grade_scheme'),
      ),
      ['配分比重：考試 100% → 考試 60%、作業 40%', '名單凍結：（空白） → 是'],
    );
  });

  test('what happened in class is told apart, and whom it reached', () {
    List<String> live(List<Map<String, dynamic>> fields) => aiChangeLines(zh, change(fields, target: 'live'));
    expect(
      live([
        {'field': 'open', 'after': false},
        {'field': 'did', 'after': 'feedback'},
      ]),
      ['開放：否', '動作：課堂回饋'],
    );
    const words = [
      ...['class_end', 'feedback', 'feedback_reset', 'pulse', 'pulse_end', 'qa', 'qa_clear', 'qa_question', 'draw', 'discuss', 'revote'],
      'follow_up',
    ];
    final said = {
      for (final w in words)
        live([
          {'field': 'did', 'after': w},
        ]).single,
    };
    expect(said, hasLength(words.length));
    expect(said.where((s) => s.contains('…') || s.contains('已變更')), isEmpty);
    expect(
      live([
        {'field': 'extra_sec', 'after': 600},
        {
          'field': 'students',
          'after': [for (var i = 0; i < 22; i++) 'S$i'],
        },
      ]),
      ['延長時間（秒）：600', startsWith('學生：S0、S1、'), '還有 2 位'],
    );
  });

  test('every field the API writes down has a name of its own', () {
    // As in api/src/mcp/rules: what is not named here would read as "Content".
    const fields = [
      ...['absence_rate', 'allow_revise', 'anonymous', 'answer_mode', 'answered', 'archived_at', 'auto_open', 'care_sent_at', 'changes'],
      ...['code_required', 'date_mode', 'decision', 'department', 'exam', 'extra_sec', 'graded_by_hand', 'hidden', 'images_expire_at'],
      ...['key_after', 'key_before', 'makeup_ends_at', 'makeup_starts_at', 'multiplier_pct', 'op', 'peer', 'point', 'prompt', 'radius_m'],
      ...['record_late', 'region', 'requested', 'results', 'revealed', 'run_no', 'scope', 'scores_released', 'show_names', 'show_on_home'],
      ...[
        'did',
        'step',
        'student_history_enabled',
        'student_no_state',
        'student_no_taken',
        'students',
        'user',
        'username',
        'visible_to_students',
        'weights',
      ],
    ];
    for (final f in fields) {
      expect(aiFieldLabel(zh, f), isNot(zh.aiFieldOther), reason: f);
    }
  });

  test('odd shapes never break the list; a long text is cut between characters', () {
    for (final v in <Object?>[
      null,
      '',
      <Object>[],
      <Object?>[null, 1],
      ['a', 'b'],
      {'a': 1},
      -4,
      1e20,
      '2026-13-45T99:99',
      '😀' * 200,
    ]) {
      for (final f in ['weekday', 'period_from', 'status', 'role', 'x', '']) {
        for (final t in ['activity', 'attendance', 'x']) {
          final text = aiValue(AppLocalizationsEn(), t, f, v, periods: PeriodTable.builtin);
          expect(text, isNotEmpty);
          expect(text.runes.length, lessThan(90));
        }
      }
    }
    // Two values that read the same still say that something changed.
    expect(
      aiChangeLines(
        zh,
        change([
          {
            'field': 'items',
            'before': [1, 2],
            'after': [1, 3],
          },
        ]),
      ),
      ['題目：已變更'],
    );
  });

  test('a new thing lists what it holds; an undo says only what is known from before', () {
    final made = change([
      {'field': 'title', 'after': '線性代數'},
      {'field': 'teacher', 'after': null},
      {'field': 'location', 'after': 'A101'},
    ], action: 'create');
    expect(aiChangeLines(zh, made), ['教室：A101']);
    expect(aiUndoLines(zh, made), isEmpty);
    expect(
      aiUndoLines(
        zh,
        change([
          {'field': 'title', 'before': '微積分', 'after': '線性代數'},
          {'field': 'teacher', 'after': '林老師'},
        ]),
      ),
      ['名稱：微積分'],
    );
  });

  test('ids are left out, words without a translation are not shown raw, and people and schools go by their name', () {
    expect(
      aiChangeLines(
        zh,
        change(
          [
            {'field': 'user_id', 'after': '01a28be0-9b75-732d-9801-a7347ec47f65'},
            {
              'field': 'activity_ids',
              'after': <Object>['x'],
            },
            {'field': 'status', 'after': 'brand_new_state'},
            {
              'field': 'settings',
              'after': {'a': 1},
            },
            {'field': 'note', 'after': '補交'},
          ],
          target: 'member',
          action: 'create',
        ),
      ),
      ['備註：補交'],
    );
    final edit = change([
      {'field': 'status', 'before': 'one', 'after': 'two'},
      {
        'field': 'school',
        'before': null,
        'after': {'id': 's', 'name': '示範大學'},
      },
      {
        'field': 'weekdays',
        'before': [1],
        'after': [1, 3],
      },
      {
        'field': 'settings',
        'before': {'a': 1},
        'after': {'a': 2},
      },
    ], target: 'profile');
    expect(aiChangeLines(zh, edit), ['狀態：已變更', '學校：（空白） → 示範大學', '上課日：週一 → 週一、週三', '設定：已變更']);
    expect(aiUndoLines(zh, edit), ['狀態', '學校：（空白）', '上課日：週一', '設定']);
  });
}
