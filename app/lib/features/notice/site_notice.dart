import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/auth/session.dart';
import '../../core/network/providers.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// Site-wide notice (SDD §22.50.2): the platform admin's notice, from the account's own answers ([accountNoticeProvider]) or the
/// public `GET /status`.
class SiteNotice {
  const SiteNotice({required this.id, required this.warning, required this.messageZh, this.messageEn = ''});

  factory SiteNotice.fromJson(Map<String, dynamic> j) => SiteNotice(
    id: j['id'] as String,
    warning: j['level'] == 'warning',
    messageZh: j['message_zh'] as String,
    messageEn: j['message_en'] as String? ?? '',
  );

  /// New on every publish.
  final String id;
  final bool warning;
  final String messageZh;
  final String messageEn;

  String message(Locale locale) => locale.languageCode == 'en' && messageEn.isNotEmpty ? messageEn : messageZh;
}

const siteNoticeDismissedKey = StoreKey.global('notice_dismissed', legacy: ['uc_notice_dismissed']);

/// `GET /status`, asked once and shared: the notice and the schools with their own sign-in (the sign-in page's
/// buttons). A failure is an empty answer, never an error.
class SiteStatus {
  const SiteStatus({this.notice, this.ssoSchools = const []});

  final Map<String, dynamic>? notice;
  final List<Map<String, dynamic>> ssoSchools;
}

/// Asked again only when the last answer is older than [siteStatusMaxAge] and the app comes back to the front.
const siteStatusMaxAge = Duration(minutes: 10);

final siteStatusProvider = FutureProvider<SiteStatus>((ref) async {
  try {
    // read, not watch: a new client (the app header or the token store changing) must not ask again.
    final res = await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>('/status');
    final n = res.data?['notice'];
    return SiteStatus(
      notice: n is Map ? Map<String, dynamic>.from(n) : null,
      ssoSchools: [
        for (final s in (res.data?['sso_schools'] as List? ?? const []))
          if (s is Map) Map<String, dynamic>.from(s),
      ],
    );
  } on Object {
    return const SiteStatus();
  }
});

/// The notice to show: null when there is none, it was closed on this device, or the server could not be asked.
class SiteNoticeController extends AsyncNotifier<SiteNotice?> {
  @override
  Future<SiteNotice?> build() async {
    try {
      final auth = ref.watch(authStateProvider);
      final heard = ref.watch(accountNoticeProvider);
      // The session is being restored: its account says the notice, unless that fails.
      if (auth is AuthUnknown && heard?.said != false) return null;
      final j = auth is SignedIn && heard != null && heard.said ? heard.notice : (await ref.watch(siteStatusProvider.future)).notice;
      if (j == null) return null;
      final notice = SiteNotice.fromJson(j);
      if (auth is SignedIn && auth.dismissedHints.contains(_hintKey(notice.id))) return null;
      return await _dismissed() == notice.id ? null : notice;
    } on Object {
      return null;
    }
  }

  /// The key kept on the account (PATCH /me `dismiss_hint`): lower case and short, as the server requires.
  static String _hintKey(String id) {
    final k = 'notice:${id.toLowerCase().replaceAll(RegExp(r'[^a-z0-9_:.-]'), '-')}';
    return k.length > 64 ? k.substring(0, 64) : k;
  }

  Future<String?> _dismissed() async {
    try {
      return await const LocalStore().getString(siteNoticeDismissedKey);
    } on Object {
      return null;
    }
  }

  Future<void> dismiss(String id) async {
    state = const AsyncData(null);
    try {
      await const LocalStore().setString(siteNoticeDismissedKey, id);
    } on Object {
      // Not persisted: it stays closed for this run.
    }
    if (ref.read(authStateProvider) is SignedIn) {
      try {
        await ref.read(sessionProvider).updateMe(dismissHint: _hintKey(id));
      } on Object {
        // Offline: this device still keeps it closed.
      }
    }
  }
}

final siteNoticeProvider = AsyncNotifierProvider<SiteNoticeController, SiteNotice?>(SiteNoticeController.new);

/// Puts the notice above every page (signed in or not), and asks again when the app comes back to the front.
/// Sits above the Navigator (`MaterialApp.builder`), so nothing here may need an Overlay (no tooltips).
class SiteNoticeFrame extends ConsumerStatefulWidget {
  const SiteNoticeFrame({super.key, required this.child});
  final Widget child;

  @override
  ConsumerState<SiteNoticeFrame> createState() => _SiteNoticeFrameState();
}

class _SiteNoticeFrameState extends ConsumerState<SiteNoticeFrame> {
  DateTime _askedAt = DateTime.now();
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onResume: () {
      // A tab regains focus often; the notice does not change that fast (the server keeps it 30 s anyway).
      final now = DateTime.now();
      if (now.difference(_askedAt) < siteStatusMaxAge) return;
      _askedAt = now;
      ref.read(accountNoticeProvider.notifier).unsaid();
      ref.invalidate(siteStatusProvider);
    },
  );

  @override
  void initState() {
    super.initState();
    _lifecycle;
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notice = ref.watch(siteNoticeProvider).value;
    // The tree keeps the same shape with and without a banner, so the pages below keep their state.
    return Column(
      children: [
        if (notice == null) const SizedBox.shrink() else _Banner(notice),
        Expanded(
          child: MediaQuery.removePadding(context: context, removeTop: notice != null, child: widget.child),
        ),
      ],
    );
  }
}

class _Banner extends ConsumerWidget {
  const _Banner(this.notice);
  final SiteNotice notice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final c = context.appColors;
    final background = notice.warning ? c.warningContainer : c.infoContainer;
    final foreground = notice.warning ? c.onWarningContainer : c.onInfoContainer;
    // Not inside a page, so no inherited text style: give one, or the text gets Flutter's debug underline.
    final text = Theme.of(context).textTheme.bodyMedium!.copyWith(color: foreground);
    return DefaultTextStyle(
      key: const ValueKey('site-notice'),
      style: text,
      child: ColoredBox(
        color: background,
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 8, 6),
            child: Row(
              children: [
                Icon(notice.warning ? AppIcons.circleAlert : AppIcons.megaphone, size: 20, color: foreground),
                const SizedBox(width: 12),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    // A long notice scrolls inside the banner instead of pushing the page away.
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 96),
                      child: SingleChildScrollView(child: Text(notice.message(Localizations.localeOf(context)))),
                    ),
                  ),
                ),
                UButton.quiet(
                  key: const ValueKey('site-notice-close'),
                  compact: true,
                  onPressed: () => ref.read(siteNoticeProvider.notifier).dismiss(notice.id),
                  label: Text(l10n.close, style: TextStyle(color: foreground)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
