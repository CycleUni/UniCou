import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/apple/apple_sign_in.dart';
import '../../shared/auth/id_credential.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/google/google_sign_in_button.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../courses/courses_repository.dart';

/// `GET /me/identities` (SDD §22.15).
class SignInMethods {
  const SignInMethods({required this.providers, required this.emails, required this.hasPassword});

  factory SignInMethods.fromJson(Map<String, dynamic> j) {
    final rows = [for (final r in (j['identities'] as List<dynamic>? ?? const [])) Map<String, dynamic>.from(r as Map)];
    return SignInMethods(
      providers: {for (final r in rows) r['provider'] as String},
      emails: {for (final r in rows) r['provider'] as String: r['email'] as String? ?? ''},
      hasPassword: j['has_password'] == true,
    );
  }

  final Set<String> providers;
  final Map<String, String> emails;

  /// School SSO (the e-mail / password sign-in).
  final bool hasPassword;
}

class SignInMethodsRepository {
  SignInMethodsRepository(this._api);
  final ApiClient _api;

  Future<SignInMethods> get() => apiCall(() async {
    final res = await _api.dio.get<Map<String, dynamic>>('/me/identities');
    return SignInMethods.fromJson(res.data ?? const {});
  });

  /// Throws `auth.errIdentityTaken` (with a merge offer) when the identity belongs to another account.
  Future<void> linkGoogle(IdCredential credential) =>
      apiCall(() => _api.dio.post<void>('/me/identities/google', data: credential.toBody(withName: false)));

  /// Like [linkGoogle], with an Apple identity token and its nonce.
  Future<void> linkApple(IdCredential credential) =>
      apiCall(() => _api.dio.post<void>('/me/identities/apple', data: credential.toBody(withName: false)));

  /// School SSO: prove another e-mail / password account (always a merge offer when it is not this one).
  Future<void> linkSso(String email, String password) =>
      apiCall(() => _api.dio.post<void>('/me/identities/sso', data: {'email': email, 'password': password}));

  Future<void> unlink(String provider) => apiCall(() => _api.dio.delete<void>('/me/identities/$provider'));

  Future<int> merge(String token) => apiCall(() async {
    final res = await _api.dio.post<Map<String, dynamic>>('/me/merge', data: {'merge_token': token});
    return (res.data?['moved_courses'] as num?)?.toInt() ?? 0;
  });
}

final signInMethodsRepositoryProvider = Provider((ref) => SignInMethodsRepository(ref.watch(apiClientProvider)));

final signInMethodsProvider = FutureProvider.autoDispose<SignInMethods>(
  (ref) => ref.watch(signInMethodsRepositoryProvider).get(),
  retry: noRetry,
);

/// Settings › security: the ways into this account (Google, Apple, school SSO), linking and merging. Apple shows
/// where this device can sign in with it, or when it is already linked (to unbind it).
/// One account per person: linking a method that already belongs to another account of theirs offers to merge
/// that account into this one.
class SignInMethodsSection extends ConsumerStatefulWidget {
  const SignInMethodsSection({super.key});

  @override
  ConsumerState<SignInMethodsSection> createState() => _SignInMethodsSectionState();
}

class _SignInMethodsSectionState extends ConsumerState<SignInMethodsSection> {
  bool _busy = false;
  Object? _error;

  SignInMethodsRepository get _repo => ref.read(signInMethodsRepositoryProvider);

