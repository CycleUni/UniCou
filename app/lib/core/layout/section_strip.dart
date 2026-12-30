import 'package:material_ui/material_ui.dart';

import '../../shared/ui/ui.dart';
import 'adaptive_scaffold.dart';
import 'reveal_strip.dart';

/// The pages of the navigation entry that is open (a teacher's course group), above the page. Icon and name on a soft ground:
/// no line under it like the navigation itself ([UContents]) and no frame like the segmented controls inside a page.
class SectionStrip extends StatelessWidget {
  const SectionStrip({super.key, required this.destinations, required this.selectedIndex, required this.onSelected, required this.label});

  final List<AdaptiveDestination> destinations;

  /// Null: the open page is none of these.
  final int? selectedIndex;
  final ValueChanged<int> onSelected;

  /// The entry these pages belong to, for assistive technology.
  final String label;

  @override
  Widget build(BuildContext context) {
    final p = context.appColors.palette;
    final text = Theme.of(context).textTheme;
    return UPageWheelSkip(
      child: SelectionContainer.disabled(
        child: Semantics(
          container: true,
          explicitChildNodes: true,
          label: label,
          child: ColoredBox(
            color: p.paper,
            child: MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.3,
              // As high as a target: the strip itself scrolls only sideways.
              child: SizedBox(
                height: context.ui.minTarget,
                child: RevealStrip(
                  count: destinations.length,
                  selectedIndex: selectedIndex,
                  itemBuilder: (context, i) {
                    final d = destinations[i];
                    return UTappable(
                      key: ValueKey('strip-${d.label}'),
                      onTap: () => onSelected(i),
                      selected: i == selectedIndex,
                      semanticLabel: (d.badge ?? 0) > 0 ? '${d.label}, ${d.badge}' : d.label,
                      excludeChildSemantics: true,
                      builder: (context, st) {
                        final on = i == selectedIndex;
                        final pressed = st.contains(WidgetState.pressed);
                        final lit = pressed || st.contains(WidgetState.hovered) || st.contains(WidgetState.focused);
                        final fg = on ? p.accent : (lit ? p.ink : p.inkSoft);
                        return ConstrainedBox(
                          constraints: BoxConstraints(minHeight: context.ui.minTarget, minWidth: context.ui.minTarget),
                          child: Center(
                            widthFactor: 1,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                              decoration: BoxDecoration(
                                color: pressed ? uPressedGround(p.accentSoft, p.ink) : (on ? p.accentSoft : null),
                                borderRadius: BorderRadius.circular(AppRadius.card),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(d.icon, size: AppIconSize.sm, color: fg),
                                  const SizedBox(width: 8),
                                  d.labelWidget(on ? text.labelLarge!.strong(fg) : text.labelLarge!.medium(fg)),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
