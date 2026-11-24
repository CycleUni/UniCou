import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/widgets/async_view.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/empty_view.dart';
import 'groups_repository.dart';

String _memberLabel(GroupMember m) => m.seatNo == null ? m.displayName : '${m.seatNo} ${m.displayName}';

/// T-ROS-08～09 (staff): groups of the course — add, rename, set members, delete; random balanced groups
/// and disbanding everything. One group per student: adding someone moves them out of their old group.
class GroupsPage extends ConsumerStatefulWidget {
  const GroupsPage({super.key, required this.courseId});
  final String courseId;

  @override
  ConsumerState<GroupsPage> createState() => _GroupsPageState();
}

class _GroupsPageState extends ConsumerState<GroupsPage> {
  bool _busy = false;

  GroupsRepository get _repo => ref.read(groupsRepositoryProvider);

  Future<void> _run(Future<void> Function() action) async {
    setState(() => _busy = true);
    try {
      await action();
    } on Object catch (e) {
      if (mounted) {
        final l10n = AppLocalizations.of(context);
        final text = e is AppError && e.fields.isNotEmpty
            ? ErrorCodeMapper.field(l10n, e.fields.values.first)
            : ErrorCodeMapper.describe(context, e);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
      }
    } finally {
      ref.invalidate(groupsProvider(widget.courseId));
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askName(String title, {String initial = '', bool allowBlank = false}) => showDialog<String>(
    context: context,
    builder: (_) => _GroupNameDialog(title: title, initial: initial, allowBlank: allowBlank),
  );

  Future<void> _add() async {
    final l10n = AppLocalizations.of(context);
    final name = await _askName(l10n.groupAdd, allowBlank: true);
    if (name == null) return;
    await _run(() => _repo.create(widget.courseId, name: name));
  }

  Future<void> _rename(CourseGroup g) async {
    final l10n = AppLocalizations.of(context);
    final name = await _askName(l10n.rename, initial: g.name);
    if (name == null || name.isEmpty || name == g.name) return;
    await _run(() => _repo.rename(g.id, name));
  }

  Future<void> _delete(CourseGroup g) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(
      context,
      title: l10n.groupDelete,
      message: l10n.groupDeleteConfirm(g.name),
      confirmLabel: l10n.delete,
      destructive: true,
    )) {
      return;
    }
    await _run(() => _repo.delete(g.id));
  }

  Future<void> _editMembers(GroupsView view, CourseGroup g) async {
    final ids = await showDialog<List<String>>(
      context: context,
      builder: (_) => _MembersDialog(view: view, group: g),
    );
    if (ids == null) return;
    await _run(() => _repo.setMembers(g.id, ids));
  }

  Future<void> _auto(GroupsView view) async {
    final students = view.allStudents.length;
    final count = await showDialog<int>(
      context: context,
      builder: (_) => _AutoGroupDialog(students: students),
    );
    if (count == null) return;
    await _run(() => _repo.auto(widget.courseId, count));
  }

