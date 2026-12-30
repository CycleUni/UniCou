import '../../l10n/gen/app_localizations.dart';
import '../activities/activity_labels.dart' show actStatusLabel;
import '../alerts/alert_settings_dialog.dart' show alertRuleLabel;
import '../assignments/assignment_labels.dart' show hwStatusLabel;
import '../attendance/attendance_labels.dart' show attModeLabel, attStatusLabel, dateTime, weekdayLabel;
import '../periods/period_models.dart';
import 'ai_change.dart';

String aiActionLabel(AppLocalizations l, String action) => switch (action) {
  'create' => l.aiActionCreate,
  'delete' => l.aiActionDelete,
  _ => l.aiActionEdit,
};

String aiTargetLabel(AppLocalizations l, String target) => switch (target) {
  'timetable' => l.aiTargetTimetable,
  'profile' => l.aiTargetProfile,
  'notifications' => l.aiTargetNotifications,
  'periods' => l.aiTargetPeriods,
  'friend' => l.aiTargetFriend,
  'block' => l.aiTargetBlock,
  'calendar' => l.aiTargetCalendar,
  'question_set' => l.aiTargetQuestionSet,
  'review' => l.aiTargetReview,
  'study_plan' => l.aiTargetStudyPlan,
  'submission' => l.aiTargetSubmission,
  'membership' => l.aiTargetMembership,
  'announcement' => l.aiTargetAnnouncement,
  'discussion' => l.aiTargetDiscussion,
  'message' => l.aiTargetMessage,
  'course' => l.aiTargetCourse,
  'folder' => l.aiTargetFolder,
  'activity' => l.aiTargetActivity,
  'assignment' => l.aiTargetAssignment,
  'group' => l.aiTargetGroup,
  'member' => l.aiTargetMember,
  'staff' => l.aiTargetStaff,
  'roster' => l.aiTargetRoster,
  'live' => l.aiTargetLive,
  'attendance' => l.aiTargetAttendance,
  'schedule' => l.aiTargetSchedule,
  'grade' => l.aiTargetGrade,
  'grade_scheme' => l.aiTargetGradeScheme,
  'alert' => l.aiTargetAlert,
  _ => target.startsWith('admin_') ? l.aiTargetAdmin : l.aiTargetOther,
};

/// What to call the changed thing: its title, else its kind.
String aiChangeName(AppLocalizations l, AiChange c) {
  final title = c.title.trim();
  return title.isEmpty ? aiTargetLabel(l, c.target) : _short(title, 60);
}

