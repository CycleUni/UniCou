import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import 'discussion_models.dart';
import 'discussions_repository.dart';

/// Opens the new-topic dialog, or the edit dialog for [topic]. Resolves to the saved topic, or null when cancelled.
Future<DiscussionTopic?> showTopicForm(BuildContext context, {required String courseId, DiscussionTopic? topic}) =>
    showUDialog<DiscussionTopic>(
      context: context,
      builder: (_) => _TopicForm(courseId: courseId, topic: topic),
    );

class _TopicForm extends ConsumerStatefulWidget {
  const _TopicForm({required this.courseId, this.topic});
  final String courseId;
  final DiscussionTopic? topic;

  @override
  ConsumerState<_TopicForm> createState() => _TopicFormState();
}

class _TopicFormState extends ConsumerState<_TopicForm> {
  late final _title = TextEditingController(text: widget.topic?.title);
  late final _body = TextEditingController(text: widget.topic?.body);
  bool _saving = false;
  Object? _error;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(discussionsRepositoryProvider);
    final topic = widget.topic;
    try {
      final saved = topic == null
          ? await repo.create(widget.courseId, title: _title.text, body: _body.text)
          : await repo.update(topic.id, title: _title.text, body: _body.text);
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final editing = widget.topic != null;
    return UDialog(
      title: Text(editing ? l10n.discEdit : l10n.discNew),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          UTextField(
            key: const ValueKey('disc-title'),
            controller: _title,
            label: l10n.discFieldTitle,
            maxLength: discTitleMax,
            autofocus: !editing,
            error: ErrorCodeMapper.fieldError(l10n, _error, 'title'),
          ),
          const SizedBox(height: 12),
          UTextField(
            key: const ValueKey('disc-body'),
            controller: _body,
            label: l10n.discFieldBody,
            maxLength: discBodyMax,
            minLines: 3,
            maxLines: 8,
            error: ErrorCodeMapper.fieldError(l10n, _error, 'body'),
          ),
          ErrorBanner(error: _error),
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        ListenableBuilder(
          listenable: _title,
          builder: (context, _) => UButton(
            key: const ValueKey('disc-save'),
            onPressed: _saving || _title.text.trim().isEmpty ? null : _save,
            label: Text(editing ? l10n.save : l10n.discCreate),
          ),
        ),
      ],
    );
  }
}
