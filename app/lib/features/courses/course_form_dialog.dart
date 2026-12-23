import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/network/interceptors/idempotency.dart' show CreateKey;
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/forms/form_validation.dart';
import '../../shared/ui/ui.dart';
import 'course_date_fields.dart';
import 'course_models.dart';
import 'courses_repository.dart';

/// Create (no [existing]) or edit a course (T-CRS-01/02). Resolves to the saved course, or null if cancelled.
Future<CourseDetail?> showCourseFormDialog(BuildContext context, {CourseDetail? existing}) => showUDialog<CourseDetail>(
  context: context,
  builder: (_) => _CourseFormDialog(existing: existing),
);

class _CourseFormDialog extends ConsumerStatefulWidget {
  const _CourseFormDialog({this.existing});
  final CourseDetail? existing;

  @override
  ConsumerState<_CourseFormDialog> createState() => _CourseFormDialogState();
}

class _CourseFormDialogState extends ConsumerState<_CourseFormDialog> {
  late final _title = TextEditingController(text: widget.existing?.title);

  late final _dates = CourseDatesDraft(widget.existing?.dates);
  late final _description = TextEditingController(text: widget.existing?.description);
  bool _busy = false;
  Object? _error;

  /// D30: held for the form's lifetime; a manual retry reuses it, success rotates it.
  final _createKey = CreateKey();

  /// D51: local errors show from the first submit attempt, then clear as fields are corrected.
  final _validation = UFormValidation();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _validation.dispose();
    super.dispose();
  }

  bool get _conflict => _error is AppError && (_error! as AppError).code == 'common.errConflict';

  Future<void> _save() async {
    // D51: validate on submit; the title error then clears as it is typed.
    if (!_validation.attempt(_title.text.trim().isNotEmpty && _dates.valid)) {
      setState(() {});
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final repo = ref.read(coursesRepositoryProvider);
    try {
      final existing = widget.existing;
      final moved = _dates.region != null && _dates.region != existing?.region;
      final saved = existing == null
          ? await repo.create(
              title: _title.text.trim(),
              region: _dates.region,
              dates: _dates.dates,
              description: _description.text,
              idempotencyKey: _createKey.value,
            )
          : await repo.update(
              existing.id,
              rev: existing.rev,
              title: _title.text.trim(),
              // Sent only when moved: a course of an earlier term (or a school's) keeps its own. Days belong to a region,
              // so another region sends them again.
              region: moved ? _dates.region : null,
              dates: moved || _dates.dates != existing.dates
                  ? _dates.dates.toBody(leavesDates: existing.dateMode != CourseDateMode.term)
                  : const {},
              description: _description.text,
            );
      if (existing == null) _createKey.rotate();
      if (mounted) Navigator.of(context).pop(saved);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    String? err(String f) => ErrorCodeMapper.fieldError(l10n, _error, f);
    return UDialog(
      title: Text(widget.existing == null ? l10n.courseCreate : l10n.courseEdit),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              UTextField(
                key: const ValueKey('course-title'),
                controller: _title,
                enabled: !_busy,
                autofocus: true,
                maxLength: 100,
                required: true,
                label: l10n.courseFieldTitle,
                error: _validation.show(_title.text.trim().isEmpty ? l10n.formRequired : null) ?? err('title'),
                onChanged: (_) => setState(() {}),
              ),
              CourseDateFields(
                draft: _dates,
                onChanged: () => setState(() {}),
                ownRegion: widget.existing?.region,
                ownSemester: widget.existing?.semester,
                managed: widget.existing?.schoolManaged ?? false,
                enabled: !_busy,
                error: _error,
                validate: _validation.show,
              ),
              UTextField(
                key: const ValueKey('course-description'),
                controller: _description,
                enabled: !_busy,
                maxLines: 4,
                maxLength: 2000,
                label: l10n.courseFieldDescription,
                error: err('description'),
              ),
              ErrorBanner(error: _error),
            ],
          ),
        ),
      ),
      actions: [
        UButton.quiet(onPressed: _busy ? null : () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        // A conflict means our rev is stale: close and let the caller reload instead of overwriting.
        if (_conflict)
          UButton(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.reload))
        else
          SubmitButton(label: l10n.save, busy: _busy, onPressed: _save),
      ],
    );
  }
}
