import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/network/providers.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';

/// 全站公告 (SDD §22.50.2): the platform admin's notice from the public `GET /status`.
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

const siteNoticeDismissedKey = 'uc_notice_dismissed';

/// The notice to show: null when there is none, it was closed on this device, or the server could not be asked.
class SiteNoticeController extends AsyncNotifier<SiteNotice?> {
  @override
  Future<SiteNotice?> build() async {
    try {
      final res = await ref.read(apiClientProvider).dio.get<Map<String, dynamic>>('/status');
      final j = res.data?['notice'];
      if (j == null) return null;
      final notice = SiteNotice.fromJson(Map<String, dynamic>.from(j as Map));
      return await _dismissed() == notice.id ? null : notice;
    } on Object {
      return null;
    }
  }

  Future<String?> _dismissed() async {
    try {
      return (await SharedPreferences.getInstance()).getString(siteNoticeDismissedKey);
    } on Object {
      return null;
    }
  }

  Future<void> dismiss(String id) async {
    state = const AsyncData(null);
    try {
      await (await SharedPreferences.getInstance()).setString(siteNoticeDismissedKey, id);
    } on Object {
      // Not persisted: it stays closed for this run.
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
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(onResume: () => ref.invalidate(siteNoticeProvider));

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
