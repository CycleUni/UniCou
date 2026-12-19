import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import '../widgets/error_view.dart';
import '../widgets/skeleton.dart';

/// One cursor page (`{results, next_cursor}`, SDD §9.1).
class Page<T> {
  const Page(this.items, this.nextCursor);

  factory Page.fromJson(Map<String, dynamic> j, T Function(Map<String, dynamic>) item) => Page([
    for (final r in (j['results'] as List<dynamic>? ?? const [])) item(Map<String, dynamic>.from(r as Map)),
  ], j['next_cursor'] as String?);

  final List<T> items;
  final String? nextCursor;
}

typedef PageFetcher<T> = Future<Page<T>> Function(String? cursor);

/// Accumulates cursor pages. One request in flight at a time; a failed page can be retried.
class PagedController<T> extends ChangeNotifier {
  PagedController(this._fetch);

  PageFetcher<T> _fetch;
  final List<T> items = [];
  String? _cursor;
  bool _started = false;
  bool loading = false;
  Object? error;
  int _generation = 0;

  bool get done => _started && _cursor == null;
  bool get isInitialLoad => !_started || (items.isEmpty && loading);

  /// Swap the query (e.g. a filter changed) and start over.
  Future<void> setFetcher(PageFetcher<T> fetch) {
    _fetch = fetch;
    return reload();
  }

  Future<void> reload() {
    _generation++;
    items.clear();
    _cursor = null;
    _started = false;
    error = null;
    loading = false;
    _inFlight = null;
    return loadMore();
  }

  /// Reads the list again WITHOUT blanking it (a live update): fetches as many rows as are loaded now (at least one page) and
  /// swaps them in at once, so the list never shows a skeleton and the scroll position stays. Returns how many rows are new and
  /// how many are gone (by [idOf]); null when the read failed (the old rows stay) or was overtaken by a [reload].
  Future<({int added, int removed})?> refresh(Object Function(T) idOf) async {
    if (!_started) {
      await reload();
      return null;
    }
    final gen = ++_generation;
    final want = items.length;
    loading = false;
    _inFlight = null;
    final fresh = <T>[];
    String? cursor;
    try {
      do {
        final page = await _fetch(cursor);
        if (gen != _generation) return null;
        fresh.addAll(page.items);
        cursor = page.nextCursor;
      } while (cursor != null && fresh.length < want);
    } on Object {
      return null;
    }
    final before = {for (final x in items) idOf(x)};
    final after = {for (final x in fresh) idOf(x)};
    items
      ..clear()
      ..addAll(fresh);
    _cursor = cursor;
    error = null;
    notifyListeners();
    return (added: after.difference(before).length, removed: before.difference(after).length);
  }

  /// The page being fetched: a second caller waits for it (a loop such as [loadAll] would otherwise spin).
  Future<void>? _inFlight;

  Future<void> loadMore() {
    if (done) return Future.value();
    if (loading) return _inFlight ?? Future.value();
    return _inFlight = _load();
  }

  Future<void> _load() async {
    final gen = _generation;
    loading = true;
    error = null;
    notifyListeners();
    try {
      final page = await _fetch(_cursor);
      if (gen != _generation) return;
      items.addAll(page.items);
      _cursor = page.nextCursor;
      _started = true;
    } on Object catch (e) {
      if (gen != _generation) return;
      error = e;
    } finally {
      if (gen == _generation) {
        loading = false;
        notifyListeners();
      }
    }
  }

  /// Loads every remaining page (used when searching the loaded rows of a small list such as a roster).
  Future<void> loadAll() async {
    while (!done && error == null) {
      await loadMore();
    }
  }

  /// Replace loaded rows in place (e.g. with a server response after an edit).
  void replaceWhere(bool Function(T) test, T value) {
    for (var i = 0; i < items.length; i++) {
      if (test(items[i])) items[i] = value;
    }
    notifyListeners();
  }

  void removeWhere(bool Function(T) test) {
    items.removeWhere(test);
    notifyListeners();
  }

  /// Add a row that a push announced (e.g. an activity that just opened) at [index].
  void insert(int index, T value) {
    items.insert(index, value);
    notifyListeners();
  }
}

/// Infinite-scroll list over a [PagedController]: skeleton, empty, error (first page: full ErrorView;
/// later pages: a retry row), data.
class PagedListView<T> extends StatelessWidget {
  const PagedListView({
    super.key,
    required this.controller,
    required this.itemBuilder,
    required this.empty,
    this.filter,
    this.header,
    this.padding = const EdgeInsets.only(bottom: 88),
    this.scroll,
  });

  final PagedController<T> controller;
  final Widget Function(BuildContext, T) itemBuilder;
  final Widget empty;

  /// Client-side filter over loaded rows.
  final bool Function(T)? filter;

  /// Scrolls with the rows, above the first one (not shown with the empty or error views).
  final Widget? header;
  final EdgeInsets padding;

  /// The list's scroll controller, for a screen that wants to know whether the reader is at the top.
  final ScrollController? scroll;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final c = controller;
        if (c.isInitialLoad && c.error == null) return const SkeletonList(count: 5, itemHeight: 64);
        if (c.items.isEmpty && c.error != null) {
          return ErrorView(error: c.error!, onRetry: c.reload, describe: ErrorCodeMapper.describe);
        }
        final rows = filter == null ? c.items : c.items.where(filter!).toList();
        if (rows.isEmpty && c.done) return empty;
        final tail = !c.done || c.error != null;
        return NotificationListener<ScrollNotification>(
          onNotification: (n) {
            if (n.metrics.extentAfter < 400 && c.error == null) c.loadMore();
            return false;
          },
          child: ListView.builder(
            controller: scroll,
            padding: padding,
            itemCount: rows.length + (tail ? 1 : 0) + (header == null ? 0 : 1),
            itemBuilder: (context, index) {
              if (header != null && index == 0) return header!;
              final i = header == null ? index : index - 1;
              if (i < rows.length) return itemBuilder(context, rows[i]);
              if (c.error != null) {
                return URow(
                  key: const ValueKey('page-error'),
                  leading: const Icon(AppIcons.circleAlert),
                  title: Text(ErrorCodeMapper.describe(context, c.error!)),
                  trailing: UIconButton(icon: AppIcons.refreshCw, tooltip: AppLocalizations.of(context).retry, onPressed: c.loadMore),
                );
              }
              // Reaching the end of a short first page also pulls the next one.
              WidgetsBinding.instance.addPostFrameCallback((_) => c.loadMore());
              return const ULoading(padding: EdgeInsets.all(16));
            },
          ),
        );
      },
    );
  }
}
