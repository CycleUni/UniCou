import 'dart:async';
import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/auth/auth_state.dart';
import '../../core/errors/app_error.dart';
import '../../core/errors/error_code_mapper.dart';
import '../../core/platform/file_saver.dart';
import '../../core/storage/local_store.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/legal/legal_links.dart';
import '../../shared/ui/ui.dart';
import '../../shared/widgets/confirm_dialog.dart';
import '../../shared/widgets/disabled_reason.dart';
import '../../shared/widgets/error_view.dart';
import '../activities/activity_page_nav.dart';
import '../exam/exam_repository.dart';
import '../roster/roster_repository.dart';
import 'seb_repository.dart';

/// The exam-security mechanism an activity relies on. The API keeps SEB and Take a Test as two settings: either one
/// alone, or both, when a student passes with whichever they use (docs/05-seb-api.md §8).
enum _Method {
  none,
  seb,
  tat,
  either;

  bool get usesSeb => this == seb || this == either;
  bool get usesTat => this == tat || this == either;
}

/// How tightly the chosen mechanism is applied. A level sets the enforcement and a preset of the options below it;
/// the options stay adjustable. Take a Test has no further restrictions to add, so it has no strict level.
enum _Level { off, standard, full, strict }

final _bekPattern = RegExp(r'^[0-9a-f]{64}$');

/// The shape of an IPv4 or IPv6 CIDR range; the API checks it properly (docs/05-seb-api.md §2.8).
final _cidrPattern = RegExp(r'^(\d{1,3}(\.\d{1,3}){3}/\d{1,2}|[0-9a-fA-F:.]*:[0-9a-fA-F:.]*/\d{1,3})$');

/// What the API accepts as a proctor password: printable ASCII, so SEB opens the file on every platform.
final _proctorPattern = RegExp(r'^[\x20-\x7e]{4,100}$');

/// Safe Exam Browser settings of one activity (`/courses/{cid}/activities/{aid}/seb`, staff): whether and how strictly
/// students must use SEB, how a request proves it, the generated settings file and its options, a template exported
/// from SEB, the students who are exempt and the attempts that were blocked (docs/05-seb-api.md).
class SebSettingsPage extends ConsumerStatefulWidget {
  const SebSettingsPage({super.key, required this.courseId, required this.activityId});
  final String courseId;
  final String activityId;

  @override
  ConsumerState<SebSettingsPage> createState() => _SebSettingsPageState();
}

class _SebSettingsPageState extends ConsumerState<SebSettingsPage> {
  SebSettings? _settings;
  Object? _error;
  bool _busy = false;
  bool _lifting = false;

  _Method _method = _Method.none;

  _Level _level = _Level.off;
  SebMonitor _monitor = const SebMonitor();

  /// Standard uses no mechanism. Full and strict require the chosen one.
  SebMode get _enforce => SebMode.required;
  SebVerify _verify = SebVerify.configKey;
  bool? _allowQuit;
  bool? _spellcheck;
  bool? _backForward;
  bool? _reload;
  bool? _taskbar;
  bool? _audio;
  bool? _clearCookies;
  bool _asIs = false;
  TatSettings _tat = const TatSettings();
  bool _clearQuit = false;
  bool _strictNonce = false;
  String? _bekError;
  String? _ipError;
  final _bek = TextEditingController();
  final _hosts = TextEditingController();
  final _prohibited = TextEditingController();
  final _permitted = TextEditingController();
  final _quit = TextEditingController();
  final _ipAllow = TextEditingController();
  // The exam-room block: open book, the narrow URL filter and the proctor password.
  bool _openBook = false;
  bool _narrowFilter = false;
  bool _clearProctor = false;
  String? _proctorError;
  final _proctor = TextEditingController();

  /// D33: the previous exam's saved settings on this device (no passwords, no keys), offered for reuse.
  Map<String, dynamic>? _previous;

  List<SebEvent> _events = const [];
  String? _eventsCursor;

  /// The form as last loaded or saved; any difference from it is an unsaved edit (D5). The monitor is apart: locked, it is
  /// not sent, and what is lifted or read again meanwhile is no edit.
  String _baseline = '';
  String _monitorBaseline = '';

  /// The monitor as saving would send it.
  String _monitorSent() => jsonEncode(_monitor.copyWith(enabled: _level != _Level.off).toJson());

  String _snapshot() => jsonEncode([
    _method.name,
    _level.name,
    _verify.name,
    _options().toJson(),
    _tat.toJson(),
    _asIs,
    _clearQuit,
    _quit.text,
    _strictNonce,
    _bek.text,
    _ipAllow.text,
    _openBook,
    _narrowFilter,
    _clearProctor,
    _proctor.text,
  ]);

  bool get _dirty => _settings != null && (_snapshot() != _baseline || (!_monitor.locked && _monitorSent() != _monitorBaseline));

  /// Every text the form edits; the guard below rebuilds on any of them.
  Listenable get _edits => Listenable.merge([_bek, _hosts, _prohibited, _permitted, _quit, _ipAllow, _proctor]);

  String get _aid => widget.activityId;

  @override
  void initState() {
    super.initState();
    _load();
    _loadPrevious();
  }

  @override
  void dispose() {
    _bek.dispose();
    _hosts.dispose();
    _prohibited.dispose();
    _permitted.dispose();
    _quit.dispose();
    _ipAllow.dispose();
    _proctor.dispose();
    super.dispose();
  }

