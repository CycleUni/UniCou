# UniCou components (`lib/shared/ui`)

Pages build from these widgets, never from Material widgets directly. The engine underneath (text editing,
scrolling, focus, routes) is still Flutter's, but every visible control is drawn here from the "Handout"
tokens (`lib/core/theme/tokens.dart`, read through `context.appColors` / `context.ui`).
`test/architecture/no_raw_material_test.dart` fails on any raw Material widget outside this folder and
`lib/core/theme`.

Import everything with `import '…/shared/ui/ui.dart';` (it also re-exports `app_colors.dart` and `ui_metrics.dart`).

| Instead of | Use | Notes |
| --- | --- | --- |
| `Scaffold` + `AppBar` | `UPage(title:, actions:, leading:, body:, bottomBar:, headerBottom:)` | big serif title that folds into a slim running head on scroll; `foldTitle: false` keeps it open; `largeTitle: false` for the slim head only; `topBar:` takes a whole `UTopBar`; pages of the bottom bar scroll on behind it, so their scroll views add `MediaQuery.paddingOf(context).bottom` after the last item |
| `AppBar` alone | `UTopBar(title:, actions:, leading:, automaticallyImplyLeading:)` | back button is automatic when the route can pop |
| `BackButton` / `CloseButton` | `UBackButton` / `UCloseButton` | |
| `FilledButton` | `UButton(onPressed:, label: Text(..), icon:, busy:, expand:)` | `label:` is a widget; `.icon` constructors → `icon:` |
| `OutlinedButton` / `ElevatedButton` | `UButton.secondary(...)` | |
| `TextButton` | `UButton.quiet(...)` | `variant: UButtonVariant.dangerQuiet` for red text |
| destructive `FilledButton` (error colour) | `UButton.danger(...)` | |
| `IconButton` | `UIconButton(icon: AppIcons.x, tooltip:, onPressed:)` | `icon:` is the `IconData`, not an `Icon` |
| `FloatingActionButton(.extended)` | a `UButton.quiet(icon:, label:)` in `UPage(actions:)` | no floating buttons: the main action sits in the head (or first in a course tab's toolbar) |
| `TextField` / `InputDecoration` | `UTextField(label:, hint:, helper:, error:, prefixIcon:, suffixIcon:, suffixText:, …)` | one outlined box for every kind of field, the label always on its top line; still a `TextField` underneath: `find.byType(TextField)` and `enterText` keep working |
| `InputDecorator` with a decoration | `InputDecorator(decoration: uFieldDecoration(context, label: …))` | |
| `DropdownButtonFormField` | `USelect<T>(value:, options: [USelectOption(v, 'label', short: '…')], onChanged:, label:)` | opens a menu; tests tap the field then `find.text('label').last` |
| `Column` of fields with `SizedBox` gaps | `UFormColumn(children:)`, `UFormGroup(title:, action:, hint:, children:)` | 16 between fields, 24 around a group; switch and check rows take the label style. Leave a child out (`if (ErrorBanner.shows(_error)) …`) instead of passing an empty one |
| a label or helper text around a control without a box | `UFieldFrame(label:, helper:, error:, child:)` | for `USegmented`, `USlider`, chips; `UFormError` for the error of several fields together |
| a button beside a labelled field | `UFieldLabelRoom(label: theFieldsLabel, child: button)` in a `Row` with `CrossAxisAlignment.start` | the label stands above the box, so the button has to start as far down |
| two or three short fields on one line | `UFieldRow(children:)` | equal shares, or under each other where a share would be too narrow |
| a value that is picked, not typed | `UPickerField(label:, value:, icon:, onTap:)`, `UDateField`, `UDateTimeField` | never a button that shows the value |
| the buttons that end a form | `UFormActions(children: [cancel, secondary, primary])` | at the end edge, in the order of a dialog |
| `showDialog` + `AlertDialog` | `showUDialog(context:, builder: (_) => UDialog(title:, titleAction:, content:, actions:, scrollable:))` | `confirm()` in `shared/widgets/confirm_dialog.dart` for yes/no; deleting what is being edited is a `titleAction` that asks first, never a button beside Cancel |
| `showModalBottomSheet` | `showUSheet(context:, builder:)` | |
| `showDatePicker` / `showTimePicker` | `showUDatePicker(...)` / `showUTimePicker(context:, initialTime:)` | keys: `date-day-N`, `date-ok`, `time-ok` |
| `ScaffoldMessenger…showSnackBar(SnackBar(…))` | `showToast(context, 'text', actionLabel:, onAction:)` | across an `await`: `final toast = UToaster.of(context); await …; toast.show('…');` |
| `ListTile` | `URow(title:, subtitle:, leading:, trailing:, onTap:, dense:, selected:)` | no `contentPadding`: use `padding:` |
| `SwitchListTile` / `CheckboxListTile` | `USwitchRow(...)` / `UCheckRow(...)` | |
| `Switch` / `Checkbox` | `USwitch` / `UCheckbox` | |
| `ExpansionTile` | `UExpander(title:, children:)` | |
| a coloured strip or box that tells something | `UNotice(kind:, icon:, message:, detail:, actions:, onTap:, onClose:, atPageTop:)` | rounded card; `atPageTop: true` above the page's own content (it brings its margins). Something that goes away by itself is a toast, which draws the same card |
| a notice the reader may close | `UNoticeDock(notice: UNotice(…) or null, child: page)` | at the bottom of the page, in the right-hand corner from `medium` up, only as wide as its words need (toasts too) and there on one line below `large` (`UNoticeDock.oneLine`); floats over the page, which fills the whole height and gets the card's height as extra bottom padding: every scroll view of a page ends with `padding.clearOfBottom(context)` (`UHeadBody` and `PagedListView` do it themselves), a pinned bar stands in a `SafeArea(top: false)`. What only the state of the page ends stays `atPageTop` |
| a list the reader looks through | `UListRow(first: i == 0, title:, subtitle:, leading:, trailing:, onTap:)` | hairlines, no card and no gap between rows; see "Which surface" |
| `Card` | `UCard(child:, onTap:, padding:, margin:)` | margin defaults to zero (Card's was 4) |
| `Chip` / `FilterChip` / `ChoiceChip` / `ActionChip` | `UChip(label: 'text', selected:, onSelected:, icon:)` or `PaperTag` for a static label | `label:` is a `String` |
| `SegmentedButton` | `USegmented<T>(segments: [USegment(value:, label:, icon:)], selected:, onChanged:)` | single choice |
| `TabBar` + `TabBarView` | `USegmented` + `IndexedStack` | |
| `Slider` | `USlider` | |
| `PopupMenuButton` | `UMenuButton<T>(items: [UMenuItem(value:, label:, icon:, section:)], onSelected:)` | entries with the same `section:` stand under one heading; destructive ones last, behind a rule |
| a button that opens a menu | `UButtonMenu<T>(label:, icon:, items:, onSelected:)` | two or more actions of one kind, such as the exports of an exam |
| `Text` for a long explanation of how something works | `UHelpText(text)` | two lines and "More" where it is longer; privacy, consequences, limits and what cannot be undone stay a plain `Text` in full. An explanation that needs a table or several paragraphs is a page of the help centre: one sentence here and `LearnMore(HelpPage…)` (`shared/legal/legal_links.dart`) |
| a card with a title row and a button in it | `UHeadedCard(title:, actions:, child:)` | the title stands where it does in a card without a button; the button reaches into the padding. A button beside a card's first line starts at the card's edge for the same reason |
| `Row` of `Expanded` buttons | `UFitRow(children:)` | equal shares while every label fits on one line, then as wide as each needs, then it slides sideways; a label is never broken over two lines. `USegmented` and `ActionBar` use it. `UFitRow.stack` for the main buttons of a pane: equal shares, or each over the whole width under the other. `UInView` keeps the chosen one on screen |
| a page's row of buttons | `ActionBar(primary:, secondary:, more:)` or `ActionBar.of(primary:, actions: [PageAction(…)])` | `shared/widgets/action_bar.dart`: one primary by state, about two beside it, the rest in the "more" menu; `ActionGroup(label:, children:)` where nothing may be hidden (live console) |
| a page's `Center` + `ConstrainedBox` | `PageInsets(width:, padding:, builder: (context, padding) => ListView(padding: padding, …))`, `PageColumn(width:, child:)`, `UHeadBody(width:)`, `PagedListView(width:)` | the limit goes **inside** the scroll view, never around it: ground, lines, wheel and scrollbar reach the edges of the page. `PageWidth`: `list` and `table` fill a desktop window, `form`, `detail` and `settings` start at its left margin, `reading` and `task` stand in the middle |
| wheel handling | nothing to do | `UPage` has a `UPageWheel`: the wheel works at the side margins, over the head and the navigation. `UPageWheelSkip` for what is not the page's own |
| an empty list and its toolbar | `EmptyView(action:)` + `PagedListView(emptyHead:)` | an action is on the screen once: in the empty view, left out of the tools above it. `ListDetail(nothingToPick:)` drops the "pick one" pane beside an empty list |
| `CircularProgressIndicator` | `USpinner()` / `ULoading()` (centred) | |
| `LinearProgressIndicator` | `UProgressBar(value:)` | `mark:` puts a notch where what it counts changes its meaning |
| `RefreshIndicator` | `URefresh(onRefresh:, child:)` | the line is drawn right under the title of the nearest `UPage` head, above its `headerBottom` (at the top of the list without one); pages do not position it |
| `DataTable` | `UTable(columns: [UColumn(label:, numeric:, onSort:, width:)], rows: [URowData(cells: [...])], sortColumn:, sortAscending:)` | |
| a table of hundreds of rows and columns | `UFrozenTable(head:, corner:, leadWidth:, columnWidths:, header:, lead:, cell:, label:, onOpen:)` as the whole body of the page | builds only the cells on screen; the first column and the header stay in view |
| `Badge` | `UBadge(count:, dot:)` | |
| `Tooltip` | `UTooltip(message:)` or a control's `tooltip:` | below the control, or above it where that does not fit; always whole inside the window |
| `Column` of tools above an `Expanded` list | `UHeadBody(head:, slivers:)`, `PagedListView(head:)` | one scroll for the tools and the list. Loading, empty and error views go in a `UFillSliver` (`AsyncView.sliver` does it). Only what must always be seen (a Save bar) stays outside |
| `InkWell` / `Material` / `Ink` | `UTappable(onTap:, builder: (context, states) => …)` / `ColoredBox` / `DecoratedBox` | |
| a hand-painted selected/hover row ground | `UInsetGround(states:, selected:, child:)` | the inset rounded accent-soft ground behind `URow`, menu rows and hub entries; `inset:`/`radius:`/`focusStyle:` for nested surfaces |
| Material `Icons.*` | `AppIcons.*` (`lib/core/theme/app_icons.dart`, Lucide line icons) | add a glyph there when a page needs a new one |
| `Divider` / `VerticalDivider` | `RuleDivider(height: 16)` / `RuleDivider(vertical: true)` | `Divider()` took 16 px; pass `height:` to keep spacing |

## Which surface

Different kinds of content look different. A page where everything is a card gives nothing more weight than the rest.

| Content | Use |
| --- | --- |
| Something to act on now, or one object that stands by itself (a running activity, a notice, a form block) | `UObjectCard` / `UObjectRow` |
| Entries of the same kind to look through (assignments, roster, notifications) | `UListRow`, with `SkeletonList(ruled: true)` while it loads |
| Results to read (rates, scores, totals) | `UFigureBlock` |
| Settings and menu entries | `URow` |

A page's one primary button goes in `UWidePrimary`: the full width of a phone, at most 360 px on wider windows.
