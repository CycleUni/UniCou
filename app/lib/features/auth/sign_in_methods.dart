import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/google/google_sign_in_button.dart';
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

  /// The e-mail/password sign-in, standing in for school SSO.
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
  Future<void> linkGoogle(String credential) =>
      apiCall(() => _api.dio.post<void>('/me/identities/google', data: {'credential': credential}));

  /// School-SSO stand-in: prove another e-mail/password account (always a merge offer when it is not this one).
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

/// Settings › security: the ways into this account (Google, Apple, school SSO), linking and merging.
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
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      ref.invalidate(signInMethodsProvider);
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
    try {
      final moved = await _repo.merge(token);
      ref
        ..invalidate(signInMethodsProvider)
        ..invalidate(coursesProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(l10n.mergeDone(moved))));
    } on Object catch (err) {
      if (mounted) setState(() => _error = err);
    }
  }

  Future<void> _linkSso() async {
    final result = await showDialog<(String, String)>(context: context, builder: (_) => const _SsoAccountDialog());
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

  Future<void> _unlink(String provider) async {
    final l10n = AppLocalizations.of(context);
    if (!await confirm(context, title: l10n.signInUnlink, message: l10n.signInUnlinkConfirm, destructive: true)) return;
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
    Widget row({required Key key, required IconData icon, required String title, required String subtitle, Widget? trailing}) =>
        ListTile(key: key, leading: Icon(icon), title: Text(title), subtitle: Text(subtitle), trailing: trailing);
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
          icon: Icons.g_mobiledata,
          title: 'Google',
          subtitle: google ? (methods?.emails['google'] ?? '') : l10n.signInNotLinked,
          trailing: google ? TextButton(onPressed: _busy ? null : () => _unlink('google'), child: Text(l10n.signInUnlink)) : null,
        ),
        if (!google && googleSignInAvailable(googleId))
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
          icon: Icons.account_balance_outlined,
          title: l10n.signInSso,
          subtitle: methods?.hasPassword ?? false ? email : l10n.signInNotLinked,
          // One school account per account: bind when there is none, unbind the one there is.
          trailing: methods?.hasPassword ?? false
              ? TextButton(key: const ValueKey('unbind-sso'), onPressed: _busy ? null : _unbindSso, child: Text(l10n.signInUnbind))
              : TextButton(key: const ValueKey('bind-sso'), onPressed: _busy ? null : _linkSso, child: Text(l10n.signInBind)),
        ),
        row(key: const ValueKey('method-apple'), icon: Icons.apple, title: 'Apple', subtitle: l10n.signInComingSoon),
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
    return AlertDialog(
      title: Text(l10n.signInBindSso),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(l10n.signInBindSsoHint, style: Theme.of(context).textTheme.bodySmall),
            TextField(
              key: const ValueKey('merge-email'),
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              decoration: InputDecoration(labelText: l10n.fieldEmail),
            ),
            TextField(
              key: const ValueKey('merge-password'),
              controller: _password,
              obscureText: true,
              decoration: InputDecoration(labelText: l10n.fieldPassword),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.cancel)),
        FilledButton(
          key: const ValueKey('merge-continue'),
          onPressed: () => Navigator.of(context).pop((_email.text.trim(), _password.text)),
          child: Text(l10n.signInContinue),
        ),
      ],
    );
  }
}