  void _apply(SebSettings s) {
    _settings = s;
    _monitor = s.monitor;
    if (s.mode == SebMode.required) {
      _method = s.tat.mode == SebMode.required ? _Method.either : _Method.seb;
      _level =
          (s.options.allowQuit == false &&
              s.options.allowReload == false &&
              s.options.allowBackForward == false &&
              s.options.clearCookies == true)
          ? _Level.strict
          : _Level.full;
    } else if (s.tat.mode == SebMode.required) {
      _method = _Method.tat;
      _level = _Level.full;
    } else {
      _method = _Method.none;
      _level = s.monitor.enabled ? _Level.standard : _Level.off;
    }
    // Saving turns on a monitor the level asks for: its options start on, as when the level is picked.
    if (_level != _Level.off && !_monitor.enabled && !_monitor.locked) _monitor = _monitor.copyWith(coverOnBlur: true, watermark: true);
    _verify = s.verify;
    _bek.text = s.bek.join('\n');
    _hosts.text = s.options.allowedHosts.join('\n');
    _prohibited.text = s.options.prohibitedProcesses.join('\n');
    _permitted.text = s.options.permittedProcesses.join('\n');
    _allowQuit = s.options.allowQuit;
    _spellcheck = s.options.allowSpellcheck;
    _backForward = s.options.allowBackForward;
    _reload = s.options.allowReload;
    _taskbar = s.options.showTaskbar;
    _audio = s.options.audioControl;
    _clearCookies = s.options.clearCookies;
    _asIs = s.options.useTemplateAsIs;
    _tat = s.tat;
    _clearQuit = false;
    _quit.clear();
    _strictNonce = s.strictNonce;
    _ipAllow.text = s.ipAllow.join('\n');
    _ipError = null;
    _openBook = s.options.openBook;
    _narrowFilter = s.options.narrowUrlFilter;
    _clearProctor = false;
    _proctorError = null;
    _proctor.clear();
    _baseline = _snapshot();
    _monitorBaseline = _monitorSent();
  }

  StoreKey get _previousKey => switch (ref.read(authStateProvider)) {
    final SignedIn me => StoreKey.user(me.userId, 'seb_previous_settings'),
    _ => const StoreKey.global('seb_previous_settings'),
  };

  /// The form as the next exam may reuse it. Passwords and Browser Exam Keys are never kept.
  Map<String, dynamic> _previousSnapshot() => {
    'method': _method.name,
    'level': _level.name,
    'verify': _verify.wire,
    'options': _options().toJson(),
    'tat': _tat.toJson(),
    'monitor': _monitor.toJson(),
    'strict_nonce': _strictNonce,
    'ip_allow': _lines(_ipAllow),
  };

  Future<void> _loadPrevious() async {
    try {
      final raw = await const LocalStore().getString(_previousKey);
      if (raw == null || !mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) setState(() => _previous = Map<String, dynamic>.from(decoded));
    } on Object {
      // No stored settings: the page works without the reuse offer.
    }
  }

  Future<void> _rememberPrevious() async {
    try {
      await const LocalStore().setString(_previousKey, jsonEncode(_previousSnapshot()));
    } on Object {
      // Best effort only.
    }
  }

  /// D33: fills the form from the previous exam. Nothing is saved until the teacher reviews and saves,
  /// so the form reads as edited and the unsaved-changes guard applies.
  void _applyPrevious() {
    final p = _previous;
    if (p == null) return;
    final options = SebOptions.fromJson(Map<String, dynamic>.from(p['options'] as Map? ?? const {}));
    setState(() {
      _method = _Method.values.firstWhere((m) => m.name == p['method'], orElse: () => _Method.none);
      _level = _Level.values.firstWhere((l) => l.name == p['level'], orElse: () => _Level.off);
      _verify = SebVerify.of(p['verify'] as String?);
      _hosts.text = options.allowedHosts.join('\n');
      _prohibited.text = options.prohibitedProcesses.join('\n');
      _permitted.text = options.permittedProcesses.join('\n');
      _allowQuit = options.allowQuit;
      _spellcheck = options.allowSpellcheck;
      _backForward = options.allowBackForward;
      _reload = options.allowReload;
      _taskbar = options.showTaskbar;
      _audio = options.audioControl;
      _clearCookies = options.clearCookies;
      _asIs = options.useTemplateAsIs;
      _openBook = options.openBook;
      _narrowFilter = options.narrowUrlFilter;
      _tat = TatSettings.fromJson(Map<String, dynamic>.from(p['tat'] as Map? ?? const {}));
      final stored = Map<String, dynamic>.from(p['monitor'] as Map? ?? const {});
      var monitor = SebMonitor.fromJson(stored);
      // Kept by an App without the two options: they start as when the level is picked.
      if (_level != _Level.off && !stored.containsKey('cover_on_blur') && !stored.containsKey('watermark')) {
        monitor = monitor.copyWith(coverOnBlur: true, watermark: true);
      }
      _monitor = _monitor.locked ? _monitor : monitor;
      _strictNonce = p['strict_nonce'] == true;
      _ipAllow.text = [for (final r in (p['ip_allow'] as List<dynamic>? ?? const [])) r as String].join('\n');
      _previous = null;
    });
    UToaster.of(context).show(AppLocalizations.of(context).sebPreviousApplied);
  }

  /// Applies a level's preset to the options of the chosen mechanism.
  void _applyPreset() {
    _monitor = _monitor.copyWith(enabled: _level != _Level.off, fullscreen: _level == _Level.strict ? true : _monitor.fullscreen);
    if (_level == _Level.off) return;
    if (_method.usesSeb) {
      final strict = _level == _Level.strict;
      final full = _level == _Level.full || strict;
      _allowQuit = strict ? false : null;
      _spellcheck = full ? false : null;
      _backForward = strict ? false : null;
      _reload = strict ? false : null;
      _taskbar = null;
      _audio = null;
      _clearCookies = strict ? true : null;
    }
    if (_method.usesTat) {
      final full = _level != _Level.standard;
      _tat = _tat.copyWith(
        textSuggestions: false,
        printing: full ? _tat.printing : false,
        screenCapture: full ? _tat.screenCapture : false,
      );
    }
  }

