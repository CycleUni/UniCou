import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/network/retry_policy.dart';
import '../../core/theme/app_icons.dart';
import '../../core/time/clock.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import '../../shared/uploads/upload_repository.dart';
import '../../shared/widgets/decode_size.dart';
import 'media_viewer.dart';

/// Container-scoped LRU cache for signed URL hints and downloaded media bytes, cleared on user change.
class _MediaMemoryCache {
  static const _maxUrlHints = 256;
  static const _maxEntries = 64;
  static const _maxTotalBytes = 16 * 1024 * 1024;
  static const _maxSingleBytes = 4 * 1024 * 1024;

  final Map<String, ({String url, DateTime? until})> _urlHints = {};
  final Map<String, Uint8List> _bytes = {};
  int _totalBytes = 0;

  /// [until]: when the address stops working, if that is known.
  void registerUrlHint(String fileId, String? url, {DateTime? until}) {
    if (url == null || url.isEmpty) return;
    _urlHints.remove(fileId);
    _urlHints[fileId] = (url: url, until: until);
    if (_urlHints.length > _maxUrlHints) _urlHints.remove(_urlHints.keys.first);
  }

  /// The address, unless it is known to have ended: asking with an old one would only cost a request more.
  String? urlHintFor(String fileId, DateTime now) {
    final hint = _urlHints[fileId];
    return hint == null || (hint.until?.isBefore(now) ?? false) ? null : hint.url;
  }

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

void _remember(_MediaMemoryCache cache, SignedUrls signed, DateTime now) {
  // A little early: a request takes time to arrive.
  final until = now.add(signed.life - const Duration(seconds: 10));
  signed.urls.forEach((fileId, url) => cache.registerUrlHint(fileId, url, until: until));
}

/// Addresses that came with something else (a question set): the pictures are then loaded without asking for one each.
void rememberMediaUrls(Ref ref, SignedUrls signed) => _remember(ref.read(_mediaMemoryCacheProvider), signed, ref.read(clockProvider)());

/// The bytes behind the address that is remembered for [fileId]; null when there is none or it does not work any more (the server
/// answers 404 for a link that has ended), and then a new one is to be asked for.
Future<Uint8List?> _fromHint(Ref ref, _MediaMemoryCache cache, UploadRepository repo, String fileId) async {
  final hint = cache.urlHintFor(fileId, ref.read(clockProvider)());
  if (hint == null) return null;
  try {
    return await repo.fetchUrl(hint);
  } on AppError catch (e) {
    if (e.status != 401 && e.status != 403 && e.status != 404) rethrow;
    cache.dropUrlHint(fileId);
    return null;
  }
}

/// These pictures are not to be seen again (an exam that keeps its questions): nothing of them stays in memory.
void forgetMedia(WidgetRef ref, Iterable<String> fileIds) {
  if (fileIds.isEmpty) return;
  final cache = ref.read(_mediaMemoryCacheProvider);
  fileIds.forEach(cache.drop);
  // Decoded pictures are known there by their bytes, not by file.
  PaintingBinding.instance.imageCache.clear();
}

/// Whether a tap may bring a picture that failed with [error]. Not one that is not there or not this person's.
bool _mayLoadLater(Object? error) => error is AppError && (isTransient(error) || (error.status ?? 0) >= 500);

/// The app's own policy ([appRetry]), but "too many requests" is waited out for up to a minute, which is the limit's window: the
/// pages of an exam load all their pictures at once, and nothing else would ask for the ones refused.
Duration? _retryPicture(int count, Object error) {
  final asked = error is AppError && error.isThrottled ? error.retryAfter : null;
  if (asked == null || asked <= autoRetryMaxWait) return appRetry(count, error);
  final again = count < autoRetryDelays.length && asked <= const Duration(minutes: 1) && autoRetryAllowed();
  return again ? withJitter(asked) : null;
}

/// Bytes of an uploaded image keyed by [fileId] so different widgets for the same file share one request.
/// Tried again by itself ([_retryPicture]), then on a tap ([MediaReload]).
final mediaBytesProvider = FutureProvider.autoDispose.family<Uint8List, String>((ref, fileId) async {
  final cache = ref.watch(_mediaMemoryCacheProvider);
  final cached = cache.getBytes(fileId);
  if (cached != null) return cached;

  final repo = ref.watch(uploadRepositoryProvider);
  final data = await _fromHint(ref, cache, repo, fileId) ?? await repo.download(fileId);
  cache.putBytes(fileId, data);
  return data;
}, retry: _retryPicture);

/// A picture of a shared question set, which only its link opens. Kept like the others: the server limits how often a
/// picture is asked for, and a long list builds its rows again while scrolling.
final sharedMediaBytesProvider = FutureProvider.autoDispose.family<Uint8List, ({String token, String fileId})>((ref, at) async {
  final cache = ref.watch(_mediaMemoryCacheProvider);
  final cached = cache.getBytes(at.fileId);
  if (cached != null) return cached;
  final repo = ref.watch(uploadRepositoryProvider);
  final now = ref.read(clockProvider);
  // The address is kept too: a picture too big for the cache is read again without asking the link for another.
  var data = await _fromHint(ref, cache, repo, at.fileId);
  if (data == null) {
    final signed = await repo.sharedPictureUrl(at.token, at.fileId);
    _remember(cache, signed, now());
    data = await repo.fetchUrl(signed.urls[at.fileId]!);
  }
  cache.putBytes(at.fileId, data);
  return data;
}, retry: _retryPicture);

/// In place of a picture that did not load, once it is not tried by itself any more: a tap loads it.
class MediaReload extends StatelessWidget {
  const MediaReload({super.key, required this.fileId, required this.onTap, this.height = 160, this.label});

