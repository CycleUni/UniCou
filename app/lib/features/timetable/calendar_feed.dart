import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/auth/account_provider.dart';
import '../../core/auth/auth_state.dart';
import '../../core/l10n/date_text.dart';
import '../../core/network/api_client.dart';
import '../../core/network/providers.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/forms/error_banner.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';

/// The personal calendar subscription (C-FBK-03, SDD §22.29; `GET|POST|PATCH|DELETE /me/calendar-feed`).
class CalendarFeed {
  const CalendarFeed({required this.enabled, this.url, this.includeAssignments = false, this.lastFetchedAt});

  factory CalendarFeed.fromJson(Map<String, dynamic> j) => CalendarFeed(
    enabled: j['enabled'] == true,
    url: j['url'] as String?,
    includeAssignments: j['include_assignments'] == true,
    lastFetchedAt: (j['last_fetched_at'] as num?)?.toInt(),
  );

  static const off = CalendarFeed(enabled: false);

  final bool enabled;

  /// https URL of the `.ics` feed; null when off.
  final String? url;
  final bool includeAssignments;

  /// When a calendar app last read it (epoch ms); null = never.
  final int? lastFetchedAt;

  CalendarFeed withUrl(String? known) =>
      CalendarFeed(enabled: enabled, url: url ?? known, includeAssignments: includeAssignments, lastFetchedAt: lastFetchedAt);

  /// The same address as `webcal://`, which calendar apps (Apple Calendar, Outlook) open as a subscription.
  Uri? get webcal {
    final u = url;
    if (u == null) return null;
    final https = Uri.parse(u);
    return https.replace(scheme: 'webcal');
  }
}

class CalendarFeedRepository {
  CalendarFeedRepository(this._api);
  final ApiClient _api;

  static CalendarFeed _of(Map<String, dynamic>? d) => d == null ? CalendarFeed.off : CalendarFeed.fromJson(d);

  Future<CalendarFeed> get() => apiCall(() async => _of((await _api.dio.get<Map<String, dynamic>>('/me/calendar-feed')).data));

  /// Turns the feed on, or gives it a new link (the old one stops working).
  Future<CalendarFeed> createOrReset({bool? includeAssignments}) => apiCall(
    () async =>
        _of((await _api.dio.post<Map<String, dynamic>>('/me/calendar-feed', data: {'include_assignments': ?includeAssignments})).data),
  );

  /// The answer carries no link; [current]'s stays on screen.
  Future<CalendarFeed> setIncludeAssignments(bool v, {CalendarFeed? current}) => apiCall(
    () async =>
        _of((await _api.dio.patch<Map<String, dynamic>>('/me/calendar-feed', data: {'include_assignments': v})).data).withUrl(current?.url),
  );

  Future<void> disable() => apiCall(() => _api.dio.delete<void>('/me/calendar-feed'));
}

final calendarFeedRepositoryProvider = Provider((ref) => CalendarFeedRepository(ref.watch(apiClientProvider)));

/// The feed as last read or changed. The server tells the link only in the answer to turning it on or resetting it
/// (it keeps a hash), so those answers are shown as they are, never read again.
class CalendarFeedNotifier extends AsyncNotifier<CalendarFeed> {
  @override
  Future<CalendarFeed> build() {
    ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    return ref.watch(calendarFeedRepositoryProvider).get();
  }

  void set(CalendarFeed feed) => state = AsyncData(feed);
}

/// A setting: a failed read shows its retry button at once.
final calendarFeedProvider = AccountNotifierProvider<CalendarFeedNotifier, CalendarFeed>(CalendarFeedNotifier.new, retry: noRetry);

/// Google Calendar's "add by URL" page for a `webcal://` feed. Android and Windows have no default handler for `webcal:`, so the
/// subscription goes through Google Calendar (its app opens this link, the browser otherwise).
Uri googleCalendarSubscribeUri(Uri webcal) => Uri.https('calendar.google.com', '/calendar/render', {'cid': webcal.toString()});

/// Opens the feed in the calendar app; overridable in tests. Apple platforms open `webcal://` directly; Android
/// and Windows open Google Calendar's subscribe page first and tries `webcal://` only when that fails.
final openCalendarSubscriptionProvider = Provider<Future<bool> Function(Uri)>(
  (ref) => (uri) async {
    final viaGoogle = !kIsWeb && const {TargetPlatform.android, TargetPlatform.windows}.contains(defaultTargetPlatform);
    final candidates = viaGoogle ? [googleCalendarSubscribeUri(uri), uri] : [uri];
    for (final c in candidates) {
      try {
        if (await launchUrl(c, mode: LaunchMode.externalApplication)) return true;
      } on Object {
        // try the next one
      }
    }
    return false;
  },
);

/// Calendar subscription (C-FBK-03): turn the feed on, copy its link or add it to a calendar app in one tap, include due
/// dates, reset the link, or turn it off.
class CalendarFeedSettings extends ConsumerStatefulWidget {
  const CalendarFeedSettings({super.key, this.showTitle = true});
  final bool showTitle;