  void _setLevel(_Level l) => setState(() {
    final changed = l != _level;
    _level = l;
    // A level other than Off, when picked, starts with the cover and the watermark on.
    if (changed && l != _Level.off && !_monitor.locked) _monitor = _monitor.copyWith(coverOnBlur: true, watermark: true);
    if (l == _Level.off || l == _Level.standard) {
      _method = _Method.none;
      _applyPreset();
      return;
    }
    if (_method == _Method.none) _method = _Method.seb;
    if (_method == _Method.tat && l == _Level.strict) _level = _Level.full;
    _applyPreset();
  });

  void _setMethod(_Method m) => setState(() {
    _method = m;
    if (m == _Method.tat && _level == _Level.strict) _level = _Level.full;
    _applyPreset();
  });

  /// Reloading replaces the form with the saved copy: unsaved edits ask first (D5).
  Future<void> _reloadSettings() async {
    if (_dirty && !await UnsavedGuard.confirmDiscard(context)) return;
    if (mounted) await _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final repo = ref.read(sebRepositoryProvider);
      final s = await repo.settings(_aid);
      final page = await repo.events(_aid);
      if (!mounted) return;
      setState(() {
        _apply(s);
        _events = page.items;
        _eventsCursor = page.nextCursor;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _moreEvents() async {
    final cursor = _eventsCursor;
    if (cursor == null) return;
    try {
      final page = await ref.read(sebRepositoryProvider).events(_aid, cursor: cursor);
      if (!mounted) return;
      setState(() {
        _events = [..._events, ...page.items];
        _eventsCursor = page.nextCursor;
      });
    } on Object catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  List<String> _lines(TextEditingController c) => [
    for (final l in c.text.split('\n'))
      if (l.trim().isNotEmpty) l.trim(),
  ];

  SebOptions _options() => SebOptions(
    allowQuit: _allowQuit,
    allowedHosts: _lines(_hosts),
    prohibitedProcesses: _lines(_prohibited),
    permittedProcesses: _lines(_permitted),
    allowSpellcheck: _spellcheck,
    allowBackForward: _backForward,
    allowReload: _reload,
    showTaskbar: _taskbar,
    audioControl: _audio,
    clearCookies: _clearCookies,
    useTemplateAsIs: _asIs,
    openBook: _openBook,
    narrowUrlFilter: _narrowFilter,
  );

  Future<void> _save() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final bek = [for (final k in _lines(_bek)) k.toLowerCase()];
    String? problem;
    if (bek.any((k) => !_bekPattern.hasMatch(k))) {
      problem = l10n.sebBekInvalid;
    } else if (_verify.needsBek && bek.isEmpty) {
      problem = l10n.sebBekNeeded;
    }
    final ranges = _lines(_ipAllow);
    final badRange = ranges.any((r) => !_cidrPattern.hasMatch(r));
    final proctorProblem = _proctor.text.isNotEmpty && !_proctorPattern.hasMatch(_proctor.text) ? l10n.sebProctorPasswordInvalid : null;
    setState(() {
      _bekError = problem;
      _ipError = badRange ? l10n.secIpAllowInvalid : null;
      _proctorError = proctorProblem;
    });
    if (problem != null || badRange || proctorProblem != null) return;
    setState(() => _busy = true);
    try {
      final quit = _clearQuit ? '' : (_quit.text.isEmpty ? null : _quit.text);
      final s = await ref
          .read(sebRepositoryProvider)
          .save(
            _aid,
            SebSettingsInput(
              mode: _method.usesSeb ? _enforce : SebMode.off,
              verify: _verify,
              bek: bek,
              options: _options(),
              tat: _tat.copyWith(mode: _method.usesTat ? _enforce : SebMode.off),
              // Fixed once the exam is played: the rest still saves.
              monitor: _monitor.locked ? null : _monitor.copyWith(enabled: _level != _Level.off),
              quitPassword: quit,
              strictNonce: _nonceAllowed && _strictNonce,
              ipAllow: _method == _Method.none ? const [] : ranges,
              proctorPassword: _clearProctor ? '' : (_proctor.text.isEmpty ? null : _proctor.text),
            ),
          );
      if (!mounted) return;
      setState(() => _apply(s));
      // D33: this exam's settings become the previous settings the next exam may apply.
      unawaited(_rememberPrevious());
      toast.show(l10n.sebSaved);
    } on Object catch (e) {
      if (mounted) {
        toast.show(switch (_reasonOf(e)) {
          'seb.needTitle' => l10n.sebNeedTitle,
          'seb.liveSync' => l10n.sebLiveSyncFailed,
          _ => ErrorCodeMapper.describe(context, e),
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _reasonOf(Object e) => e is AppError ? e.extra['reason'] as String? : null;

  Future<String?> _askPassword() {
    final l10n = AppLocalizations.of(context);
    final ctl = TextEditingController();
    return showUDialog<String>(
      context: context,
      builder: (ctx) => UDialog(
        title: Text(l10n.sebTemplatePasswordTitle),
        content: UTextField(controller: ctl, label: l10n.sebTemplatePasswordLabel, obscureText: true, autofocus: true),
        actions: [
          UButton.quiet(onPressed: () => Navigator.of(ctx).pop(), label: Text(l10n.cancel)),
          UButton(onPressed: () => Navigator.of(ctx).pop(ctl.text), label: Text(l10n.sebTemplateUpload)),
        ],
      ),
    );
  }

  Future<void> _uploadTemplate() async {
    // The answer replaces the form with the saved copy: unsaved edits ask first (D5).
    if (_dirty && !await UnsavedGuard.confirmDiscard(context)) return;
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['seb']);
    if (files.isEmpty || !mounted) return;
    final bytes = await files.first.readAsBytes();
    String? password;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (!mounted) return;
      setState(() => _busy = true);
      try {
        final s = await ref.read(sebRepositoryProvider).uploadTemplate(_aid, bytes, password: password);
        if (!mounted) return;
        setState(() => _apply(s));
        return;
      } on Object catch (e) {
        final reason = _reasonOf(e);
        if (reason == 'seb.password') {
          if (!mounted) return;
          setState(() => _busy = false);
          if (password != null) toast.show(l10n.sebTemplateWrongPassword);
          password = await _askPassword();
          if (password == null) return;
          continue;
        }
        toast.show(switch (reason) {
          'seb.template' => l10n.sebTemplateBad,
          'seb.unsupported' => l10n.sebTemplateUnsupported,
          _ => mounted ? ErrorCodeMapper.describe(context, e) : l10n.errorGeneric,
        });
        return;
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Future<void> _removeTemplate() async {
    if (_dirty && !await UnsavedGuard.confirmDiscard(context)) return;
    if (!mounted) return;
    final toast = UToaster.of(context);
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final s = await ref.read(sebRepositoryProvider).removeTemplate(_aid);
      if (mounted) setState(() => _apply(s));
    } on Object catch (e) {
      toast.show(mounted ? ErrorCodeMapper.describe(context, e) : l10n.errorGeneric);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _download() async {
    final save = ref.read(fileSaverProvider);
    final toast = UToaster.of(context);
    final l10n = AppLocalizations.of(context);
    setState(() => _busy = true);
    try {
      final bytes = await ref.read(sebRepositoryProvider).configFile(_aid);
      await save('exam.seb', bytes, 'application/seb');
    } on Object catch (e) {
      toast.show(mounted ? ErrorCodeMapper.describe(context, e) : l10n.errorGeneric);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Read again after a change to a list: what the teacher has typed and not saved stays. A monitor locked by now is the
  /// server's: the exam has opened, and the cover may have been lifted elsewhere. So is one locked no longer (the exam was
  /// reset): what is on screen would be neither counted nor sent.
  void _applyReread(SebSettings s) {
    _settings = s;
    final reset = _monitor.locked && !s.monitor.locked;
    if (s.monitor.locked || reset) _monitor = s.monitor;
    if (reset) _monitorBaseline = _monitorSent();
  }

  Future<void> _setExempt(String userId, {required bool exempt}) async {
    final toast = UToaster.of(context);
    final l10n = AppLocalizations.of(context);
    try {
      final repo = ref.read(sebRepositoryProvider);
      await repo.setExempt(_aid, userId, exempt: exempt);
      final s = await repo.settings(_aid);
      if (!mounted) return;
      setState(() => _applyReread(s));
    } on Object catch (e) {
      toast.show(mounted ? ErrorCodeMapper.describe(context, e) : l10n.errorGeneric);
    }
  }

  Future<void> _addExempt() async {
    final picked = await _pickStudent(_settings?.exempt ?? const [], 'seb-exempt-pick');
    if (picked != null) await _setExempt(picked.userId, exempt: true);
  }

  Future<void> _setNoLimits(String userId, {required bool noLimits}) async {
    final toast = UToaster.of(context);
    final l10n = AppLocalizations.of(context);
    try {
      await ref.read(examRepositoryProvider).setNoLimits(_aid, userId, noLimits: noLimits);
      final s = await ref.read(sebRepositoryProvider).settings(_aid);
      if (mounted) setState(() => _applyReread(s));
    } on Object catch (e) {
      toast.show(mounted ? ErrorCodeMapper.describe(context, e) : l10n.errorGeneric);
    }
  }

  Future<void> _addNoLimits() async {
    final picked = await _pickStudent(_settings?.noLimits ?? const [], 'exam-no-limits-pick');
    if (picked != null) await _setNoLimits(picked.userId, noLimits: true);
  }

  /// Takes the cover off for the running exam: at once, outside the page's save. Only its own row waits ([_lifting]):
  /// locking the whole page under the closing dialog makes Flutter's flushSemantics read a stale ancestor and throw.
  Future<void> _liftCover() async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final sure = await confirm(context, title: l10n.examCoverSetting, message: l10n.sebUncoverConfirm, confirmLabel: l10n.sebUncoverOk);
    if (!sure || !mounted) return;
    setState(() => _lifting = true);
    try {
      await ref.read(examRepositoryProvider).liftCover(_aid);
      if (mounted) setState(() => _monitor = _monitor.copyWith(coverOnBlur: false));
    } on Object catch (e) {
      toast.show(mounted ? ErrorCodeMapper.describe(context, e) : l10n.errorGeneric);
    } finally {
      if (mounted) setState(() => _lifting = false);
    }
  }

  /// A student of the course who is not in [listed] yet; null: none picked.
  Future<Member?> _pickStudent(List<SebExempt> listed, String keyPrefix) async {
    final l10n = AppLocalizations.of(context);
    final toast = UToaster.of(context);
    final already = {for (final e in listed) e.userId};
    final students = <Member>[];
    try {
      final roster = ref.read(rosterRepositoryProvider);
      String? cursor;
      do {
        final page = await roster.members(widget.courseId, cursor: cursor, limit: 100);
        students.addAll(page.items);
        cursor = page.nextCursor;
      } while (cursor != null);
    } on Object catch (e) {
      toast.show(mounted ? ErrorCodeMapper.describe(context, e) : l10n.errorGeneric);
      return null;
    }
    if (!mounted) return null;
    final choices = [
      for (final m in students)
        if (!already.contains(m.userId)) m,
    ];
    return showUSheet<Member>(
      context: context,
      builder: (ctx) => SafeArea(
        child: choices.isEmpty
            ? Padding(padding: const EdgeInsets.all(24), child: Text(l10n.sebExemptNone))
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 480),
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  children: [
                    for (final m in choices)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: UObjectRow(
                          key: ValueKey('$keyPrefix-${m.userId}'),
                          title: Text(m.displayName),
                          subtitle: m.studentNo == null ? null : Text(m.studentNo!),
                          onTap: () => Navigator.of(ctx).pop(m),
                        ),
                      ),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _section(BuildContext context, String title, List<Widget> children, {Key? key}) {
    return Padding(
      key: key,
      padding: const EdgeInsets.only(bottom: 16),
      child: UObjectCard(
        padding: const EdgeInsets.all(16),
        child: UFormGroup(title: title, children: children),
      ),
    );
  }

  /// A three-way choice: not set here (the template or SEB decides), on, off.
  Widget _feature(String key, String label, bool? value, ValueChanged<bool?> onChanged) {
    final l10n = AppLocalizations.of(context);
    Widget segmented({bool expand = false}) => USegmented<int>(
      expand: expand,
      key: ValueKey('seb-opt-$key'),
      selected: value == null ? 0 : (value ? 1 : 2),
      onChanged: _busy ? null : (v) => onChanged(v == 0 ? null : v == 1),
      segments: [
        USegment(value: 0, label: l10n.sebFeatureDefault),
        USegment(value: 1, label: l10n.sebFeatureOn),
        USegment(value: 2, label: l10n.sebFeatureOff),
      ],
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // Narrow: label above, segments full width below, instead of squeezing the
        // label into the leftover space beside an intrinsic-width segmented row.
        if (constraints.maxWidth < 480) {
          return UFieldFrame(label: label, enabled: !_busy, child: segmented(expand: true));
        }
        return Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: uFieldIndent),
                // Chrome label beside a control: never selectable, never I-beam.
                child: SelectionContainer.disabled(
                  child: Text(label, style: uFieldLabelStyle(context, enabled: !_busy)),
                ),
              ),
            ),
            segmented(),
          ],
        );
      },
    );
  }

  String _eventText(AppLocalizations l10n, SebEvent e) {
    // How a student first got in: a record, not a block.
    final pass = switch (e.reason) {
      'pass.config_key' => l10n.sebPassConfigKey,
      'pass.browser_exam_key' => l10n.sebPassBek,
      'pass.both' => l10n.sebPassBoth,
      'pass.take_a_test' => l10n.sebPassTat,
      _ => null,
    };
    if (pass != null) return pass;
    final why = switch (e.reason) {
      'seb.invalid' => l10n.sebEventInvalid,
      'seb.network' => l10n.sebEventNetwork,
      'seb.nonce' => l10n.sebEventNonce,
      'seb.userAgent' => l10n.sebEventUserAgent,
      'tat.required' => l10n.tatEventRequired,
      'tat.insecure' => l10n.tatEventInsecure,
      _ => l10n.sebEventRequired,
    };
    final what = e.enforced ? l10n.sebEventEnforced : l10n.sebEventRecorded;
    return '$why · $what';
  }

  Widget _levelSection(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return _section(context, l10n.secLevelLabel, [
      UFieldFrame(
        help: switch (_level) {
          _Level.off => Text(l10n.secLevelOffHelp),
          _Level.standard => Text(l10n.secLevelStandardHelp),
          _Level.full => Text(l10n.secLevelFullHelp),
          _Level.strict => Text(l10n.secLevelStrictHelp),
        },
        child: USegmented<_Level>(
          key: const ValueKey('sec-level'),
          selected: _level,
          onChanged: _busy ? null : _setLevel,
          segments: [
            USegment(value: _Level.off, label: l10n.secLevelOff),
            USegment(value: _Level.standard, label: l10n.secLevelStandard),
            USegment(value: _Level.full, label: l10n.secLevelFull),
            if (_method != _Method.tat) USegment(value: _Level.strict, label: l10n.secLevelStrict),
          ],
        ),
      ),
      if (_method != _Method.none) ...[
        UFieldFrame(
          helper: switch (_method) {
            _Method.tat => l10n.secTatHelp,
            _Method.either => l10n.secEitherHelp,
            _ => l10n.secSebHelp,
          },
          child: USelect<_Method>(
            label: l10n.secTitle,
            key: const ValueKey('sec-method'),
            value: _method,
            onChanged: _busy ? null : _setMethod,
            options: [
              USelectOption(_Method.seb, l10n.secMethodSeb),
              USelectOption(_Method.tat, l10n.secMethodTat),
              USelectOption(_Method.either, l10n.secMethodEither),
            ],
          ),
        ),
        Text(l10n.secPresetNote, style: theme.textTheme.bodyMedium),
      ],
      const LearnMore(HelpPage.examSecurity, key: ValueKey('sec-level-help'), anchor: 'levels'),
    ]);
  }

  /// Strict nonce counts only while Safe Exam Browser is the one way in: Take a Test's report is the page's own word,
  /// with no hash to carry the nonce, so a forged report would walk past it (docs/05-seb-api.md §2.7).
  bool get _nonceAllowed => _method == _Method.seb;

  /// Everything optional on top of the chosen mechanism, off by default, in one place: the classroom network, and for
  /// Safe Exam Browser the short-lived nonce and the exam room (open book, the narrow URL filter, the proctor password).
  Widget _extraSection(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return _section(context, l10n.secExtraTitle, key: const ValueKey('sec-extra'), [
      UTextField(
        key: const ValueKey('sec-ip-allow'),
        controller: _ipAllow,
        label: l10n.secIpAllowLabel,
        helper: l10n.secIpAllowHelp,
        error: _ipError,
        minLines: 2,
        maxLines: 6,
        autocorrect: false,
        enableSuggestions: false,
      ),
      if (_method.usesSeb) ...[
        USwitchRow(
          key: const ValueKey('seb-strict-nonce'),
          title: Text(l10n.sebStrictNonce),
          subtitle: Text(l10n.sebStrictNonceHelp),
          value: _nonceAllowed && _strictNonce,
          onChanged: _nonceAllowed ? (v) => setState(() => _strictNonce = v) : null,
        ),
        if (!_nonceAllowed) Text(l10n.sebStrictNonceTatOff, key: const ValueKey('seb-strict-nonce-tat'), style: theme.textTheme.bodyMedium),
        USwitchRow(
          key: const ValueKey('seb-open-book'),
          title: Text(l10n.sebOptOpenBook),
          subtitle: Text(l10n.sebOptOpenBookHelp),
          value: _openBook,
          onChanged: (v) => setState(() => _openBook = v),
        ),
        USwitchRow(
          key: const ValueKey('seb-narrow-filter'),
          title: Text(l10n.sebOptNarrowFilter),
          subtitle: Text(l10n.sebOptNarrowFilterHelp),
          value: _narrowFilter,
          onChanged: (v) => setState(() => _narrowFilter = v),
        ),
        const LearnMore(HelpPage.examSecurity, key: ValueKey('sec-extra-help'), anchor: 'extra'),
        UFieldFrame(
          helper: l10n.sebProctorPasswordHelp,
          child: UTextField(
            key: const ValueKey('seb-proctor-password'),
            controller: _proctor,
            label: l10n.sebProctorPasswordLabel,
            helper: s.hasProctorPassword ? l10n.sebProctorPasswordSet : null,
            error: _proctorError,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
          ),
        ),
        if (s.hasProctorPassword)
          UCheckRow(
            key: const ValueKey('seb-proctor-clear'),
            title: Text(l10n.sebProctorPasswordClear),
            value: _clearProctor,
            onChanged: (v) => setState(() => _clearProctor = v),
          ),
      ],
    ]);
  }

  /// The Standard level is the exam monitor (SDD §22.28): the same switch as the exam editor's, fixed once the exam is played.
  Widget _monitorSection(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return _section(context, l10n.sebMonitorTitle, [
      Text(l10n.sebMonitorHelp, style: theme.textTheme.bodyMedium),
      USwitchRow(
        key: const ValueKey('seb-monitor-fullscreen'),
        title: Text(l10n.examMonitorFullscreenSetting),
        subtitle: Text(l10n.examMonitorFullscreenSettingHint),
        value: _monitor.fullscreen,
        onChanged: s.monitor.locked ? null : (v) => setState(() => _monitor = _monitor.copyWith(fullscreen: v)),
      ),
      USwitchRow(
        key: const ValueKey('seb-monitor-cover'),
        title: Text(l10n.examCoverSetting),
        value: _monitor.coverOnBlur,
        // Once played it can only be taken off, and only while the server says so.
        onChanged: !s.monitor.locked
            ? (v) => setState(() => _monitor = _monitor.copyWith(coverOnBlur: v))
            : s.monitor.canUncover && _monitor.coverOnBlur && !_busy && !_lifting
            ? (_) => unawaited(_liftCover())
            : null,
      ),
      USwitchRow(
        key: const ValueKey('seb-monitor-watermark'),
        title: Text(l10n.examWatermarkSetting),
        value: _monitor.watermark,
        onChanged: s.monitor.locked ? null : (v) => setState(() => _monitor = _monitor.copyWith(watermark: v)),
      ),
      const LearnMore(HelpPage.examSecurity, key: ValueKey('seb-monitor-help'), anchor: 'monitoring'),
      if (s.monitor.locked) Text(l10n.sebMonitorLocked, key: const ValueKey('seb-monitor-locked'), style: theme.textTheme.bodyMedium),
    ]);
  }

  List<Widget> _sebSections(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return [
      _section(context, l10n.sebVerifyLabel, [
        USelect<SebVerify>(
          key: const ValueKey('seb-verify'),
          value: _verify,
          onChanged: _busy ? null : (v) => setState(() => _verify = v),
          options: [
            USelectOption(SebVerify.configKey, l10n.sebVerifyConfigKey),
            USelectOption(SebVerify.browserExamKey, l10n.sebVerifyBek),
            USelectOption(SebVerify.either, l10n.sebVerifyEither),
            USelectOption(SebVerify.both, l10n.sebVerifyBoth),
          ],
        ),
        if (_verify == SebVerify.both) ...[
          Text(l10n.sebVerifyBothHelp, key: const ValueKey('seb-verify-both-help'), style: theme.textTheme.bodyMedium),
        ],
        const LearnMore(HelpPage.examSecurity, key: ValueKey('seb-verify-help'), anchor: 'verification'),
        UFieldFrame(
          label: l10n.sebConfigKeyLabel,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: uFieldIndent),
            child: USelectableText(s.configKey, key: const ValueKey('seb-config-key'), style: theme.textTheme.bodySmall),
          ),
        ),
        if (_verify.needsBek) ...[
          UTextField(
            key: const ValueKey('seb-bek'),
            controller: _bek,
            label: l10n.sebBekLabel,
            helper: l10n.sebBekHelp,
            error: _bekError,
            minLines: 3,
            maxLines: 8,
            autocorrect: false,
            enableSuggestions: false,
          ),
        ],
      ]),
      _section(context, l10n.sebFeaturesTitle, [
        Text(l10n.sebAlwaysFullscreen, key: const ValueKey('seb-always-fullscreen'), style: Theme.of(context).textTheme.bodyMedium),
        _feature('allow-quit', l10n.sebOptAllowQuit, _allowQuit, (v) => setState(() => _allowQuit = v)),
        _feature('spellcheck', l10n.sebOptSpellcheck, _spellcheck, (v) => setState(() => _spellcheck = v)),
        _feature('back-forward', l10n.sebOptBackForward, _backForward, (v) => setState(() => _backForward = v)),
        _feature('reload', l10n.sebOptReload, _reload, (v) => setState(() => _reload = v)),
        _feature('taskbar', l10n.sebOptTaskbar, _taskbar, (v) => setState(() => _taskbar = v)),
        _feature('audio', l10n.sebOptAudio, _audio, (v) => setState(() => _audio = v)),
        _feature('clear-cookies', l10n.sebOptClearCookies, _clearCookies, (v) => setState(() => _clearCookies = v)),
        UTextField(
          key: const ValueKey('seb-hosts'),
          controller: _hosts,
          label: l10n.sebHostsLabel,
          helper: l10n.sebHostsHelp,
          minLines: 2,
          maxLines: 6,
          autocorrect: false,
          enableSuggestions: false,
        ),
        UFieldFrame(
          helper: l10n.sebQuitPasswordWarn,
          helperKey: const ValueKey('seb-quit-warn'),
          child: UTextField(
            key: const ValueKey('seb-quit-password'),
            controller: _quit,
            label: l10n.sebQuitPasswordLabel,
            helper: s.hasQuitPassword ? l10n.sebQuitPasswordSet : null,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
          ),
        ),
        if (s.hasQuitPassword)
          UCheckRow(
            key: const ValueKey('seb-quit-clear'),
            title: Text(l10n.sebQuitPasswordClear),
            value: _clearQuit,
            onChanged: (v) => setState(() => _clearQuit = v),
          ),
      ]),
      _section(context, l10n.sebProgramsTitle, [
        Text(l10n.sebProgramsHelp, style: theme.textTheme.bodyMedium),
        UTextField(
          key: const ValueKey('seb-prohibited'),
          controller: _prohibited,
          label: l10n.sebProhibitedLabel,
          helper: l10n.sebProhibitedHelp,
          minLines: 2,
          maxLines: 6,
          autocorrect: false,
          enableSuggestions: false,
        ),
        UTextField(
          key: const ValueKey('seb-permitted'),
          controller: _permitted,
          label: l10n.sebPermittedLabel,
          helper: l10n.sebPermittedHelp,
          minLines: 2,
          maxLines: 6,
          autocorrect: false,
          enableSuggestions: false,
        ),
      ]),
      _section(context, l10n.sebTemplateTitle, [
        Text(l10n.sebTemplateHelp, style: theme.textTheme.bodyMedium),
        if (!s.hasProctorPassword) ...[
          Text(l10n.sebTemplateEncryptionNotKept, key: const ValueKey('seb-template-encryption'), style: theme.textTheme.bodyMedium),
        ],
        if (s.templatePresent) Text(l10n.sebTemplatePresent, key: const ValueKey('seb-template-present')),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            UButton.secondary(
              key: const ValueKey('seb-template-upload'),
              onPressed: _busy ? null : _uploadTemplate,
              icon: AppIcons.fileUp,
              label: Text(l10n.sebTemplateUpload),
            ),
            if (s.templatePresent)
              UButton.quiet(
                key: const ValueKey('seb-template-remove'),
                onPressed: _busy ? null : _removeTemplate,
                label: Text(l10n.sebTemplateRemove),
              ),
          ],
        ),
        if (s.templatePresent)
          UCheckRow(
            key: const ValueKey('seb-template-as-is'),
            title: Text(l10n.sebTemplateAsIs),
            value: _asIs,
            onChanged: (v) => setState(() => _asIs = v),
          ),
        // Used as it is, the template's own start URL opens: a student sent elsewhere has to find the exam themselves.
        if (s.templatePresent && _asIs && s.templateStartUrl != s.startUrl)
          Text(
            l10n.sebTemplateStartWarn(s.startUrl),
            key: const ValueKey('seb-template-start-warn'),
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
          ),
      ]),
    ];
  }

  Widget _tatSection(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return _section(context, l10n.tatTitle, [
      Text(l10n.tatAlwaysLocked, key: const ValueKey('tat-always-locked'), style: theme.textTheme.bodyMedium),
      USwitchRow(
        key: const ValueKey('tat-text-suggestions'),
        title: Text(l10n.tatTextSuggestions),
        value: _tat.textSuggestions,
        onChanged: (v) => setState(() => _tat = _tat.copyWith(textSuggestions: v)),
      ),
      USwitchRow(
        key: const ValueKey('tat-printing'),
        title: Text(l10n.tatPrinting),
        value: _tat.printing,
        onChanged: (v) => setState(() => _tat = _tat.copyWith(printing: v)),
      ),
      USwitchRow(
        key: const ValueKey('tat-screen-capture'),
        title: Text(l10n.tatScreenCapture),
        value: _tat.screenCapture,
        onChanged: (v) => setState(() => _tat = _tat.copyWith(screenCapture: v)),
      ),
      UFieldFrame(
        label: l10n.tatLink,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: uFieldIndent),
          child: USelectableText(s.tatUrl, key: const ValueKey('tat-link'), style: theme.textTheme.bodySmall),
        ),
      ),
    ]);
  }

  Widget _actionButtons(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: UFormActions(
        // D36: a disabled save says why, next to the button.
        note: _busy ? DisabledReason(key: const ValueKey('seb-save-disabled-reason'), reason: l10n.disabledReasonBusy) : null,
        children: [
          if (s.mode != SebMode.off)
            UButton.secondary(
              key: const ValueKey('seb-config-download'),
              onPressed: _busy ? null : _download,
              icon: AppIcons.download,
              label: Text(l10n.sebDownload),
            ),
          UButton(key: const ValueKey('seb-save'), onPressed: _busy ? null : _save, busy: _busy, label: Text(l10n.sebSave)),
        ],
      ),
    );
  }

