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

/// C-AUTH-04. With a link token (`/reset-password#token=…`): choose a new password, then sign in with it
/// (the reset ends every session and starts none). Without one, or when the link is dead: the
/// "forgot password" form that mails a new link.
class ResetPasswordPage extends ConsumerStatefulWidget {
  const ResetPasswordPage({super.key, required this.token});

  final String? token;

  @override
  ConsumerState<ResetPasswordPage> createState() => _ResetPasswordPageState();
}

class _ResetPasswordPageState extends ConsumerState<ResetPasswordPage> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  bool _mismatch = false;
  Object? _error;
  late bool _forgot = widget.token == null;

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
      await ref.read(authRepositoryProvider).resetPassword(token: widget.token!, password: _password.text);
      if (!mounted) return;
      ref.read(sessionNoticeProvider.notifier).show(SessionNotice.passwordReset);
      context.go(Routes.login);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          if (_linkDead(e)) _forgot = true;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    if (_forgot) return _ForgotPassword(linkError: _error);
    final minLen = ref.watch(appConfigProvider).passwordMinLength;
    return FormCard(
      title: l10n.resetPasswordTitle,
      children: [
        Text(l10n.resetPasswordIntro),
        const SizedBox(height: 16),
        TextField(
          key: const ValueKey('reset-password'),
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
          key: const ValueKey('reset-confirm'),
          controller: _confirm,
          enabled: !_busy,
          obscureText: true,
          onSubmitted: (_) => _submit(),
          decoration: InputDecoration(labelText: l10n.fieldConfirmPassword, errorText: _mismatch ? l10n.passwordMismatch : null),
        ),
        const SizedBox(height: 12),
        ErrorBanner(error: _error),
        const SizedBox(height: 12),
        SubmitButton(label: l10n.resetPasswordAction, busy: _busy, onPressed: _submit),
        TextButton(onPressed: () => context.go(Routes.login), child: Text(l10n.goLogin)),
      ],
    );
  }
}

class _ForgotPassword extends ConsumerStatefulWidget {
  const _ForgotPassword({this.linkError});

  final Object? linkError;

  @override
  ConsumerState<_ForgotPassword> createState() => _ForgotPasswordState();
}

class _ForgotPasswordState extends ConsumerState<_ForgotPassword> {
  final _email = TextEditingController();
  String? _token;
  int _challenge = 0;
  bool _busy = false;
  bool _sent = false;
  Object? _error;

  @override
  void dispose() {
    _email.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final token = _token;
    if (token == null) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(authRepositoryProvider).forgotPassword(email: _email.text.trim(), turnstileToken: token);
      if (mounted) setState(() => _sent = true);
    } on Object catch (e) {
      if (mounted) {
        // Turnstile tokens are single-use: a failed attempt needs a fresh challenge.
        setState(() {
          _error = e;
          _token = null;
          _challenge++;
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
      title: l10n.forgotPasswordTitle,
      children: [
        if (widget.linkError != null) ...[
          Text(l10n.resetLinkExpired, key: const ValueKey('reset-link-expired')),
          const SizedBox(height: 12),
        ],
        if (_sent)
          Text(l10n.forgotPasswordSent, key: const ValueKey('forgot-sent'))
        else ...[
          Text(l10n.forgotPasswordIntro),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('forgot-email'),
            controller: _email,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: InputDecoration(labelText: l10n.fieldEmail, errorText: ErrorCodeMapper.fieldError(l10n, _error, 'email')),
          ),
          const SizedBox(height: 16),
          TurnstileField(key: ValueKey('turnstile-$_challenge'), onToken: (t) => setState(() => _token = t)),
          const SizedBox(height: 12),
          ErrorBanner(error: _error),
          const SizedBox(height: 12),
          SubmitButton(label: l10n.forgotPasswordAction, busy: _busy, onPressed: _token == null ? null : _submit),
        ],
        TextButton(key: const ValueKey('forgot-go-login'), onPressed: () => context.go(Routes.login), child: Text(l10n.goLogin)),
      ],
    );
  }
}
