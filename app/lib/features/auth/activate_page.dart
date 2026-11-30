import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/routing/routes.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/forms/form_card.dart';
import '../../shared/turnstile/turnstile.dart';
import 'auth_repository.dart';

/// D-13: imported accounts set their first password from a one-time link (`/activate#token=…`), then are
/// signed in. A missing or expired link offers "resend activation mail" instead.
class ActivatePage extends ConsumerStatefulWidget {
  const ActivatePage({super.key, required this.token});

  final String? token;

  @override
  ConsumerState<ActivatePage> createState() => _ActivatePageState();
}

class _ActivatePageState extends ConsumerState<ActivatePage> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _mismatch = false;
  Object? _error;
  late bool _resend = widget.token == null;

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  static bool _linkDead(Object e) =>
      e is AppError &&
      (e.code == 'auth.errInvalidToken' || (e.code == 'common.errValidation' && e.fields['token'] == 'auth.validation.invalidToken'));

  Future<void> _submit() async {
    if (_password.text != _confirm.text) {
      setState(() => _mismatch = true);
      return;
    }
    setState(() {
      _busy = true;
      _mismatch = false;
      _error = null;
    });
    try {
      await ref.read(sessionProvider).activate(token: widget.token!, password: _password.text);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          if (_linkDead(e)) _resend = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_resend) return _ResendActivation(linkError: _error);
    final minLen = ref.watch(appConfigProvider).passwordMinLength;
    return FormCard(
      title: l10n.activateTitle,
      children: [
        Text(l10n.activateIntro),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('activate-password'),
          controller: _password,
          enabled: !_busy,
          obscureText: true,
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(
            labelText: l10n.fieldNewPassword,
            helperText: l10n.passwordHint(minLen),
            errorText: ErrorCodeMapper.fieldError(l10n, _error, 'password'),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('activate-confirm'),
          controller: _confirm,
          enabled: !_busy,
          obscureText: true,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(labelText: l10n.fieldConfirmPassword, errorText: _mismatch ? l10n.passwordMismatch : null),
        ),
        const SizedBox(height: 12),
        ErrorBanner(error: _error),
        const SizedBox(height: 12),
        SubmitButton(label: l10n.activateAction, busy: _busy, onPressed: _submit),
      ],
    );
  }
}

class _ResendActivation extends ConsumerStatefulWidget {
  const _ResendActivation({this.linkError});

  final Object? linkError;

  @override
  ConsumerState<_ResendActivation> createState() => _ResendActivationState();
}

class _ResendActivationState extends ConsumerState<_ResendActivation> with TurnstileGate<_ResendActivation> {
  final _email = TextEditingController();
  bool _busy = false;
  bool _sent = false;
  Object? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final token = takeChallengeToken(_submit, (e) => setState(() => _error = e));
    if (token == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).resendActivation(email: _email.text.trim(), turnstileToken: token);
      if (mounted) setState(() => _sent = true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          spendChallenge();
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return FormCard(
      title: l10n.resendActivationTitle,
      children: [
        if (widget.linkError != null) ...[
          Text(l10n.activateLinkExpired, key: const ValueKey('activate-link-expired')),
          const SizedBox(height: 12),
        ],
        if (_sent)
          Text(l10n.resendActivationSent, key: const ValueKey('resend-sent'))
        else ...[
          TextField(
            key: const ValueKey('resend-email'),
            controller: _email,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            decoration: InputDecoration(labelText: l10n.fieldEmail, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'email')),
          ),
          const SizedBox(height: 16),
          turnstileField(),
          const SizedBox(height: 12),
          ErrorBanner(error: _error),
          const SizedBox(height: 12),
          SubmitButton(
            label: l10n.resendActivationAction,
            busy: _busy || awaitingChallenge,
            onPressed: challengeAvailable ? _submit : null,
          ),
        ],
        TextButton(onPressed: () => context.go(Routes.login), child: Text(l10n.goLogin)),
      ],
    );
  }
}
