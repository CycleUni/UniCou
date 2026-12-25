/// One field an AI tool changed. A side that is not known is absent, which is not the same as empty.
class AiFieldChange {
  const AiFieldChange(this.field, {this.before, this.after, this.hasBefore = true, this.hasAfter = true});

  factory AiFieldChange.fromJson(Map<String, dynamic> j) => AiFieldChange(
    j['field'] as String? ?? '',
    before: j['before'],
    after: j['after'],
    hasBefore: j.containsKey('before'),
    hasAfter: j.containsKey('after'),
  );

  final String field;
  final Object? before;
  final Object? after;
  final bool hasBefore;
  final bool hasAfter;
}

/// Something a person's AI tool added, edited or deleted (`GET /ai-changes`, docs/11-mcp-server.md §8). Kept for 30 days.
class AiChange {
  const AiChange({
    required this.id,
    required this.target,
    this.targetId,
    this.parentId,
    required this.action,
    this.title = '',
    this.byId = '',
    this.byName = '',
    this.fields = const [],
    this.canUndo = false,
    this.undone = false,
    required this.createdAt,
    this.dismissed = false,
  });

  factory AiChange.fromJson(Map<String, dynamic> j) {
    final by = j['by'];
    return AiChange(
      id: j['id'] as String,
      target: j['target'] as String? ?? '',
      targetId: j['target_id'] as String?,
      parentId: j['parent_id'] as String?,
      action: j['action'] as String? ?? 'edit',
      title: j['title'] as String? ?? '',
      byId: by is Map ? by['id'] as String? ?? '' : '',
      byName: by is Map ? by['display_name'] as String? ?? '' : '',
      fields: [
        for (final f in (j['fields'] as List<dynamic>? ?? const []))
          if (f is Map) AiFieldChange.fromJson(Map<String, dynamic>.from(f)),
      ],
      canUndo: j['can_undo'] == true,
      undone: j['undone_at'] != null,
      createdAt: (j['created_at'] as num?)?.toInt() ?? 0,
      dismissed: j['dismissed'] == true,
    );
  }

  final String id;

  /// What kind of thing it is (`MCP_TARGETS` of the API); which page shows it is in ai_change_pages.dart.
  final String target;

  /// The thing's own id, except for a row inside another (an attendance record, a homework grade): there it is the person's.
  final String? targetId;

  /// What [targetId] is a row of, when it is a person's: the attendance sheet or the assignment.
  final String? parentId;

  /// `create` / `edit` / `delete`.
  final String action;
  final String title;
  final String byId;
  final String byName;
  final List<AiFieldChange> fields;
  final bool canUndo;
  final bool undone;
  final int createdAt;

  /// The notice it was in has been closed.
  final bool dismissed;

  AiChange copyWith({bool? undone, bool? dismissed}) => AiChange(
    id: id,
    target: target,
    targetId: targetId,
    parentId: parentId,
    action: action,
    title: title,
    byId: byId,
    byName: byName,
    fields: fields,
    canUndo: canUndo && !(undone ?? this.undone),
    undone: undone ?? this.undone,
    createdAt: createdAt,
    dismissed: dismissed ?? this.dismissed,
  );
}
