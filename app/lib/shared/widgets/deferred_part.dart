import 'package:material_ui/material_ui.dart';

import '../../core/errors/error_code_mapper.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../ui/ui.dart';
import 'error_view.dart';

/// Parts of the App that are only fetched when they are used (Dart `deferred as`). On the Web each is its own file the
/// browser downloads on first use; in the native App `loadLibrary` finishes at once, so nothing waits.
///
/// [id] names the part: once one has loaded, later builds show it straight away, without a frame of loading.
class DeferredPart extends StatefulWidget {
  const DeferredPart({super.key, required this.id, required this.load, required this.builder, this.message, this.pageTitle});
  final String id;
  final Future<void> Function() load;
  final WidgetBuilder builder;

  /// What is being fetched, under the spinner (default: the exam protection).
  final String? message;

  /// For a whole page (a route): the title of the page the loading and any error are shown on.
  final String? pageTitle;

  /// Parts already loaded in this session.
  static final Set<String> _loaded = {};

  @visibleForTesting
  static bool isLoaded(String id) => _loaded.contains(id);

  @override
  State<DeferredPart> createState() => _DeferredPartState();
}

class _DeferredPartState extends State<DeferredPart> {
  Object? _error;

  bool get _ready => DeferredPart._loaded.contains(widget.id);

  @override
  void initState() {
    super.initState();
    if (!_ready) _start();
  }

  Future<void> _start() async {
    setState(() => _error = null);
    try {
      await widget.load();
      DeferredPart._loaded.add(widget.id);
      if (mounted) setState(() {});
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.builder(context);
    final error = _error;
    final body = error != null
        ? ErrorView(error: error, describe: ErrorCodeMapper.describe, onRetry: _start)
        : DeferredLoading(key: const ValueKey('deferred-loading'), message: widget.message);
    final title = widget.pageTitle;
    return title == null ? body : UPage(title: Text(title), body: body);
  }
}

/// The loading animation of a [DeferredPart]: a shield, a spinner and a line saying what is coming. It fades in after
/// a moment, so a part that arrives quickly never flashes it.
class DeferredLoading extends StatefulWidget {
  const DeferredLoading({super.key, this.message});
  final String? message;

  @override
  State<DeferredLoading> createState() => _DeferredLoadingState();
}

class _DeferredLoadingState extends State<DeferredLoading> {
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    Future<void>.delayed(const Duration(milliseconds: 150), () {
      if (mounted) setState(() => _shown = true);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final message = widget.message ?? AppLocalizations.of(context).deferredLoadingSecurity;
    return Center(
      child: AnimatedOpacity(
        opacity: _shown ? 1 : 0,
        duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 250),
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 64,
                height: 64,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    USpinner(size: 64, strokeWidth: 3, semanticLabel: message),
                    Icon(AppIcons.shieldCheck, size: 28, color: theme.colorScheme.primary),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(message, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}