  final String fileId;
  final double height;
  final VoidCallback onTap;

  /// What the picture shows, for a screen reader.
  final String? label;

  /// Whether the picture of [bytes] failed for good, in a way that a tap may mend.
  static bool offeredFor(AsyncValue<Uint8List> bytes) => !bytes.isLoading && _mayLoadLater(bytes.error);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final large = height >= 96;
    return UTappable(
      key: ValueKey('media-reload-$fileId'),
      onTap: onTap,
      tooltip: large ? null : l10n.mediaReload,
      semanticLabel: '${label ?? l10n.mediaImageLabel}: ${l10n.mediaReload}',
      excludeChildSemantics: true,
      builder: (_, _) => Container(
        height: height,
        width: height,
        padding: large ? const EdgeInsets.all(8) : null,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(AppRadius.card)),
        child: large
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(AppIcons.refreshCw, color: scheme.onSurfaceVariant),
                  const SizedBox(height: 4),
                  Flexible(
                    child: Text(
                      l10n.mediaReload,
                      textAlign: TextAlign.center,
                      overflow: TextOverflow.ellipsis,
                      maxLines: 3,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                ],
              )
            : Icon(AppIcons.refreshCw, size: 20, color: scheme.onSurfaceVariant),
      ),
    );
  }
}

/// An uploaded image (question / option media, image answers), loaded through the authorised download path.
class MediaImage extends ConsumerWidget {
  const MediaImage({
    super.key,
    required this.fileId,
    this.url,
    this.height = 160,
    this.wide = false,
    this.onTap,
    this.label,
    this.expired = false,
    this.shareToken,
  });

  final String fileId;
  final String? url;
  final double height;

  /// Takes the whole width: the picture stands whole in the middle of it.
  final bool wide;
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
    final provider = token == null ? mediaBytesProvider(fileId) : sharedMediaBytesProvider((token: token, fileId: fileId));
    final bytes = ref.watch(provider);
    if (MediaReload.offeredFor(bytes)) {
      return MediaReload(fileId: fileId, height: height, label: label, onTap: () => ref.invalidate(provider));
    }
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      height: height,
      width: wide ? double.infinity : height,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
      child: bytes.isLoading ? const USpinner(size: 20, strokeWidth: 2) : Icon(AppIcons.imageOff, color: scheme.outline),
    );
    final data = bytes.value;
    final alt = label ?? AppLocalizations.of(context).mediaImageLabel;
    final picture = data == null || data.isEmpty
        ? placeholder
        : ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              data,
              height: height,
              width: wide ? double.infinity : null,
              cacheHeight: decodePixels(context, height),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => placeholder,
            ),
          );
    return Zoomable(
      data: data,
      label: alt,
      builder: (context, open) {
        final enlarges = onTap == null && open != null;
        final small = height < 80;
        return Semantics(
          image: true,
          label: alt,
          hint: enlarges ? AppLocalizations.of(context).mediaZoom : null,
          child: UTappable(
            key: ValueKey('media-$fileId'),
            onTap: onTap ?? open,
            builder: (_, _) => enlarges
                ? Stack(
                    children: [
                      picture,
                      PositionedDirectional(
                        end: small ? 2 : 6,
                        bottom: small ? 2 : 6,
                        child: ZoomMark(small: small),
                      ),
                    ],
                  )
                : picture,
          ),
        );
      },
    );
  }
}
