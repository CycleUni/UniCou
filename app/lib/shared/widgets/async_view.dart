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
  });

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
    // `when` keeps showing the previous data while a refresh is in flight (skipLoadingOnRefresh).
    return value.when(
      // Empty and error fill the space scrollably, so a surrounding pull-to-refresh still works.
      data: (v) => (isEmpty?.call(v) ?? false) ? FillScrollable(child: empty ?? const EmptyView(message: '')) : data(v),
      error: (e, _) => FillScrollable(
        child: ErrorView(error: e, onRetry: onRetry, describe: describeError, subject: errorSubject),
      ),
      loading: () => loading ?? const ULoading(),
    );
  }
}
