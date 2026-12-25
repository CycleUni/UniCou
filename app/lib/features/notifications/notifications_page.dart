import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart' hide Page;

import '../../core/auth/auth_state.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/l10n/date_text.dart';
import '../../core/routing/routes.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paging/paged.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/empty_view.dart';
import '../courses/courses_repository.dart';
import 'notification_models.dart';
import 'notifications_repository.dart';

/// `/notifications`: everything kept for this account, newest first, paged by cursor. The rows
/// live in the account's cache ([notificationsCacheProvider]): the read state (all / unread /
/// read) and the course chips filter the loaded rows in memory, so switching them is instant
/// and makes no request unless the local rows cannot prove the view's first page, in which
/// case that one page is fetched in the background and merged. Entering re-reads the first
/// page in the background (throttled) over the rows already shown. Tapping a row marks it
/// read in the cache at once and opens its link. Live frames from the personal channel
/// (`notification.created` / `notification.read`) change the cache in place — a new row at
/// the top when it matches the filters, a read row settled or removed — with no re-read and
/// no toast. Unread rows carry an accent dot and a bold title; the spine at the row's edge
/// is the course's color.
class NotificationsPage extends ConsumerStatefulWidget {
  const NotificationsPage({super.key});

  @override
  ConsumerState<NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends ConsumerState<NotificationsPage> {
  NotificationReadFilter _read = NotificationReadFilter.all;
  String? _courseId;
  bool _markingAll = false;

  /// The cache this page last drove, kept so [dispose] can stop it proving a view nobody is
  /// looking at any more.
  NotificationsCache? _cache;

  String? get _userId {
    final auth = ref.read(authStateProvider);
    return auth is SignedIn ? auth.userId : null;
  }

  NotificationsCache get _cacheNotifier {
    final cache = ref.read(notificationsCacheProvider(_userId).notifier);
    _cache = cache;
    return cache;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cache = _cacheNotifier;
      cache.setDesiredFilter(_read, _courseId);
      unawaited(cache.enter());
    });
  }

  @override
  void dispose() {
    _cache?.clearDesiredFilter(_read, _courseId);
    super.dispose();
  }

  /// Switching a filter is a local re-filter of the cached rows; the cache fetches in the
  /// background only when those rows cannot prove the new view's first page.
  void _setRead(NotificationReadFilter read) {
    if (read == _read) return;
    setState(() => _read = read);
    final cache = _cacheNotifier;
    cache.setDesiredFilter(_read, _courseId);
    unawaited(cache.ensureFilter(_read, _courseId));
  }

  void _setCourse(String? courseId) {
    if (courseId == _courseId) return;
    setState(() => _courseId = courseId);
    final cache = _cacheNotifier;
    cache.setDesiredFilter(_read, _courseId);
    unawaited(cache.ensureFilter(_read, _courseId));
  }

  Future<void> _markAllRead() async {
    final l10n = AppLocalizations.of(context);
    final toaster = UToaster.of(context);
    setState(() => _markingAll = true);
    try {
      // Optimistic in the cache: every view and the dot settle before the request lands,
      // and the unread view needs no re-read to prove itself empty afterwards.
      await _cacheNotifier.markAllRead();
      if (mounted) toaster.show(l10n.notificationsAllRead, kind: UToastKind.success);
    } on Object catch (e) {
      if (mounted) toaster.show(ErrorCodeMapper.describe(context, e), kind: UToastKind.error);
    } finally {
      if (mounted) setState(() => _markingAll = false);
    }
  }

  void _open(AppNotification item) {
    final route = notificationRoute(item.link);
    // Optimistic: the row is read (or leaves the unread list) before the request lands; the
    // cache rolls it back and relights the dot if the request fails.
    if (item.isUnread) unawaited(_cacheNotifier.markRead(item));
    if (route == null) return;
    // A page of the shell itself is switched to; anything else opens above this list.
    if (route == Routes.study) {
      context.go(route);
    } else {
      unawaited(context.push(route));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // A different account signed in while the page is open: its cache was cleared, so enter
    // it as a first entry would. Live frames need no listener here; the cache applies them.
    ref.listen(authStateProvider.select((a) => a is SignedIn ? a.userId : null), (prev, next) {
      if (prev == next) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final cache = ref.read(notificationsCacheProvider(next).notifier);
        _cache = cache;
        cache.setDesiredFilter(_read, _courseId);
        unawaited(cache.enter());
      });
    });
    final userId = ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
    final hasUnread = ref.watch(hasUnreadNotificationsProvider(userId));
    final cacheState = ref.watch(notificationsCacheProvider(userId));
    final anyUnreadLoaded = cacheState.anyUnread;
    final courses = ref.watch(coursesProvider).value ?? const [];
    return UPage(
      title: Text(l10n.notificationsTitle),
      // Opened by its address or reloaded: no page underneath to go back to.
      leading: Navigator.of(context).canPop()
          ? null
          : UIconButton(
              key: const ValueKey('notifications-home'),
              tooltip: l10n.navHome,
              icon: AppIcons.house,
              onPressed: () => context.go(Routes.home),
            ),
      actions: [
        UButton.quiet(
          key: const ValueKey('notifications-mark-all-read'),
          compact: true,
          icon: AppIcons.checkCheck,
          label: Text(l10n.notificationsMarkAllRead),
          onPressed: _markingAll || !(hasUnread || anyUnreadLoaded) ? null : _markAllRead,
        ),
      ],
      onRefresh: () => _cacheNotifier.refresh(_read, _courseId),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                child: USegmented<NotificationReadFilter>(
                  key: const ValueKey('notifications-read-filter'),
                  expand: true,
                  showIcons: false,
                  selected: _read,
                  onChanged: _setRead,
                  segments: [
                    USegment(
                      key: const ValueKey('notifications-filter-all'),
                      value: NotificationReadFilter.all,
                      label: l10n.notificationsFilterAll,
                    ),
                    USegment(
                      key: const ValueKey('notifications-filter-unread'),
                      value: NotificationReadFilter.unread,
                      label: l10n.notificationsFilterUnread,
                    ),
                    USegment(
                      key: const ValueKey('notifications-filter-read'),
                      value: NotificationReadFilter.read,
                      label: l10n.notificationsFilterRead,
                    ),
                  ],
                ),
              ),
              if (courses.isNotEmpty)
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                  child: Row(
                    children: [
                      UChip(
                        key: const ValueKey('notifications-course-all'),
                        label: l10n.notificationsAllCourses,
                        selected: _courseId == null,
                        onSelected: (_) => _setCourse(null),
                      ),
                      for (final course in courses) ...[
                        const SizedBox(width: 8),
                        UChip(
                          key: ValueKey('notifications-course-${course.id}'),
                          label: course.title,
                          selected: _courseId == course.id,
                          onSelected: (on) => _setCourse(on ? course.id : null),
                        ),
                      ],
                    ],
                  ),
                ),
              Expanded(
                child: PagedListView<AppNotification>.external(
                  key: const ValueKey('notifications-list'),
                  items: cacheState.visible(_read, _courseId),
                  done: cacheState.isComplete(_read, _courseId),
                  loading: cacheState.isLoadingFor(_read, _courseId),
                  initialLoading: cacheState.isInitialLoadingFor(_read, _courseId),
                  error: cacheState.errorFor(_read, _courseId),
                  hasRowsInHand: cacheState.items.isNotEmpty,
                  // A filtered view is local rows: its short tail must not pull a page (and
                  // turn the filter switch into a request). Scrolling to the end still does.
                  autoLoadTail: _read == NotificationReadFilter.all && _courseId == null,
                  onLoadMore: () => unawaited(ref.read(notificationsCacheProvider(userId).notifier).loadMore(_read, _courseId)),
                  onRetry: () => unawaited(ref.read(notificationsCacheProvider(userId).notifier).retry(_read, _courseId)),
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  empty: EmptyView(
                    key: const ValueKey('notifications-empty'),
                    icon: AppIcons.bell,
                    message: switch (_read) {
                      NotificationReadFilter.all => l10n.notificationsEmpty,
                      NotificationReadFilter.unread => l10n.notificationsEmptyUnread,
                      NotificationReadFilter.read => l10n.notificationsEmptyRead,
                    },
                    hint: _read == NotificationReadFilter.all && _courseId == null ? l10n.notificationsEmptyHint : null,
                  ),
                  itemBuilder: (context, item) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _NotificationRow(item: item, onTap: () => _open(item)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotificationRow extends StatelessWidget {
  const _NotificationRow({required this.item, required this.onTap});
  final AppNotification item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final c = context.appColors;
    final unread = item.isUnread;
    final title = item.title.isNotEmpty ? item.title : (item.courseName ?? l10n.notificationsTitle);
    final meta = [
      if (item.courseName != null && item.courseName!.isNotEmpty) item.courseName!,
      dateTimeText(l10n, item.createdAt.toLocal()),
    ].join(' · ');
    return UObjectRow(
      key: ValueKey('notification-${item.id}'),
      onTap: onTap,
      threeLine: true,
      semanticLabel: unread ? '${l10n.notificationsFilterUnread} · $title' : title,
      leading: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // The course spine: a book's edge in the course color, the same height read or unread.
          Container(
            key: ValueKey('notification-spine-${item.id}'),
            width: 4,
            height: 44,
            decoration: BoxDecoration(color: courseSpineColor(context, item), borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(width: 10),
          // The unread dot keeps its slot when read, so titles never shift sideways.
          Container(
            key: ValueKey('notification-dot-${item.id}'),
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: unread ? c.accent : Colors.transparent, shape: BoxShape.circle),
          ),
        ],
      ),
      title: Text(title, style: unread ? theme.textTheme.bodyLarge!.strong(c.ink) : theme.textTheme.bodyLarge!.medium(c.inkSoft)),
      subtitle: Text([if (item.body.isNotEmpty) item.body, meta].join('\n')),
      trailing: notificationRoute(item.link) == null ? null : Icon(AppIcons.chevronRight, size: AppIconSize.md, color: c.muted),
    );
  }
}

/// The spine color of a notification row: the course color the server sent (hex or a palette
/// name), else a stable color derived from the course, so one course always reads as one color.
Color courseSpineColor(BuildContext context, AppNotification item) {
  final c = context.appColors;
  final raw = item.courseColor?.trim().toLowerCase();
  if (raw != null && raw.isNotEmpty) {
    final hex = raw.startsWith('#') ? raw.substring(1) : (raw.startsWith('0x') ? raw.substring(2) : raw);
    final value = int.tryParse(hex, radix: 16);
    if (value != null && (hex.length == 6 || hex.length == 8)) {
      return Color(hex.length == 6 ? 0xFF000000 | value : value);
    }
    final named = switch (raw) {
      'accent' || 'blue' || 'ink' => c.accent,
      'brick' || 'red' => c.brick,
      'success' || 'green' => c.success,
      'warning' || 'amber' || 'yellow' => c.warning,
      'caution' || 'orange' => c.caution,
      'info' => c.info,
      'danger' => c.danger,
      'purple' || 'violet' => const Color(0xFF6B5CA5),
      'teal' => const Color(0xFF2E7D74),
      'pink' => const Color(0xFFB0527A),
      _ => null,
    };
    if (named != null) return named;
  }
  final seed = item.courseId ?? item.courseName;
  if (seed == null || seed.isEmpty) return c.lineStrong;
  final palette = [c.accent, c.success, c.warning, c.caution, c.info, c.brick, const Color(0xFF6B5CA5), const Color(0xFF2E7D74)];
  var hash = 0;
  for (final unit in seed.codeUnits) {
    hash = (hash * 31 + unit) & 0x7fffffff;
  }
  return palette[hash % palette.length];
}