  @override
  ConsumerState<CalendarFeedSettings> createState() => _CalendarFeedSettingsState();
}

class _CalendarFeedSettingsState extends ConsumerState<CalendarFeedSettings> {
  bool _busy = false;
  Object? _error;

  CalendarFeedRepository get _repo => ref.read(calendarFeedRepositoryProvider);

  Future<void> _run(Future<CalendarFeed> Function() action) async {
    final feed = ref.read(calendarFeedProvider.notifier);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      feed.set(await action());
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _reset() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(context, title: l10n.calendarFeedReset, message: l10n.calendarFeedResetConfirm, destructive: true);
    if (ok) await _run(() => _repo.createOrReset());
  }

  Future<void> _disable() async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirm(context, title: l10n.calendarFeedDisable, message: l10n.calendarFeedDisableConfirm, destructive: true);
    if (ok) {
      await _run(() async {
        await _repo.disable();
        return CalendarFeed.off;
      });
    }
  }

  Future<void> _subscribe(CalendarFeed f) async {
    final uri = f.webcal;
    if (uri == null) return;
    final opened = await ref.read(openCalendarSubscriptionProvider)(uri);
    if (!opened && mounted) showToast(context, AppLocalizations.of(context).calendarFeedOpenFailed);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = context.appColors.muted;
    final feed = ref.watch(calendarFeedProvider);
    final f = feed.value;
    return Padding(
      key: const ValueKey('calendar-feed'),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.showTitle) ...[Text(l10n.calendarFeedTitle, style: theme.textTheme.titleMedium), const SizedBox(height: 8)],
          Text(l10n.calendarFeedHelp, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
          const SizedBox(height: 12),
          if (f == null && feed.hasError && !feed.isLoading)
            ErrorBanner(error: feed.error, onRetry: () => ref.invalidate(calendarFeedProvider))
          else if (f == null)
            const Center(child: USpinner())
          else if (!f.enabled) ...[
            ErrorBanner(error: _error),
            Align(
              alignment: Alignment.centerLeft,
              child: UButton(
                key: const ValueKey('calendar-feed-enable'),
                busy: _busy,
                icon: AppIcons.calendarSync,
                onPressed: () => _run(() => _repo.createOrReset()),
                label: Text(l10n.calendarFeedEnable),
              ),
            ),
          ] else ...[
            if (f.url != null)
              UObjectRow(
                key: const ValueKey('calendar-feed-url'),
                leading: const Icon(AppIcons.link),
                title: Text(l10n.calendarFeedUrl),
                subtitle: USelectableText(f.url ?? ''),
                trailing: UIconButton(
                  key: const ValueKey('calendar-feed-copy'),
                  tooltip: l10n.calendarFeedCopy,
                  icon: AppIcons.copy,
                  onPressed: () {
                    Clipboard.setData(ClipboardData(text: f.url ?? ''));
                    showToast(context, l10n.copied);
                  },
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(l10n.calendarFeedUrlHidden, key: const ValueKey('calendar-feed-url-hidden'), style: theme.textTheme.bodyMedium),
              ),
            const SizedBox(height: 12),
            Text(l10n.calendarFeedPrivacy, style: theme.textTheme.bodyMedium?.copyWith(color: muted)),
            if (f.lastFetchedAt != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  l10n.calendarFeedLastFetched(dateTimeText(l10n, DateTime.fromMillisecondsSinceEpoch(f.lastFetchedAt!))),
                  key: const ValueKey('calendar-feed-last-fetched'),
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              ),
            const SizedBox(height: 8),
            // Default row padding (not zero): the inset rounded hover ground needs it, and the
            // label then aligns with the URL object card's content above.
            USwitchRow(
              key: const ValueKey('calendar-feed-assignments'),
              title: Text(l10n.calendarFeedAssignments),
              value: f.includeAssignments,
              onChanged: _busy ? null : (v) => _run(() => _repo.setIncludeAssignments(v, current: f)),
            ),
            ErrorBanner(error: _error),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (f.url != null)
                  UButton(
                    key: const ValueKey('calendar-feed-subscribe'),
                    icon: AppIcons.calendarSync,
                    onPressed: _busy ? null : () => _subscribe(f),
                    label: Text(l10n.calendarFeedSubscribe),
                  ),
                UButton.secondary(
                  key: const ValueKey('calendar-feed-reset'),
                  icon: AppIcons.rotateCcw,
                  onPressed: _busy ? null : _reset,
                  label: Text(l10n.calendarFeedReset),
                ),
                UButton.quiet(
                  key: const ValueKey('calendar-feed-disable'),
                  icon: AppIcons.calendarX,
                  onPressed: _busy ? null : _disable,
                  label: Text(l10n.calendarFeedDisable),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