  /// A list of students with a way to take each off and to add one, keyed by [keyPrefix].
  List<Widget> _studentList(
    AppLocalizations l10n,
    List<SebExempt> students,
    String keyPrefix, {
    required String addLabel,
    required VoidCallback onAdd,
    required ValueChanged<String> onRemove,
  }) => [
    for (final e in students)
      URow(
        key: ValueKey('$keyPrefix-${e.userId}'),
        title: Text(e.displayName),
        padding: EdgeInsets.zero,
        trailing: UIconButton(
          key: ValueKey('$keyPrefix-remove-${e.userId}'),
          tooltip: l10n.sebStudentRemove(e.displayName),
          onPressed: () => onRemove(e.userId),
          icon: AppIcons.x,
        ),
      ),
    Align(
      alignment: AlignmentDirectional.centerStart,
      child: UButton.secondary(key: ValueKey('$keyPrefix-add'), onPressed: onAdd, icon: AppIcons.userPlus, label: Text(addLabel)),
    ),
  ];

  Widget _noLimitsSection(BuildContext context, AppLocalizations l10n, SebSettings s) {
    return _section(
      context,
      l10n.examNoLimitsTitle,
      _studentList(
        l10n,
        s.noLimits,
        'exam-no-limits',
        addLabel: l10n.examNoLimitsAdd,
        onAdd: _addNoLimits,
        onRemove: (id) => _setNoLimits(id, noLimits: false),
      ),
    );
  }