String aiFieldLabel(AppLocalizations l, String field) => switch (field) {
  'title' || 'name' || 'display_name' => l.aiFieldTitle,
  'body' || 'text' || 'message' || 'content' => l.aiFieldBody,
  'description' || 'instructions' => l.aiFieldDescription,
  'weekday' => l.aiFieldWeekday,
  'period_from' => l.aiFieldPeriodFrom,
  'period_to' => l.aiFieldPeriodTo,
  'location' => l.aiFieldLocation,
  'teacher' => l.aiFieldTeacher,
  'kind' || 'type' || 'mode' => l.aiFieldKind,
  'status' || 'stored_status' => l.aiFieldStatus,
  'due_at' => l.aiFieldDue,
  'opens_at' || 'open_at' || 'scheduled_open_at' || 'starts_at' => l.aiFieldOpens,
  'closes_at' || 'close_at' || 'scheduled_close_at' || 'ends_at' => l.aiFieldCloses,
  'exam_at' || 'at' => l.aiFieldExamAt,
  'score' || 'total_score' => l.aiFieldScore,
  'max_score' || 'points' => l.aiFieldMaxScore,
  'weight' => l.aiFieldWeight,
  'comment' || 'feedback' => l.aiFieldComment,
  'leave_type' => l.aiFieldLeaveType,
  'folder' => l.aiFieldFolder,
  'group' || 'groups' => l.aiFieldGroup,
  'members' => l.aiFieldMembers,
  'student_no' || 'default_student_no' => l.aiFieldStudentNo,
  'role' || 'course_role' => l.aiFieldRole,
  'semester' => l.aiFieldSemester,
  'periods' => l.aiFieldPeriods,
  'meetings' => l.aiFieldMeetings,
  'items' || 'questions' || 'prompt' || 'point' => l.aiFieldItems,
  'tags' => l.aiFieldTags,
  'results' => l.aiTargetActivity,
  'visible_to_students' || 'visible' => l.aiFieldVisible,
  'pinned' => l.aiFieldPinned,
  'released' || 'grades_released' || 'scores_released' => l.aiFieldReleased,
  'duration_sec' || 'duration_min' => l.aiFieldDuration,
  'enabled' => l.aiFieldEnabled,
  'locale' => l.aiFieldLanguage,
  'activity_title' => l.aiTargetActivity,
  'assignment_title' => l.aiTargetAssignment,
  'attendance' => l.aiTargetAttendance,
  'start_date' => l.aiFieldStart,
  'end_date' => l.aiFieldEnd,
  'order' || 'sort' => l.aiFieldOrder,
  'invites' => l.aiFieldInvites,
  'join_code' => l.aiFieldJoinCode,
  'join_code_enabled' => l.aiFieldJoinCodeOn,
  'frozen' => l.aiFieldFrozen,
  'item_no' => l.aiFieldItemNo,
  'reason' || 'reject_reason' => l.aiFieldReason,
  'note' => l.aiFieldNote,
  'weights' => l.aiFieldWeights,
  'rule' => l.aiFieldRule,
  'shared' => l.aiFieldShared,
  'progress' => l.aiFieldProgress,
  'school' => l.aiFieldSchool,
  'item_count' => l.aiFieldItemCount,
  'push_enabled' => l.aiFieldPush,
  'notify_prefs' => l.aiFieldNotifyPrefs,
  'timetable_visibility' => l.aiFieldTimetableVisible,
  'friend_requests_open' => l.aiFieldFriendRequests,
  'open' => l.aiFieldOpen,
  'replies_open' => l.aiFieldReplies,
  'hour' => l.aiFieldHour,
  'is_banned' => l.aiFieldBanned,
  'is_active' => l.aiFieldEnabled,
  'archived' || 'archived_at' => l.aiFieldArchived,
  'notice' => l.aiFieldNotice,
  'on_time_min' => l.aiFieldOnTime,
  'late_min' => l.aiFieldLate,
  'weekdays' => l.aiFieldWeekdays,
  'time_of_day' => l.aiFieldTimeOfDay,
  'settings' => l.aiFieldSettings,
  'auditing' => l.aiFieldAuditing,
  'allow_revision' => l.aiFieldRevision,
  'until' => l.aiFieldUntil,
  'allow_revise' => l.actAllowRevise,
  'anonymous' => l.actAnonymous,
  'answer_mode' => l.aiFieldAnswerMode,
  'answered' => l.aiFieldAnswered,
  'auto_open' => l.aiFieldAutoOpen,
  'care_sent_at' => l.aiFieldCareSent,
  'changes' || 'students' => l.aiFieldStudents,
  'code_required' => l.attCodeRequired,
  'consecutive_absence' || 'absence_rate' || 'answer_rate' || 'grade' || 'overdue_homework' => alertRuleLabel(l, field),
  'date_mode' => l.courseDateMode,
  'decision' => l.aiFieldDecision,
  'department' => l.alertDepartment,
  'did' => l.aiFieldDid,
  'exam' => l.aiFieldExamSettings,
  'extra_sec' => l.aiFieldExtraTime,
  'graded_by_hand' => l.aiFieldByHand,
  'hidden' => l.aiFieldHidden,
  'images_expire_at' => l.aiFieldImagesUntil,
  'key_after' => l.aiFieldKeyAfter,
  'key_before' => l.aiFieldKeyBefore,
  'makeup_ends_at' => l.aiFieldMakeupEnd,
  'makeup_starts_at' => l.aiFieldMakeupStart,
  'multiplier_pct' => l.aiFieldTimePercent,
  'op' => l.aiFieldCorrection,
  'peer' => l.aiFieldPeer,
  'radius_m' => l.aiFieldRadius,
  'record_late' => l.aiFieldRecordLate,
  'region' || 'term_region' => l.aiFieldRegion,
  'requested' => l.aiFieldDrawn,
  'revealed' => l.aiFieldRevealed,
  'run_no' => l.aiFieldRun,
  'scope' => l.aiFieldDrawScope,
  'show_names' => l.aiFieldShowNames,
  'show_on_home' => l.aiFieldOnHome,
  'step' => l.aiFieldReviewStep,
  'student_history_enabled' => l.courseHistoryEnabled,
  'student_no_state' => l.aiFieldNumberState,
  'student_no_taken' => l.aiFieldNumberTaken,
  'user' => l.aiFieldUser,
  'username' => l.aiFieldUsername,
  _ => l.aiFieldOther,
};

