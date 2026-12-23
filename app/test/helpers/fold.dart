import 'dart:ui' show DisplayFeature, DisplayFeatureState, DisplayFeatureType;

import 'package:flutter/widgets.dart' show EdgeInsets, Rect, Size;

/// Sizes in dp as the devices report them (SDD §22.84).
const foldClosed = Size(443, 970);
const foldOpen = Size(852, 883);

/// An iPhone Duo: its status bar is a strip on the right ([duoPadding]), and what UIKit reserves for the hinge is
/// [duoFoldWidth] wide.
const duoClosed = Size(466, 678);
const duoOpen = Size(951, 669);
const duoPadding = EdgeInsets.fromLTRB(0, 0, 84, 34);
const duoFoldWidth = 40.0;

/// The fold of a foldable held half open in a window of [size] dp, as Android reports it: a line without width
/// (or [width]) in the middle, from top to bottom, or from side to side when [tabletop]. For `tester.view.displayFeatures`, which is in dp: the engine
/// has divided by the pixel ratio already.
DisplayFeature halfOpenFold(Size size, {bool tabletop = false, bool flat = false, double width = 0}) {
  return DisplayFeature(
    bounds: tabletop
        ? Rect.fromLTRB(0, (size.height - width) / 2, size.width, (size.height + width) / 2)
        : Rect.fromLTRB((size.width - width) / 2, 0, (size.width + width) / 2, size.height),
    type: DisplayFeatureType.fold,
    state: flat ? DisplayFeatureState.postureFlat : DisplayFeatureState.postureHalfOpened,
  );
}