  Future<void> _disband() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(
      context,
      title: l10n.groupDisband,
      message: l10n.groupDisbandConfirm,
      confirmLabel: l10n.groupDisband,
      destructive: true,
    )) {
      return;
    }
    await _run(() => _repo.disbandAll(widget.courseId));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final groups = ref.watch(groupsProvider(widget.courseId));
    final view = groups.value;
    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.groupsTitle),
        actions: [
          if (view != null) ...[
            TextButton.icon(
              key: const ValueKey('auto-group'),
              onPressed: _busy || view.allStudents.isEmpty ? null : () => _auto(view),
              icon: const Icon(Icons.shuffle),
              label: Text(l10n.groupAuto),
            ),
            if (view.groups.isNotEmpty)
              IconButton(
                key: const ValueKey('disband-groups'),
                tooltip: l10n.groupDisband,
                onPressed: _busy ? null : _disband,
                icon: const Icon(Icons.group_off_outlined),
              ),
          ],
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('add-group'),
        onPressed: _busy ? null : _add,
        icon: const Icon(Icons.group_add_outlined),
        label: Text(l10n.groupAdd),
      ),
      body: AsyncView<GroupsView>(
        value: groups,
        onRetry: () => ref.invalidate(groupsProvider(widget.courseId)),
        describeError: ErrorCodeMapper.describe,
        data: (v) => Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 960),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
              children: [
                if (_busy) const LinearProgressIndicator(),
                if (v.groups.isEmpty)
                  EmptyView(key: const ValueKey('groups-empty'), icon: Icons.groups_outlined, message: l10n.groupsEmpty),
                for (final g in v.groups)
                  Card(
                    key: ValueKey('group-${g.id}'),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${g.name}（${l10n.groupMemberCount(g.members.length)}）',
                                  style: Theme.of(context).textTheme.titleMedium,
                                ),
                              ),
                              IconButton(
                                key: ValueKey('group-members-${g.id}'),
                                tooltip: l10n.groupEditMembers,
                                onPressed: _busy ? null : () => _editMembers(v, g),
                                icon: const Icon(Icons.manage_accounts_outlined),
                              ),
                              IconButton(
                                key: ValueKey('group-rename-${g.id}'),
                                tooltip: l10n.rename,
                                onPressed: _busy ? null : () => _rename(g),
                                icon: const Icon(Icons.edit_outlined),
                              ),
                              IconButton(
                                key: ValueKey('group-delete-${g.id}'),
                                tooltip: l10n.groupDelete,
                                onPressed: _busy ? null : () => _delete(g),
                                icon: const Icon(Icons.delete_outline),
                              ),
                            ],
                          ),
                          if (g.members.isEmpty)
                            Text(l10n.groupNoMembers, style: Theme.of(context).textTheme.bodySmall)
                          else
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final m in g.members) Chip(visualDensity: VisualDensity.compact, label: Text(_memberLabel(m))),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                if ((v.ungrouped ?? const []).isNotEmpty)
                  Card(
                    key: const ValueKey('ungrouped'),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${l10n.groupUngrouped}（${l10n.groupMemberCount(v.ungrouped!.length)}）',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (final m in v.ungrouped!) Chip(visualDensity: VisualDensity.compact, label: Text(_memberLabel(m))),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GroupNameDialog extends StatefulWidget {
  const _GroupNameDialog({required this.title, required this.initial, required this.allowBlank});
  final String title;
  final String initial;
  final bool allowBlank;

  @override
  State<_GroupNameDialog> createState() => _GroupNameDialogState();
}

