import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Pages build from the UniCou component library (lib/shared/ui), never from Material widgets directly, so
/// nothing on screen falls back to the stock Material look. The library itself (and the theme that feeds the
/// engine underneath it) may use the engine's widgets.
const _engineAllowed = ['lib/shared/ui/', 'lib/core/theme/', 'lib/l10n/gen/'];

/// Material widgets and entry points with a UniCou replacement (in brackets where the name differs).
const _banned = {
  'Scaffold': 'UPage',
  'AppBar': 'UTopBar / UPage(title:)',
  'SliverAppBar': 'UTopBar',
  'TextButton': 'UButton.quiet',
  'FilledButton': 'UButton',
  'OutlinedButton': 'UButton.secondary',
  'ElevatedButton': 'UButton.secondary',
  'IconButton': 'UIconButton',
  'FloatingActionButton': 'a text action in UPage(actions:)',
  'BackButton': 'UBackButton',
  'CloseButton': 'UCloseButton',
  'TextField': 'UTextField',
  'TextFormField': 'UTextField',
  'InputDecoration': 'UTextField(label:, error: ...) / uFieldDecoration',
  'DropdownButton': 'USelect',
  'DropdownButtonFormField': 'USelect',
  'DropdownMenu': 'USelect',
  'DropdownMenuItem': 'USelectOption',
  'AlertDialog': 'UDialog',
  'SimpleDialog': 'UDialog',
  'Dialog': 'UDialog',
  'showDialog': 'showUDialog',
  'showModalBottomSheet': 'showUSheet',
  'showDatePicker': 'showUDatePicker',
  'showTimePicker': 'showUTimePicker',
  'SnackBar': 'showToast',
  'SnackBarAction': 'showToast(actionLabel:)',
  'ScaffoldMessenger': 'showToast',
  'MaterialBanner': 'a UCard / EmptyCourseBanner-style banner',
  'ListTile': 'URow',
  'SwitchListTile': 'USwitchRow',
  'CheckboxListTile': 'UCheckRow',
  'RadioListTile': 'USegmented / URow',
  'ExpansionTile': 'UExpander',
  'Card': 'UCard',
  'Chip': 'UChip / PaperTag',
  'FilterChip': 'UChip',
  'ChoiceChip': 'UChip',
  'ActionChip': 'UChip',
  'InputChip': 'UChip',
  'Switch': 'USwitch',
  'Checkbox': 'UCheckbox',
  'Radio': 'USegmented',
  'Slider': 'USlider',
  'SegmentedButton': 'USegmented',
  'ButtonSegment': 'USegment',
  'PopupMenuButton': 'UMenuButton',
  'PopupMenuItem': 'UMenuItem',
  'MenuAnchor': 'UMenuButton',
  'NavigationBar': 'UNavBar',
  'NavigationRail': 'URail',
  'TabBar': 'USegmented',
  'TabBarView': 'IndexedStack',
  'DefaultTabController': 'state + USegmented',
  'Tooltip': 'UTooltip / tooltip:',
  'InkWell': 'UTappable',
  'InkResponse': 'UTappable',
  'Ink': 'DecoratedBox',
  'Material': 'ColoredBox / DecoratedBox',
  'CircularProgressIndicator': 'USpinner / ULoading',
  'LinearProgressIndicator': 'UProgressBar',
  'RefreshIndicator': 'URefresh',
  'DataTable': 'UTable',
  'Badge': 'UBadge',
  'Divider': 'RuleDivider',
  'VerticalDivider': 'a 1px Container',
  'Drawer': 'DesktopSidebar',
  'Icons': 'AppIcons (Lucide, lib/core/theme/app_icons.dart)',
};

void main() {
  test('pages use the UniCou components, not raw Material widgets', () {
    final pattern = RegExp('(?<![A-Za-z0-9_.])(${_banned.keys.join('|')})\\s*(\\(|\\.|<)');
    final found = <String>[];
    final files = Directory('lib').listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'));
    for (final f in files) {
      final path = f.path.replaceAll(r'\', '/');
      if (_engineAllowed.any(path.startsWith)) continue;
      final lines = f.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i];
        final code = line.split('//').first;
        for (final m in pattern.allMatches(code)) {
          // `Switch.adaptive`-style named constructors are still the widget; `.styleFrom` etc. too.
          found.add('$path:${i + 1}  ${m.group(1)} → ${_banned[m.group(1)]}');
        }
      }
    }
    expect(found, isEmpty, reason: 'Raw Material widgets outside lib/shared/ui:\n${found.join('\n')}');
  });
}