/// A value as people read it. [periods]: the table the period numbers of [target] count in, when it is known. Never throws: the
/// fields and their shapes are the API's to change.
String aiValue(AppLocalizations l, String target, String field, Object? v, {PeriodTable? periods}) {
  switch (v) {
    case null || '' || const <Object?>[]:
      return l.aiValueEmpty;
    case final List<dynamic> many when many.isEmpty:
      return l.aiValueEmpty;
    case final Map<dynamic, dynamic> weights when field == 'weights' && weights.isNotEmpty:
      return [for (final MapEntry(:key, :value) in weights.entries) '${_component(l, '$key')} $value%'].join(l.examMonitorDeviceListJoin);
    // Since when and by whom is on the roster itself.
    case Map<dynamic, dynamic>() when field == 'frozen':
      return l.aiValueYes;
    case final bool b:
      return b ? l.aiValueYes : l.aiValueNo;
    case final num n:
      if (field == 'weekday' && n >= 0 && n <= 6) return l.weekdayFull(weekdayLabel(l, n.toInt()));
      if (field == 'period_from' || field == 'period_to') {
        final table = periods?.periods ?? const <ClassPeriod>[];
        final i = n.toInt();
        return i >= 0 && i < table.length ? periodName(l, table[i].label) : l.aiFieldPeriodsValue(i + 1);
      }
      // Milliseconds since 1970, whatever the field is called.
      if (n > 100000000000 && n < 100000000000000) return dateTime(n.toInt());
      return n == n.roundToDouble() ? '${n.toInt()}' : '$n';
    case final String s:
      if (_isoTime.hasMatch(s)) {
        final t = DateTime.tryParse(s);
        if (t != null) return dateTime(t.millisecondsSinceEpoch);
      }
      // A word of the API's own that has no translation here is not shown as it is.
      return _word(l, target, field, s) ?? (_wordFields.contains(field) ? _unsaid : _short(s, 80));
    case final List<dynamic> days when field == 'weekdays' && days.every((d) => d is int && d >= 0 && d <= 6):
      return [for (final d in days) l.weekdayFull(weekdayLabel(l, d as int))].join(l.examMonitorDeviceListJoin);
    case final List<dynamic> many when many.length <= 5 && many.every((x) => x is String):
      return _short(many.join(l.examMonitorDeviceListJoin), 80);
    case final List<dynamic> many:
      return l.aiValueMany(many.length);
    // A person, school or notice: by its name.
    case {'name': final String name} ||
            {'display_name': final String name} ||
            {'title': final String name} ||
            {'message_zh': final String name}
        when name.trim().isNotEmpty:
      return _short(name, 80);
    default:
      return _unsaid;
  }
}

/// In place of a value that cannot be told in a few words.
const _unsaid = '…';

