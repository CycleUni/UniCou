import 'package:material_ui/material_ui.dart';

import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/ui/ui.dart';
import 'hotspot.dart';
import 'hotspot_view.dart';

/// The region sizes offered, as half the width of a region in image widths.
const _sizes = [0.04, 0.08, 0.15];
const _tolerances = [0.0, 0.02, 0.05];

/// Marking the correct regions of a hotspot item: pick a shape and a size, then tap the picture.
class HotspotEditor extends StatefulWidget {
  const HotspotEditor({super.key, required this.fileId, required this.spec, required this.onChanged, this.enabled = true, this.error});

  /// The item's picture; null until one is uploaded.
  final String? fileId;
  final HotspotSpec spec;
  final ValueChanged<HotspotSpec> onChanged;
  final bool enabled;
  final String? error;

  @override
  State<HotspotEditor> createState() => _HotspotEditorState();
}

class _HotspotEditorState extends State<HotspotEditor> {
  bool _circle = true;
  double _size = _sizes[1];

  void _set({double? aspect, double? tolerance, List<HotspotRegion>? regions}) => widget.onChanged(
    HotspotSpec(
      aspect: aspect ?? widget.spec.aspect,
      tolerance: tolerance ?? widget.spec.tolerance,
      regions: regions ?? widget.spec.regions,
    ),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final spec = widget.spec;
    final file = widget.fileId;
    final full = spec.regions.length >= 10;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(file == null ? l10n.hotspotNeedsImage : l10n.hotspotEditorHint, style: theme.textTheme.bodyMedium),
        if (file != null) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              USegmented<bool>(
                key: const ValueKey('hotspot-shape'),
                segments: [
                  USegment(value: true, label: l10n.hotspotCircle),
                  USegment(value: false, label: l10n.hotspotRect),
                ],
                selected: _circle,
                showIcons: false,
                onChanged: widget.enabled ? (v) => setState(() => _circle = v) : null,
              ),
              USegmented<double>(
                key: const ValueKey('hotspot-size'),
                segments: [
                  USegment(value: _sizes[0], label: l10n.hotspotSmall),
                  USegment(value: _sizes[1], label: l10n.hotspotMedium),
                  USegment(value: _sizes[2], label: l10n.hotspotLarge),
                ],
                selected: _size,
                showIcons: false,
                onChanged: widget.enabled ? (v) => setState(() => _size = v) : null,
              ),
            ],
          ),
          const SizedBox(height: 8),
          HotspotImage(
            fileId: file,
            regions: spec.regions,
            onTap: widget.enabled && !full
                ? (p, aspect) => _set(
                    aspect: aspect,
                    regions: [
                      ...spec.regions,
                      HotspotRegion.around(p, circle: _circle, size: _size, aspect: aspect),
                    ],
                  )
                : null,
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(l10n.hotspotRegionCount(spec.regions.length), key: const ValueKey('hotspot-count')),
              UButton.quiet(
                key: const ValueKey('hotspot-undo'),
                icon: AppIcons.x,
                onPressed: widget.enabled && spec.regions.isNotEmpty
                    ? () => _set(regions: spec.regions.sublist(0, spec.regions.length - 1))
                    : null,
                label: Text(l10n.hotspotRemoveLast),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(l10n.hotspotTolerance, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 4),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: USegmented<double>(
              key: const ValueKey('hotspot-tolerance'),
              segments: [
                for (final t in {..._tolerances, spec.tolerance}.toList()..sort()) USegment(value: t, label: '${(t * 100).round()}%'),
              ],
              selected: spec.tolerance,
              showIcons: false,
              onChanged: widget.enabled ? (v) => _set(tolerance: v) : null,
            ),
          ),
        ],
        if (widget.error != null)
          Text(
            widget.error!,
            key: const ValueKey('hotspot-error'),
            style: TextStyle(color: theme.colorScheme.error),
          ),
      ],
    );
  }
}