class _GroupNameDialogState extends State<_GroupNameDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _ok => widget.allowBlank || _controller.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        key: const ValueKey('group-name'),
        controller: _controller,
        autofocus: true,
        maxLength: 30,
        decoration: InputDecoration(labelText: l10n.groupName, helperText: widget.allowBlank ? l10n.groupNameHint : null),
        onChanged: (_) => setState(() {}),
        onSubmitted: (v) {
          if (_ok) Navigator.of(context).pop(v.trim());
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        FilledButton(
          key: const ValueKey('group-name-save'),
          onPressed: _ok ? () => Navigator.of(context).pop(_controller.text.trim()) : null,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// Tick the students of [group]; students of other groups say where they are now (they move on save).
class _MembersDialog extends StatefulWidget {
  const _MembersDialog({required this.view, required this.group});
  final GroupsView view;
  final CourseGroup group;

  @override
  State<_MembersDialog> createState() => _MembersDialogState();
}

class _MembersDialogState extends State<_MembersDialog> {
  late final Set<String> _picked = {for (final m in widget.group.members) m.userId};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final students = widget.view.allStudents;
    return AlertDialog(
      title: Text('${l10n.groupEditMembers}：${widget.group.name}'),
      content: SizedBox(
        width: 460,
        height: (MediaQuery.sizeOf(context).height * 0.6).clamp(240, 560),
        child: ListView.builder(
          itemCount: students.length,
          itemBuilder: (context, i) {
            final m = students[i];
            final other = widget.view.groupOf(m.userId);
            return CheckboxListTile(
              key: ValueKey('pick-member-${m.userId}'),
              dense: true,
              value: _picked.contains(m.userId),
              title: Text(_memberLabel(m)),
              subtitle: Text(
                [
                  if (m.studentNo != null) m.studentNo!,
                  if (other == null) l10n.groupUngrouped else if (other.id != widget.group.id) l10n.groupInOther(other.name),
                ].join(' · '),
              ),
              onChanged: (v) => setState(() => v == true ? _picked.add(m.userId) : _picked.remove(m.userId)),
            );
          },
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        FilledButton(
          key: const ValueKey('members-save'),
          // Seat order, so the request is stable whatever order the boxes were ticked in.
          onPressed: () => Navigator.of(context).pop([
            for (final m in students)
              if (_picked.contains(m.userId)) m.userId,
          ]),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

class _AutoGroupDialog extends StatefulWidget {
  const _AutoGroupDialog({required this.students});
  final int students;

  /// GROUPS_MAX on the server.
  static const maxGroups = 100;

  @override
  State<_AutoGroupDialog> createState() => _AutoGroupDialogState();
}

class _AutoGroupDialogState extends State<_AutoGroupDialog> {
  final _count = TextEditingController();

  @override
  void dispose() {
    _count.dispose();
    super.dispose();
  }

  int get _max => widget.students < _AutoGroupDialog.maxGroups ? widget.students : _AutoGroupDialog.maxGroups;

  int? get _value {
    final n = int.tryParse(_count.text.trim());
    return n != null && n >= 1 && n <= _max ? n : null;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final typed = _count.text.trim().isNotEmpty;
    return AlertDialog(
      title: Text(l10n.groupAuto),
      content: SizedBox(
        width: 380,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.groupAutoHint(widget.students)),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('auto-count'),
              controller: _count,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: l10n.groupAutoCount,
                errorText: typed && _value == null ? l10n.groupAutoCountInvalid(_max) : null,
              ),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        FilledButton(
          key: const ValueKey('auto-group-go'),
          onPressed: _value == null ? null : () => Navigator.of(context).pop(_value),
          child: Text(l10n.groupAutoAction),
        ),
      ],
    );
  }
}

/// S-ROS-01: a student's own group, from the course app bar. Students have no roster tab, and the group
/// matters on every tab (group answers, peer review), so it sits next to the course title.
class MyGroupButton extends ConsumerWidget {
  const MyGroupButton({super.key, required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return IconButton(
      key: const ValueKey('my-group'),
      tooltip: l10n.myGroup,
      icon: const Icon(Icons.groups_outlined),
      onPressed: () => showDialog<void>(
        context: context,
        builder: (_) => _MyGroupDialog(courseId: courseId),
      ),
    );
  }
}

class _MyGroupDialog extends ConsumerWidget {
  const _MyGroupDialog({required this.courseId});
  final String courseId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final groups = ref.watch(groupsProvider(courseId));
    final mine = groups.value?.groups.firstOrNull;
    return AlertDialog(
      title: Text(mine == null ? l10n.myGroup : '${l10n.myGroup}：${mine.name}'),
      content: SizedBox(
        width: 360,
        child: AsyncView<GroupsView>(
          value: groups,
          onRetry: () => ref.invalidate(groupsProvider(courseId)),
          describeError: ErrorCodeMapper.describe,
          loading: const SizedBox(height: 80, child: Center(child: CircularProgressIndicator())),
          isEmpty: (v) => v.groups.isEmpty,
          empty: Text(l10n.myGroupNone, key: const ValueKey('my-group-none')),
          data: (v) => SingleChildScrollView(
            child: Column(
              key: const ValueKey('my-group-members'),
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final m in v.groups.first.members)
                  ListTile(dense: true, leading: const Icon(Icons.person_outline), title: Text(_memberLabel(m))),
              ],
            ),
          ),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(MaterialLocalizations.of(context).closeButtonLabel))],
    );
  }
}