/// Fields whose text is one of the API's own words.
const _wordFields = {
  ...{'status', 'stored_status', 'kind', 'type', 'mode', 'role', 'course_role', 'rule', 'date_mode', 'decision', 'op', 'did'},
  ...{'timetable_visibility', 'region', 'term_region', 'scope', 'student_no_state', 'answer_mode'},
};

/// Ids and sizes: they tell a person nothing.
bool _internal(String field) => field == 'id' || field == 'bytes' || field == 'rev' || field.endsWith('_id') || field.endsWith('_ids');

final _isoTime = RegExp(r'^\d{4}-\d\d-\d\dT\d\d:\d\d');

/// The words of the API's own lists.
String? _word(AppLocalizations l, String target, String field, String v) => switch ((field, target)) {
  ('status', 'activity' || 'live') => actStatusLabel(l, v),
  ('status' || 'stored_status', 'assignment') => hwStatusLabel(l, v),
  ('status', 'attendance') when const {'on_time', 'late', 'leave', 'absent'}.contains(v) => attStatusLabel(l, v),
  ('mode', 'attendance' || 'schedule') => attModeLabel(l, v),
  ('kind', 'activity') => switch (v) {
    'question' => l.actKindQuestion,
    'set' => l.actKindSet,
    'exam' => l.examKind,
    'peer' => l.actKindPeer,
    _ => null,
  },
  ('rule', _) => alertRuleLabel(l, v),
  ('status', 'alert') => switch (v) {
    'open' => l.alertStatusOpen,
    'cared' => l.alertStatusCared,
    'resolved' => l.alertStatusResolved,
    _ => null,
  },
  ('decision', _) => switch (v) {
    'confirmed' => l.ewConfirm,
    'excluded' => l.ewExclude,
    _ => null,
  },
  ('did', _) => switch (v) {
    'class_end' => l.aiDidClassEnd,
    'feedback' => l.aiDidFeedback,
    'feedback_reset' => l.aiDidFeedbackReset,
    'pulse' => l.aiDidPulse,
    'pulse_end' => l.aiDidPulseEnd,
    'qa' => l.aiDidQa,
    'qa_clear' => l.aiDidQaClear,
    'qa_question' => l.aiDidQaQuestion,
    'draw' => l.aiDidDraw,
    'discuss' => l.aiDidDiscuss,
    'revote' => l.aiDidRevote,
    'follow_up' => l.aiDidFollowUp,
    _ => null,
  },
  ('op', _) => switch (v) {
    'set_key' => l.corrOpSetKey,
    'add_accepted' => l.corrOpAdd,
    'full_credit' => l.corrOpFullCredit,
    _ => null,
  },
  ('date_mode', _) => switch (v) {
    'term' => l.courseDateModeTerm,
    'range' => l.courseDateModeRange,
    'open' => l.courseDateModeOpen,
    _ => null,
  },
  ('answer_mode', _) => switch (v) {
    'group' => l.actGroupMode,
    'individual' => l.aiFieldIndividual,
    _ => null,
  },
  ('role' || 'course_role', _) => switch (v) {
    'owner' || 'teacher' => l.roleTeacher,
    'ta' => l.roleTa,
    'student' => l.roleStudent,
    _ => null,
  },
  _ => null,
};

String _component(AppLocalizations l, String key) => switch (key) {
  'attendance' => l.gradeCompAttendance,
  'answer_rate' => l.statsAnswerRate,
  'correct_rate' => l.statsCorrectRate,
  'exam' => l.gradeCompExam,
  'homework' => l.gradeCompHomework,
  'peer' => l.gradeCompPeer,
  _ => l.aiFieldOther,
};