  Widget _exemptSection(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return _section(context, l10n.sebExemptTitle, [
      Text(l10n.sebExemptHelp, style: theme.textTheme.bodyMedium),
      // Off has neither those limits nor the list this names.
      if (_level != _Level.off) Text(l10n.sebExemptLimits, style: theme.textTheme.bodyMedium),
      ..._studentList(
        l10n,
        s.exempt,
        'seb-exempt',
        addLabel: l10n.sebExemptAdd,
        onAdd: _addExempt,
        onRemove: (id) => _setExempt(id, exempt: false),
      ),
    ]);
  }

  Widget _eventsSection(BuildContext context, AppLocalizations l10n, ThemeData theme, SebSettings s) {
    return _section(context, l10n.sebEventsTitle, [
      if (_events.isEmpty) Text(l10n.sebEventsEmpty, key: const ValueKey('seb-events-empty')),
      for (final e in _events)
        URow(
          key: ValueKey('seb-event-${e.id}'),
          title: Text(e.displayName),
          subtitle: Text('${_eventText(l10n, e)} · ${e.at.toLocal().toString().substring(0, 16)}'),
          padding: EdgeInsets.zero,
        ),
      if (_eventsCursor != null) UButton.quiet(key: const ValueKey('seb-events-more'), onPressed: _moreEvents, label: Text(l10n.actMore)),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final s = _settings;
    return UnsavedGuard(
      isDirty: () => _dirty,
      listenable: _edits,
      child: UPage(
        strip: ActivityPageNav(beforeLeave: () async => !_dirty || await UnsavedGuard.confirmDiscard(context)),
        title: Text(l10n.sebTitle),
        actions: [
          UIconButton(key: const ValueKey('seb-reload'), tooltip: l10n.reload, onPressed: _reloadSettings, icon: AppIcons.refreshCw),
        ],
        body: _error != null && s == null
            ? ErrorView(error: _error!, describe: ErrorCodeMapper.describe, onRetry: _load)
            : s == null
            ? const ULoading()
            : PageInsets(
                width: PageWidth.form,
                padding: const EdgeInsets.all(16).clearOfBottom(context),
                builder: (context, padding) => ListView(
                  padding: padding,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: Text(l10n.sebIntro, style: theme.textTheme.bodyMedium),
                    ),
                    if (_previous != null && !_dirty)
                      _section(context, l10n.sebApplyPrevious, [
                        Text(l10n.sebApplyPreviousHint, style: theme.textTheme.bodyMedium),
                        Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: UButton.secondary(
                            key: const ValueKey('seb-apply-previous'),
                            onPressed: _busy ? null : _applyPrevious,
                            label: Text(l10n.sebApplyPrevious),
                          ),
                        ),
                        if (_busy) DisabledReason(key: const ValueKey('seb-apply-disabled-reason'), reason: l10n.disabledReasonBusy),
                      ]),
                    _levelSection(context, l10n, theme, s),
                    if (_level != _Level.off) _monitorSection(context, l10n, theme, s),
                    // D33: verification, features and the optional extras fold away as advanced settings;
                    // the level and the save action stay in view.
                    if (_method != _Method.none)
                      Padding(
                        key: const ValueKey('seb-advanced-section'),
                        padding: const EdgeInsets.only(bottom: 12),
                        child: UExpander(
                          key: const ValueKey('seb-advanced'),
                          title: Text(l10n.sebAdvanced, style: theme.textTheme.titleMedium),
                          subtitle: Text(l10n.sebAdvancedHint, style: theme.textTheme.bodyMedium),
                          children: [
                            const SizedBox(height: 12),
                            if (_method.usesSeb) ..._sebSections(context, l10n, theme, s),
                            if (_method.usesTat) _tatSection(context, l10n, theme, s),
                            _extraSection(context, l10n, theme, s),
                          ],
                        ),
                      ),
                    _actionButtons(context, l10n, theme, s),
                    if (s.mode != SebMode.off)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: Text(l10n.sebDownloadHint, style: theme.textTheme.bodyMedium),
                      ),
                    if (_level != _Level.off) _noLimitsSection(context, l10n, s),
                    _exemptSection(context, l10n, theme, s),
                    _eventsSection(context, l10n, theme, s),
                  ],
                ),
              ),
      ),
    );
  }
}
