import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/config/app_config.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import 'courses_repository.dart';

/// S-CRS-01: a student types the join code and lands in the course.
class JoinCoursePage extends ConsumerStatefulWidget {
  const JoinCoursePage({super.key});

  @override
  ConsumerState<JoinCoursePage> createState() => _JoinCoursePageState();
}

class _JoinCoursePageState extends ConsumerState<JoinCoursePage> {
  final _code = TextEditingController();
  bool _busy = false;
  Object? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final cid = await ref.read(coursesRepositoryProvider).join(_code.text.trim().toUpperCase());
      ref.invalidate(coursesProvider);
      if (mounted) context.go(Routes.course(cid));
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final length = ref.watch(appConfigProvider).joinCodeLength;
    return Scaffold(
      appBar: AppBar(
        leading: BackButton(onPressed: () => context.go(Routes.courses)),
        title: Text(l10n.courseJoin),
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(l10n.courseJoinIntro),
                const SizedBox(height: 16),
                TextField(
                  key: const ValueKey('join-code'),
                  controller: _code,
                  enabled: !_busy,
                  autofocus: true,
                  textAlign: TextAlign.center,
                  textCapitalization: TextCapitalization.characters,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(letterSpacing: 6),
                  maxLength: length,
                  inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9]')), _UpperCase()],
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => _code.text.length == length ? _join() : null,
                  decoration: InputDecoration(labelText: l10n.courseJoinCode, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'code')),
                ),
                const SizedBox(height: 8),
                ErrorBanner(error: _error),
                const SizedBox(height: 12),
                SubmitButton(label: l10n.courseJoinAction, busy: _busy, onPressed: _code.text.length == length ? _join : null),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UpperCase extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) =>
      newValue.copyWith(text: newValue.text.toUpperCase());
}