/// Student by student, what a list in a change says of them: who went from which group to which, or whose total score changed.
/// Null when the field is no such list. At most [_peopleMax], then how many more.
List<String>? _people(AppLocalizations l, AiFieldChange f) {
  if (f.after case final List<dynamic> names when f.field == 'students' && names.isNotEmpty) {
    return [
      l.aiFieldOnly(l.aiFieldStudents, [for (final n in names.take(_peopleMax)) _short('$n', 40)].join(l.examMonitorDeviceListJoin)),
      if (names.length > _peopleMax) l.aiValueMore(names.length - _peopleMax),
    ];
  }
  final rows = <(String, String, String)>[];
  if (f.field == 'groups' && f.before is List && f.after is List) {
    final (before, after) = (_groupOf(f.before), _groupOf(f.after));
    for (final id in {...before.keys, ...after.keys}) {
      final (from, to) = (before[id], after[id]);
      if (from?.group == to?.group) continue;
      final none = l.aiValueEmpty;
      rows.add((_short((to ?? from)!.name, 40), from?.group ?? none, to?.group ?? none));
    }
    // Only a name or an empty group is different.
    if (rows.isEmpty) return null;
  } else if (f.field == 'changes' && f.after is List) {
    for (final c in f.after! as List) {
      if (c case {'display_name': final String name}) {
        rows.add((_short(name, 40), '${c['total_before'] ?? '—'}', '${c['total_after'] ?? '—'}'));
      }
    }
  } else {
    return null;
  }
  return [
    for (final (name, before, after) in rows.take(_peopleMax)) l.aiFieldChange(name, before, after),
    if (rows.length > _peopleMax) l.aiValueMore(rows.length - _peopleMax),
  ];
}

const _peopleMax = 20;

/// Of each student in a list of groups, their name and the name of their group.
Map<String, ({String name, String group})> _groupOf(Object? groups) => {
  for (final g in groups! as List)
    if (g case {'name': final String group, 'members': final List<dynamic> members})
      for (final m in members)
        if (m case {'user_id': final String id, 'display_name': final String name}) id: (name: name, group: group),
};

/// One line, cut at [max] characters (never inside one).
String _short(String s, int max) {
  final line = s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final runes = line.runes;
  return runes.length <= max ? line : '${String.fromCharCodes(runes.take(max)).trimRight()}…';
}

/// The lines of a change: what a new or deleted thing holds, and before → after of an edited one.
List<String> aiChangeLines(AppLocalizations l, AiChange c, {PeriodTable? periods}) {
  final lines = <String>[];
  for (final f in c.fields) {
    if (_internal(f.field)) continue;
    if (_people(l, f) case final people?) {
      lines.addAll(people);
      continue;
    }
    final name = aiFieldLabel(l, f.field);
    String text(Object? v) => aiValue(l, c.target, f.field, v, periods: periods);
    if (c.action == 'edit' && f.hasBefore && f.hasAfter) {
      final (before, after) = (text(f.before), text(f.after));
      lines.add(before == after ? l.aiFieldChanged(name) : l.aiFieldChange(name, before, after));
    } else {
      final v = c.action == 'delete' || !f.hasAfter ? f.before : f.after;
      // An empty field of a new thing says nothing; the title is its name already.
      if (c.action != 'edit' && (v == null || v == '' || (v == c.title && f.field == 'title'))) continue;
      final shown = text(v);
      if (shown == _unsaid && c.action != 'edit') continue;
      lines.add(shown == _unsaid ? l.aiFieldChanged(name) : l.aiFieldOnly(name, shown));
    }
  }
  return lines;
}

/// What taking [c] back brings: the values from before. Empty when that is not known.
List<String> aiUndoLines(AppLocalizations l, AiChange c, {PeriodTable? periods}) {
  if (c.action == 'create') return const [];
  final lines = <String>[];
  for (final f in c.fields) {
    if (!f.hasBefore || _internal(f.field)) continue;
    final value = aiValue(l, c.target, f.field, f.before, periods: periods);
    final name = aiFieldLabel(l, f.field);
    lines.add(value == _unsaid ? name : l.aiFieldOnly(name, value));
  }
  return lines;
}
