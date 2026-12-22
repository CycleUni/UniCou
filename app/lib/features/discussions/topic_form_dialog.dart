import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_validation.dart';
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

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// D51: local errors show from the first submit attempt, then clear as fields are corrected.
  final _validation = UFormValidation();

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    _validation.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // D51: validate on submit instead of disabling the button for an empty title.
    if (!_validation.attempt(_title.text.trim().isNotEmpty)) {
      setState(() {});
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(discussionsRepositoryProvider);
    final topic = widget.topic;
    try {
      final saved = topic == null
          ? await repo.create(widget.courseId, title: _title.text, body: _body.text, idempotencyKey: _createKey.value)
          : await repo.update(topic.id, title: _title.text, body: _body.text);
      if (topic == null) _createKey.rotate();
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
            required: true,
            maxLength: discTitleMax,
            autofocus: !editing,
            error:
                _validation.show(_title.text.trim().isEmpty ? l10n.formRequired : null) ??
                ErrorCodeMapper.fieldError(l10n, _error, 'title'),
            onChanged: (_) => setState(() {}),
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
        UButton(key: const ValueKey('disc-save'), onPressed: _saving ? null : _save, label: Text(editing ? l10n.save : l10n.discCreate)),
      ],
    );
  }
}
