import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../ui/ui.dart';
import 'empty_view.dart';
import 'error_view.dart';
import 'fill_scrollable.dart';

/// The four UI states of every screen (SDD §16.10): loading, empty, error, data.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({
    super.key,
    required this.value,
    required this.data,
    this.isEmpty,
    this.empty,
    this.loading,
    this.onRetry,
    this.describeError,
    this.errorSubject,
  }) : _sliver = false;

  /// The same as a sliver, under the head of a [UHeadBody]: [data] gives a sliver, the other views are plain widgets.
  const AsyncView.sliver({
    super.key,
    required this.value,
    required this.data,
    this.isEmpty,
    this.empty,
    this.loading,
    this.onRetry,
    this.describeError,
    this.errorSubject,
  }) : _sliver = true;

  final bool _sliver;

  final AsyncValue<T> value;
  final Widget Function(T data) data;

  /// When given and true for the data, [empty] is shown instead of [data].
  final bool Function(T data)? isEmpty;
  final Widget? empty;
  final Widget? loading;
  final VoidCallback? onRetry;
  final String Function(BuildContext, Object)? describeError;

  /// See [ErrorView.subject].
  final String? errorSubject;

  @override
  Widget build(BuildContext context) {
    // Empty and error fill the space scrollably, so a surrounding pull-to-refresh still works.
    Widget fill(Widget child) => _sliver ? UFillSliver(child: child) : FillScrollable(child: child);
    final loading = this.loading ?? const ULoading();
    // `when` keeps showing the previous data while a refresh is in flight (skipLoadingOnRefresh).
    return value.when(
      data: (v) => (isEmpty?.call(v) ?? false) ? fill(empty ?? const EmptyView(message: '')) : data(v),
      error: (e, _) => fill(ErrorView(error: e, onRetry: onRetry, describe: describeError, subject: errorSubject)),
      loading: () => _sliver ? UFillSliver(child: loading) : loading,
    );
  }
}
