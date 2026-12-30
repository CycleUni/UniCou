import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../paper/rule_divider.dart';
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

  bool get done => _started && _cursor == null && !_replaceNext;

  /// There is nothing at all: the empty view shows.
  bool get isEmpty => done && items.isEmpty && !loading && error == null;
  bool get isInitialLoad => !_started || (items.isEmpty && loading);

  /// A reload is fetching its first page while the previous rows stay on screen.
  bool get refreshing => loading && items.isNotEmpty;

  /// The next fetched page replaces [items] instead of appending (a reload keeping its old rows).
  bool _replaceNext = false;

  /// Swap the query (e.g. a filter changed) and start over: the old query's rows do not stay.
  Future<void> setFetcher(PageFetcher<T> fetch) {
    _fetch = fetch;
    return reload(keepItems: false);
  }

  /// Re-read from the first page. By default the loaded rows stay visible while it fetches (no
  /// skeleton flash, no list jumping under the finger) and are replaced when the page lands; a
  /// failed reload keeps them and offers the retry row. [keepItems] false clears at once (a new
  /// query, via [setFetcher]).
  Future<void> reload({bool keepItems = true}) {
    _generation++;
    if (!keepItems) items.clear();
    _replaceNext = true;
    _cursor = null;
    _started = items.isNotEmpty;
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

  /// The refresh command: like [refresh], and a failure shows in the list (the old rows stay, with the retry row).
  Future<void> reread() {
    if (!_started || error != null) return reload();
    _generation++;
    loading = true;
    // Whoever asks for more meanwhile (a search pulling every page) waits for this read.
    return _inFlight = _reread(_generation);
  }

  Future<void> _reread(int gen) async {
    final want = items.length;
    final fresh = <T>[];
    String? cursor;
    try {
      do {
        final page = await _fetch(cursor);
        if (gen != _generation) return;
        fresh.addAll(page.items);
        cursor = page.nextCursor;
      } while (cursor != null && fresh.length < want);
      items
        ..clear()
        ..addAll(fresh);
      _cursor = cursor;
      _replaceNext = false;
    } on Object catch (e) {
      if (gen != _generation) return;
      error = e;
      _cursor = null;
      _replaceNext = true;
    }
    loading = false;
    notifyListeners();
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
      if (_replaceNext) {
        items
          ..clear()
          ..addAll(page.items);
        _replaceNext = false;
      } else {
        items.addAll(page.items);
      }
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

  /// Optimistic insert from a create response: replace the row [test] matches, else insert at
  /// [index] (the head by default, where a just-created row belongs in a newest-first list).
  void insertOrReplace(bool Function(T) test, T value, {int index = 0}) {
    final i = items.indexWhere(test);
    if (i >= 0) {
      items[i] = value;
    } else {
      items.insert(index.clamp(0, items.length), value);
    }
    notifyListeners();
  }
}

/// Infinite-scroll list over a [PagedController]: skeleton, empty, error (first page: full ErrorView;
/// later pages: a retry row), data.
///
/// [PagedListView.external] is the same list over rows a cache already holds (the local-filter
/// pattern): the caller keeps the loaded superset, filters it in memory when a filter chip
/// changes, and hands this view the visible rows plus whether that view is complete ([done]),
/// still loading, or failed. Switching filters then makes no request of its own; [onLoadMore]
/// (scrolling to the end) is the only way the view asks for more, and the caller decides whether
/// that pages the superset or the filtered query. With [autoLoadTail] false the tail does not
/// pull the next page merely for being visible — a short filtered view must not turn a filter
/// switch into a request — so the list stays scrollable (a drag past the end still loads more)
/// and the tail only shows progress or the retry row.
class PagedListView<T> extends StatelessWidget {
  const PagedListView({
    super.key,
    required PagedController<T> this.controller,
    required this.itemBuilder,
    required this.empty,
    this.filter,
    this.head,
    this.emptyHead,
    this.width,
    this.padding = const EdgeInsets.only(bottom: 88),
    this.ruled = false,
    this.scroll,
  }) : items = null,
       done = false,
       loading = false,
       initialLoading = false,
       error = null,
       onLoadMore = null,
       onRetry = null,
       autoLoadTail = true,
       hasRowsInHand = false;

  const PagedListView.external({
    super.key,
    required List<T> this.items,
    required this.done,
    required this.loading,
    this.initialLoading = false,
    this.error,
    required this.onLoadMore,
    this.onRetry,
    this.autoLoadTail = true,
    this.hasRowsInHand = false,
    required this.itemBuilder,
    required this.empty,
    this.head,
    this.emptyHead,
    this.width,
    this.padding = const EdgeInsets.only(bottom: 88),
    this.ruled = false,
  }) : controller = null,
       scroll = null,
       filter = null;

  final PagedController<T>? controller;

  /// Visible rows of [PagedListView.external] (already filtered by the caller).
  final List<T>? items;

  /// External only: the visible rows are the whole view, so an empty view may say so.
  final bool done;

  /// External only: a page this view is waiting for is in flight.
  final bool loading;

  /// External only: nothing has loaded yet, so the skeleton stands in for the rows.
  final bool initialLoading;

  /// External only: the last page this view asked for failed.
  final Object? error;

  /// External only: the reader reached the end; fetch the next page.
  final VoidCallback? onLoadMore;

  /// External only: retry after [error] (defaults to [onLoadMore]).
  final VoidCallback? onRetry;

  /// Whether a visible tail pulls the next page by itself. False for locally filtered views,
  /// where a short result would otherwise fetch on every filter switch.
  final bool autoLoadTail;

  /// External only: the cache holds rows outside this view, so a failed page is a retry
  /// row under the (possibly empty) view, not a full error replacing it.
  final bool hasRowsInHand;

  final Widget Function(BuildContext, T) itemBuilder;
  final Widget empty;

  /// Client-side filter over loaded rows.
  final bool Function(T)? filter;

  /// The page's tools above the rows. They scroll with them ([UHeadBody]), and stay with the skeleton, empty and error views.
  final Widget? head;

  /// [head] while [empty] shows: without the button that view offers, so that no action is on the screen twice. Null: the same head.
  final Widget? emptyHead;

  /// See [UHeadBody.width].
  final PageWidth? width;
  final EdgeInsets padding;

  /// The rows are [UListRow]s: the list draws the line above the first one, and loads as hairline rows.
  final bool ruled;

  /// The list's scroll controller, for a screen that wants to know whether the reader is at the top.
  final ScrollController? scroll;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c == null) {
      return _list(
        context,
        rows: items!,
        done: done,
        loading: loading,
        initialLoading: initialLoading,
        error: error,
        loadMore: onLoadMore!,
        retry: onRetry ?? onLoadMore!,
        // The cache's loadMore refuses while its error stands; the retry row must clear it.
        tailRetry: onRetry ?? onLoadMore!,
        hasRowsInHand: hasRowsInHand,
      );
    }
    return URefreshable(
      onRefresh: () async {
        await c.reread();
        // A filter over the loaded rows needs them all.
        if (filter != null) await c.loadAll();
      },
      child: ListenableBuilder(
        listenable: c,
        builder: (context, _) => _list(
          context,
          rows: filter == null ? c.items : c.items.where(filter!).toList(),
          done: c.done,
          loading: c.loading,
          initialLoading: c.isInitialLoad,
          error: c.error,
          loadMore: c.loadMore,
          retry: c.reload,
          tailRetry: c.loadMore,
          // The full error view is for a first page that never landed; a controller with rows
          // in hand keeps them and offers the retry row instead.
          hasRowsInHand: c.items.isNotEmpty,
        ),
      ),
    );
  }

  Widget _list(
    BuildContext context, {
    required List<T> rows,
    required bool done,
    required bool loading,
    required bool initialLoading,
    required Object? error,
    required VoidCallback loadMore,
    required VoidCallback retry,
    required VoidCallback tailRetry,
    bool hasRowsInHand = false,
  }) {
    // 80 matches a title+subtitle UObjectRow, so rows do not jump taller when data lands.
    final state = initialLoading && error == null
        ? SkeletonList(count: 5, itemHeight: 80, ruled: ruled)
        : rows.isEmpty && !hasRowsInHand && error != null
        ? ErrorView(error: error, onRetry: retry, describe: ErrorCodeMapper.describe)
        : rows.isEmpty && done
        ? empty
        : null;
    final head = identical(state, empty) ? emptyHead ?? this.head : this.head;
    if (state != null && head == null) return state;
    final tail = !done || error != null;
    // Lists whose rows carry their own 16px margin have padding zero here.
    final inset = padding.left == 0 ? 16.0 : 0.0;
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        // Not a strip that scrolls sideways in the head or in a row.
        if (state == null && n.depth == 0 && n.metrics.extentAfter < 400 && error == null) loadMore();
        return false;
      },
      child: UHeadBody(
        controller: scroll,
        // A short locally filtered view cannot scroll, so it could never ask for the next
        // page: keep it draggable and let the overscroll reach the listener above.
        physics: autoLoadTail ? null : const AlwaysScrollableScrollPhysics(),
        head: head,
        width: width,
        slivers: [
          if (state != null)
            UFillSliver(child: state)
          else
            SliverPadding(
              padding: padding,
              sliver: SliverList.builder(
                itemCount: rows.length + (tail ? 1 : 0),
                itemBuilder: (context, i) {
                  if (i < rows.length) {
                    final row = itemBuilder(context, rows[i]);
                    if (!ruled || i > 0) return row;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RuleDivider(indent: inset, endIndent: inset),
                        row,
                      ],
                    );
                  }
                  if (error != null) {
                    // The card takes the rows' own margin, so that it is not flush with the screen edge, and keeps clear of the last line.
                    return Padding(
                      padding: EdgeInsets.fromLTRB(inset, ruled ? 12 : 0, inset, 12),
                      child: UObjectRow(
                        key: const ValueKey('page-error'),
                        leading: const Icon(AppIcons.circleAlert),
                        title: Text(ErrorCodeMapper.describe(context, error)),
                        trailing: UIconButton(icon: AppIcons.refreshCw, tooltip: AppLocalizations.of(context).retry, onPressed: tailRetry),
                      ),
                    );
                  }
                  if (!loading && !autoLoadTail) {
                    // More may exist beyond the local rows, but pulling it is the reader's scroll,
                    // not this tail's visibility (see [autoLoadTail]).
                    return const SizedBox(height: 16);
                  }
                  // Reaching the end of a short first page also pulls the next one.
                  if (autoLoadTail) WidgetsBinding.instance.addPostFrameCallback((_) => loadMore());
                  return const ULoading(padding: EdgeInsets.all(16));
                },
              ),
            ),
        ],
      ),
    );
  }
}
