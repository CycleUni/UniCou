/// The UniCou component library. Pages build from these widgets, never from the engine's Material widgets
/// directly (test/architecture/no_raw_material_test.dart enforces it): every control's look comes from the
/// "Handout" tokens (lib/core/theme/tokens.dart), so nothing on screen reads as stock Material.
library;

export '../../core/theme/app_colors.dart';
export '../../core/theme/tokens.dart';
export '../../core/theme/typography.dart';
export '../../core/theme/ui_metrics.dart';

export 'browser_leave_guard.dart';
export 'button.dart';
export 'choice.dart';
export 'dialog.dart';
export 'document_title.dart';
export 'field.dart';
export 'fit_row.dart';
export 'form.dart';
export 'frozen_table.dart';
export 'help_text.dart';
export 'inset_ground.dart';
export 'keep_clear.dart';
export 'menu.dart';
export 'notice.dart';
export 'notice_dock.dart';
export 'page.dart';
export 'page_wheel.dart';
export 'page_width.dart';
export 'pickers.dart';
export 'progress.dart';
export 'save_shortcut.dart';
export 'selection.dart';
export 'surfaces.dart';
export 'table.dart';
export 'tappable.dart';
export 'toast.dart';
export 'unsaved_guard.dart';
export 'wide_primary.dart';
