import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';

/// Form-level error (SDD §16.10): the translated code, the request id, and a live countdown on 429.
/// Field errors of `common.errValidation` are shown next to their fields instead; only `_` (whole-body)
/// problems appear here.
class ErrorBanner extends StatefulWidget {
  const ErrorBanner({super.key, required this.error, this.onRetry});

  final Object? error;

  /// For something that failed to load: a retry button (held back while a 429's countdown runs). A failed action has
  /// its own button and needs none.
  final VoidCallback? onRetry;

  @override
  State<ErrorBanner> createState() => _ErrorBannerState();
}

class _ErrorBannerState extends State<ErrorBanner> {
  Timer? _timer;
  int _left = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(ErrorBanner old) {
    super.didUpdateWidget(old);
    if (!identical(old.error, widget.error)) _start();
  }

  void _start() {
    _timer?.cancel();
    final e = widget.error;
    _left = e is AppError && e.isThrottled ? (e.retryAfter?.inSeconds ?? 0) : 0;
    if (_left > 0) {
      _timer = Timer.periodic(const Duration(seconds: 1), (t) {
        setState(() => _left--);
        if (_left <= 0) t.cancel();
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.error;
    if (e == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final String message;
    if (e is AppError && e.code == 'common.errValidation') {
      final whole = e.fields['_'];
      if (whole == null) return const SizedBox.shrink();
      message = ErrorCodeMapper.field(l10n, whole);
    } else {
      message = ErrorCodeMapper.describe(context, e);
    }
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      liveRegion: true,
      child: Container(
        key: const ValueKey('error-banner'),
        width: double.infinity,
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: scheme.errorContainer, borderRadius: BorderRadius.circular(8)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(message, style: TextStyle(color: scheme.onErrorContainer)),
            if (_left > 0) Text(l10n.retryInSeconds(_left), style: TextStyle(color: scheme.onErrorContainer)),
            // D53: unknown-code / request-id detail for support, selectable so it can be copied.
            if (ErrorCodeMapper.supportDetail(l10n, e) case final detail?)
              SelectableText(
                detail,
                key: const ValueKey('error-banner-detail'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: scheme.onErrorContainer),
              ),
            if (widget.onRetry != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: UButton.secondary(
                  key: const ValueKey('error-banner-retry'),
                  onPressed: _left > 0 ? null : widget.onRetry,
                  label: Text(l10n.retry),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
