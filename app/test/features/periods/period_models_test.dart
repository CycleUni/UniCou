import 'package:flutter_test/flutter_test.dart';
import 'package:unicou_app/features/courses/course_models.dart';
import 'package:unicou_app/features/courses/course_periods_card.dart';
import 'package:unicou_app/features/periods/period_models.dart';
import 'package:unicou_app/features/periods/period_table_editor.dart';
import 'package:unicou_app/l10n/gen/app_localizations_zh.dart';

ClassPeriod p(String label, String start, String end) => ClassPeriod(label: label, startTime: start, endTime: end);

void main() {
  group('validatePeriods (same rules as the backend)', () {
    List<ClassPeriod> table() => [p('1', '08:10', '09:00'), p('2', '09:00', '10:00')];

    test('a valid table (touching periods are fine)', () {
      expect(validatePeriods(table(), max: 20, labelMax: 8), isEmpty);
    });

    test('at least one, at most the maximum', () {
      expect(validatePeriods([], max: 20, labelMax: 8), {'periods': 'periods.validation.required'});
      expect(validatePeriods(table(), max: 1, labelMax: 8), {'periods': 'periods.validation.tooMany'});
    });

    test('labels: required, length, unique after trimming', () {
      expect(validatePeriods([p(' ', '08:00', '09:00')], max: 20, labelMax: 8), {'periods.0.label': 'periods.validation.labelRequired'});
      expect(validatePeriods([p('123456789', '08:00', '09:00')], max: 20, labelMax: 8), {
        'periods.0.label': 'periods.validation.labelTooLong',
      });
      expect(validatePeriods([p('A', '08:00', '09:00'), p('A ', '09:00', '10:00')], max: 20, labelMax: 8), {
        'periods.1.label': 'periods.validation.labelDuplicate',
      });
    });

    test('end after start; in order without overlap', () {
      expect(validatePeriods([p('1', '09:00', '09:00')], max: 20, labelMax: 8), {
        'periods.0.end_time': 'periods.validation.endBeforeStart',
      });
      expect(validatePeriods([p('1', '08:00', '09:00'), p('2', '08:30', '10:00')], max: 20, labelMax: 8), {
        'periods.1': 'periods.validation.overlap',
      });
    });
  });

  test('period names: short labels read "period N", longer ones as written', () {
    final l = AppLocalizationsZh();
    expect(periodName(l, '3'), '第3節');
    expect(periodName(l, 'A'), '第A節');
    expect(periodName(l, '午休'), '午休');
    expect(periodRangeName(l, '3', '4'), '第3–4節');
    expect(periodRangeName(l, '3', '3'), '第3節');
    expect(periodRangeName(l, 'D', '午休'), 'D–午休');
  });

  test('tables from JSON: source, fallback to the built-in table, current period', () {
    final t = PeriodTable.fromJson({
      'periods': [
        {'label': 'A', 'start_time': '08:00', 'end_time': '09:00'},
      ],
      'source': 'school',
    });
    expect(t.source, PeriodSource.school);
    expect(t.indexAt(8 * 60 + 30), 0);
    expect(t.indexAt(9 * 60), -1);
    expect(PeriodTable.fromJson(null).length, 14);
    expect(PeriodTable.fromJson({'periods': <Object>[], 'source': 'default'}).source, PeriodSource.builtin);
  });

  test('next label when adding a period', () {
    expect(nextPeriodLabel('9'), '10');
    expect(nextPeriodLabel('C'), 'D');
    expect(nextPeriodLabel('午休'), '');
  });

  test('fitting meetings to a shorter table: beyond it removed, ending beyond it trimmed', () {
    const meetings = [
      CourseMeeting(weekday: 1, periodFrom: 0, periodTo: 1),
      CourseMeeting(weekday: 2, periodFrom: 3, periodTo: 5, location: 'R1'),
      CourseMeeting(weekday: 3, periodFrom: 6, periodTo: 7),
    ];
    expect(fitMeetings(meetings, 8), isNull);
    final fitted = fitMeetings(meetings, 5)!;
    expect(
      [for (final m in fitted) m.toJson()],
      [
        {'weekday': 1, 'period_from': 0, 'period_to': 1, 'location': null},
        {'weekday': 2, 'period_from': 3, 'period_to': 4, 'location': 'R1'},
      ],
    );
  });
}
