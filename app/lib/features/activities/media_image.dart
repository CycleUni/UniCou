import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/widgets/decode_size.dart';

/// Container-scoped LRU cache for signed URL hints and downloaded media bytes, cleared on user change.
class _MediaMemoryCache {
  static const _maxUrlHints = 256;
  static const _maxEntries = 64;
  static const _maxTotalBytes = 16 * 1024 * 1024;
  static const _maxSingleBytes = 4 * 1024 * 1024;

  final Map<String, String> _urlHints = {};
  final Map<String, Uint8List> _bytes = {};
  int _totalBytes = 0;

  void registerUrlHint(String fileId, String? url) {
    if (url == null || url.isEmpty) return;
    _urlHints.remove(fileId);
    _urlHints[fileId] = url;
    if (_urlHints.length > _maxUrlHints) _urlHints.remove(_urlHints.keys.first);
  }

  String? urlHintFor(String fileId) => _urlHints[fileId];

  void dropUrlHint(String fileId) => _urlHints.remove(fileId);

  void drop(String fileId) {
    _urlHints.remove(fileId);
    _totalBytes -= _bytes.remove(fileId)?.length ?? 0;
  }

  Uint8List? getBytes(String fileId) {
    final hit = _bytes.remove(fileId);
    if (hit == null) return null;
    _bytes[fileId] = hit;
    return hit;
  }

  void putBytes(String fileId, Uint8List data) {
    if (data.isEmpty || data.length > _maxSingleBytes) return;
    final prev = _bytes.remove(fileId);
    if (prev != null) _totalBytes -= prev.length;
    _bytes[fileId] = data;
    _totalBytes += data.length;
    while (_bytes.length > _maxEntries || _totalBytes > _maxTotalBytes) {
      final evicted = _bytes.remove(_bytes.keys.first)!;
      _totalBytes -= evicted.length;
    }
  }
}

final _mediaMemoryCacheProvider = Provider<_MediaMemoryCache>((ref) {
  ref.watch(authStateProvider.select((a) => a is SignedIn ? a.userId : null));
  return _MediaMemoryCache();
});

/// These pictures are not to be seen again (an exam that keeps its questions): nothing of them stays in memory.
void forgetMedia(WidgetRef ref, Iterable<String> fileIds) {
  if (fileIds.isEmpty) return;
  final cache = ref.read(_mediaMemoryCacheProvider);
  fileIds.forEach(cache.drop);
  // Decoded pictures are known there by their bytes, not by file.
  PaintingBinding.instance.imageCache.clear();
}

/// Bytes of an uploaded image keyed by [fileId] so different widgets for the same file share one request.
/// No automatic retry: a missing / expired file stays a placeholder instead of hammering the server.
final mediaBytesProvider = FutureProvider.autoDispose.family<Uint8List, String>((ref, fileId) async {
  final cache = ref.watch(_mediaMemoryCacheProvider);
  final cached = cache.getBytes(fileId);
  if (cached != null) return cached;

  final repo = ref.watch(uploadRepositoryProvider);
  final hint = cache.urlHintFor(fileId);
  Uint8List data;
  if (hint != null) {
    try {
      data = await repo.fetchUrl(hint);
    } on AppError catch (e) {
      if (e.status != 401 && e.status != 403) rethrow;
      cache.dropUrlHint(fileId);
      data = await repo.download(fileId);
    }
  } else {
    data = await repo.download(fileId);
  }
  cache.putBytes(fileId, data);
  return data;
}, retry: (_, _) => null);

/// A picture of a shared question set, which only its link opens. Kept like the others: the server limits how often a
/// picture is asked for, and a long list builds its rows again while scrolling.
final sharedMediaBytesProvider = FutureProvider.autoDispose.family<Uint8List, ({String token, String fileId})>((ref, at) async {
  final cache = ref.watch(_mediaMemoryCacheProvider);
  final cached = cache.getBytes(at.fileId);
  if (cached != null) return cached;
  final repo = ref.watch(uploadRepositoryProvider);
  // The address is kept too: a picture too big for the cache is read again without asking the link for another.
  Uint8List? data;
  final hint = cache.urlHintFor(at.fileId);
  if (hint != null) {
    try {
      data = await repo.fetchUrl(hint);
    } on AppError catch (e) {
      if (e.status != 401 && e.status != 403) rethrow;
      cache.dropUrlHint(at.fileId);
    }
  }
  if (data == null) {
    final url = await repo.sharedPictureUrl(at.token, at.fileId);
    cache.registerUrlHint(at.fileId, url);
    data = await repo.fetchUrl(url);
  }
  cache.putBytes(at.fileId, data);
  return data;
}, retry: (_, _) => null);

/// An uploaded image (question / option media, image answers), loaded through the authorised download path.
class MediaImage extends ConsumerWidget {
  const MediaImage({
    super.key,
    required this.fileId,
    this.url,
    this.height = 160,
    this.onTap,
    this.label,
    this.expired = false,
    this.shareToken,
  });

  final String fileId;
  final String? url;
  final double height;
  final VoidCallback? onTap;

  /// Alternative text for a screen reader: what the image shows in context (for example the question or the
  /// option it belongs to). Callers with that context pass it; without one the image is announced with the
  /// generic localised label, never with no label at all.
  final String? label;

  /// A photo answer past its retention period (SDD §12.6): says so instead of asking the server for it.
  final bool expired;

  /// Set for a picture of somebody else's shared question set.
  final String? shareToken;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (expired) {
      final muted = Theme.of(context).colorScheme.onSurfaceVariant;
      return Row(
        key: ValueKey('media-expired-$fileId'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(AppIcons.imageOff, size: 20, color: muted),
          const SizedBox(width: 8),
          Flexible(
            child: Text(AppLocalizations.of(context).mediaExpired, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: muted)),
          ),
        ],
      );
    }
    ref.read(_mediaMemoryCacheProvider).registerUrlHint(fileId, url);
    final token = shareToken;
    final bytes = ref.watch(token == null ? mediaBytesProvider(fileId) : sharedMediaBytesProvider((token: token, fileId: fileId)));
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      height: height,
      width: height,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: bytes.isLoading ? const USpinner(size: 20, strokeWidth: 2) : Icon(AppIcons.imageOff, color: scheme.outline),
    );
    final data = bytes.value;
    final alt = label ?? AppLocalizations.of(context).mediaImageLabel;
    final child = data == null || data.isEmpty
        ? placeholder
        : ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              data,
              height: height,
              cacheHeight: decodePixels(context, height),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => placeholder,
            ),
          );
    final tap = onTap ?? (data == null || data.isEmpty ? null : () => _showFull(context, data, alt));
    return Semantics(
      image: true,
      label: alt,
      child: UTappable(key: ValueKey('media-$fileId'), onTap: tap, builder: (_, _) => child),
    );
  }

  static void _showFull(BuildContext context, Uint8List data, String alt) => showUDialog<void>(
    context: context,
    builder: (context) => UDialog(
      contentPadding: EdgeInsets.zero,
      content: InteractiveViewer(
        child: Semantics(
          image: true,
          label: alt,
          child: Image.memory(
            data,
            cacheWidth: decodePixels(context, MediaQuery.sizeOf(context).width),
            fit: BoxFit.contain,
            errorBuilder: (_, _, _) => const SizedBox.shrink(),
          ),
        ),
      ),
    ),
  );
}
