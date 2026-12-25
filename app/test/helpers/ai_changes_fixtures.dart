/// One row of `GET /ai-changes`, as the API sends it.
Map<String, dynamic> aiChangeJson(
  String id, {
  String target = 'timetable',
  String? targetId,
  String? parentId,
  String action = 'edit',
  String title = '線性代數',
  String by = 'u1',
  String byName = '王老師',
  List<Map<String, dynamic>> fields = const [],
  bool canUndo = true,
  int? undoneAt,
  int createdAt = 1797600000000,
  bool dismissed = false,
}) => {
  'id': id,
  'target': target,
  'target_id': targetId,
  'parent_id': parentId,
  'action': action,
  'title': title,
  'by': {'id': by, 'display_name': byName},
  'fields': fields,
  'can_undo': canUndo,
  'undone_at': undoneAt,
  'created_at': createdAt,
  'dismissed': dismissed,
};

/// `MCP_TARGETS` of api/src/mcp/rules/types.ts.
const mcpTargets = [
  ...['timetable', 'profile', 'notifications', 'periods', 'friend', 'block', 'calendar', 'question_set', 'review', 'study_plan'],
  ...['submission', 'membership', 'announcement', 'discussion', 'message'],
  ...['course', 'folder', 'activity', 'assignment', 'group', 'member', 'staff', 'roster'],
  ...['live', 'attendance', 'schedule', 'grade', 'grade_scheme', 'alert'],
  ...['admin_user', 'admin_teacher', 'admin_course', 'admin_school', 'admin_report', 'admin_notice', 'admin_periods'],
];

/// A change of every kind, by somebody with a long name: every page has its notice.
Map<String, dynamic> aiChangesOfEveryKind(int now) => {
  'results': [
    for (final (i, t) in mcpTargets.indexed)
      aiChangeJson('ai-$t', target: t, targetId: 't$i', by: 'other', byName: 'Alexandra Montgomery-Fitzgerald', createdAt: now - i * 60000),
  ],
};