  Future<void> _run(Future<void> Function() action) async {
    final container = ProviderScope.containerOf(context, listen: false);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      container.invalidate(signInMethodsProvider);
    } on AppError catch (e) {
      if (e.code == 'auth.errIdentityTaken' && mounted) {
        await _offerMerge(e);
      } else if (mounted) {
        setState(() => _error = e);
      }
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _offerMerge(AppError e) async {
    final l10n = AppLocalizations.of(context);
    final token = e.extra['merge_token'] as String?;
    final other = e.extra['other'] is Map ? Map<String, dynamic>.from(e.extra['other'] as Map) : const <String, dynamic>{};
    if (token == null) return;
    final ok = await confirm(
      context,
      title: l10n.mergeTitle,
      message: l10n.mergeMessage(
        '${other['display_name'] ?? ''}',
        '${other['email'] ?? ''}',
        (other['course_count'] as num?)?.toInt() ?? 0,
      ),
      confirmLabel: l10n.mergeConfirm,
      destructive: true,
    );
    if (!ok || !mounted) return;
    final container = ProviderScope.containerOf(context, listen: false);
    try {
      final moved = await _repo.merge(token);
      container
        ..invalidate(signInMethodsProvider)
        ..invalidate(coursesProvider);
      if (mounted) showToast(context, l10n.mergeDone(moved));
    } on Object catch (err) {
      if (mounted) setState(() => _error = err);
    }
  }

  Future<void> _linkSso() async {
    final result = await showUDialog<(String, String)>(context: context, builder: (_) => const _SsoAccountDialog());
    if (result == null) return;
    await _run(() => _repo.linkSso(result.$1, result.$2));
  }

  /// Unbinding the school account removes the password and ends every session, this one included.
  Future<void> _unbindSso() async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.signInUnbind, message: l10n.signInSsoUnbindConfirm, destructive: true)) return;
    var done = false;
    await _run(() async {
      await _repo.unlink('sso');
      done = true;
    });
    if (done && mounted) await ref.read(sessionProvider).logout();
  }

  Future<void> _linkGoogle() async {
    final clientId = ref.read(appConfigProvider).googleClientId;
    final getCredential = ref.read(googleCredentialProvider);
    await _run(() async {
      final token = await getCredential(clientId);
      if (token != null) await _repo.linkGoogle(token);
    });
  }

  Future<void> _linkApple() async {
    final getCredential = ref.read(appleCredentialProvider);
    final config = ref.read(appConfigProvider);
    final lang = Localizations.localeOf(context).languageCode;
    await _run(() async {
      final credential = await getCredential(config, lang);
      if (credential != null) await _repo.linkApple(credential);
    });
  }

  Future<void> _unlink(String provider) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.signInUnbind, message: l10n.signInUnlinkConfirm, destructive: true)) return;
    await _run(() => _repo.unlink(provider));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final methods = ref.watch(signInMethodsProvider).value;
    final me = ref.watch(authStateProvider);
    final email = me is SignedIn ? me.email : '';
    final googleId = ref.watch(appConfigProvider).googleClientId;
    final google = methods?.providers.contains('google') ?? false;
    final apple = methods?.providers.contains('apple') ?? false;
    final googleReady = googleSignInAvailable(googleId);
    final appleReady = appleSignInAvailable(ref.watch(appConfigProvider));
    Widget row({required Key key, required IconData icon, required String title, required String subtitle, Widget? trailing}) =>
        URow(key: key, leading: Icon(icon), title: Text(title), subtitle: Text(subtitle), trailing: trailing);
    return Column(
      key: const ValueKey('sign-in-methods'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Text(l10n.signInMethodsTitle, style: theme.textTheme.titleMedium),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Text(l10n.signInMethodsIntro, style: theme.textTheme.bodySmall),
        ),
        row(
          key: const ValueKey('method-google'),
          icon: AppIcons.google,
          title: 'Google',
          subtitle: google
              ? (methods?.emails['google'] ?? '')
              : googleReady
              ? l10n.signInNotLinked
              : l10n.signInGoogleUnavailable,
          trailing: google
              ? UButton.quiet(
                  key: const ValueKey('unbind-google'),
                  onPressed: _busy ? null : () => _unlink('google'),
                  label: Text(l10n.signInUnbind),
                )
              // On the web Google's own button (below) starts sign-in; elsewhere ours does.
              : googleReady && !googleCredentialInline
              ? null
              : UButton.quiet(
                  key: const ValueKey('bind-google'),
                  onPressed: googleReady && !_busy ? _linkGoogle : null,
                  label: Text(l10n.signInBind),
                ),
        ),
        if (!google && googleReady && !googleCredentialInline)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: GoogleSignInSection(
              divider: false,
              busy: _busy,
              onCredential: (c) => _run(() => _repo.linkGoogle(c)),
              onError: (e) => setState(() => _error = e),
            ),
          ),
        row(
          key: const ValueKey('method-sso'),
          icon: AppIcons.landmark,
          title: l10n.signInSso,
          subtitle: methods?.hasPassword ?? false ? email : l10n.signInNotLinked,
          // One school account per account: bind when there is none, unbind the one there is.
          trailing: methods?.hasPassword ?? false
              ? UButton.quiet(key: const ValueKey('unbind-sso'), onPressed: _busy ? null : _unbindSso, label: Text(l10n.signInUnbind))
              : UButton.quiet(key: const ValueKey('bind-sso'), onPressed: _busy ? null : _linkSso, label: Text(l10n.signInBind)),
        ),
        if (apple || appleReady)
          row(
            key: const ValueKey('method-apple'),
            icon: AppIcons.apple,
            title: 'Apple',
            subtitle: apple ? (methods?.emails['apple'] ?? '') : l10n.signInNotLinked,
            trailing: apple
                ? UButton.quiet(
                    key: const ValueKey('unbind-apple'),
                    onPressed: _busy ? null : () => _unlink('apple'),
                    label: Text(l10n.signInUnbind),
                  )
                : UButton.quiet(key: const ValueKey('bind-apple'), onPressed: _busy ? null : _linkApple, label: Text(l10n.signInBind)),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ErrorBanner(error: _error),
        ),
      ],
    );
  }
}

/// E-mail and password of the other (school) account to merge in.
class _SsoAccountDialog extends StatefulWidget {
  const _SsoAccountDialog();

  @override
  State<_SsoAccountDialog> createState() => _SsoAccountDialogState();
}

class _SsoAccountDialogState extends State<_SsoAccountDialog> {
  final _email = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return UDialog(
      title: Text(l10n.signInBindSso),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.signInBindSsoHint, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 12),
            UTextField(
              key: const ValueKey('merge-email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              label: l10n.fieldEmail,
            ),
            const SizedBox(height: 12),
            UTextField(key: const ValueKey('merge-password'), controller: _password, obscureText: true, label: l10n.fieldPassword),
          ],
        ),
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(), label: Text(l10n.cancel)),
        UButton(
          key: const ValueKey('merge-continue'),
          onPressed: () => Navigator.of(context).pop((_email.text.trim(), _password.text)),
          label: Text(l10n.signInContinue),
        ),
      ],
    );
  }
}
