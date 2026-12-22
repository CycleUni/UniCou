import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/l10n/date_text.dart';
import '../../core/platform/safe_launch.dart';
import '../../core/theme/app_icons.dart';
import '../../l10n/gen/app_localizations.dart';
import '../../shared/paper/paper.dart';
import '../../shared/ui/ui.dart';
import '../courses/course_banner.dart';
import 'roster_repository.dart';

String _date(AppLocalizations l10n, int ms) => dateText(l10n, DateTime.fromMillisecondsSinceEpoch(ms));

/// What staff read after a renewal: how many moved, and what could not.
String renewalMessage(AppLocalizations l10n, InviteRenewal r) {
  final parts = [
    if (r.renewed > 0 && r.expiresAt != null) l10n.inviteRenewed(r.renewed, _date(l10n, r.expiresAt!)),
    if (r.activated > 0) l10n.inviteRenewActivated(r.activated),
    if (r.notRenewed > 0) l10n.inviteRenewFailed(r.notRenewed),
  ];
  return parts.isEmpty ? l10n.inviteRenewNone : parts.join('\n');
}

/// Why UniCou refused a merge the student started, in words. (Not the `err_*` messages: those speak to the student.)
String mergeRefusalText(AppLocalizations l10n, MergeRefusal r) => l10n.mergeRefused(_date(l10n, r.at), switch (r.reason) {
  // Recorded before shared courses could be merged (SDD §22.40).
  'auth.errMergeSharedCourse' => l10n.mergeRefusedSharedCourse,
  'auth.errMergeRoleConflict' => l10n.mergeRefusedRole,
  'auth.errMergeBusy' => l10n.mergeRefusedBusy,
  'auth.errMergeProviderConflict' => l10n.mergeRefusedProvider,
  _ => l10n.mergeRefusedOther,
});

/// The lines under a roster row: pending invitation and when it ends, a suspected duplicate, a refused merge, a
/// student number that was typed in or is in conflict.
/// Nothing for an ordinary member. Text wraps, so it holds up on a narrow screen with large type.
class MemberStatus extends StatelessWidget {
  const MemberStatus({super.key, required this.member, required this.warningDays, required this.onShowDuplicates});

  final Member member;
  final int warningDays;
  final VoidCallback onShowDuplicates;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final m = member;
    final expires = m.activated ? null : m.inviteExpiresAt;
    final now = DateTime.now().millisecondsSinceEpoch;
    final expired = expires != null && expires <= now;
    final soon = expires != null && !expired && expires < now + Duration(days: warningDays).inMilliseconds;
    if (m.activated && m.duplicates.isEmpty && m.mergeRefused == null && !m.auditing && !m.isClaimed && !m.isConflict) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (m.auditing) PaperTag(l10n.memberAuditing, key: ValueKey('auditing-${m.userId}')),
          // A conflict reads in words and icon, not only in colour (SDD §22.69).
          if (m.isConflict)
            PaperTag(
              l10n.studentNoStateConflict,
              key: ValueKey('no-conflict-${m.userId}'),
              variant: PaperTagVariant.brick,
              icon: AppIcons.circleAlert,
            )
          else if (m.isClaimed)
            PaperTag(l10n.studentNoStateClaimed, key: ValueKey('no-claimed-${m.userId}'), variant: PaperTagVariant.muted),
          if (!m.activated) PaperTag(l10n.memberNotActivated, variant: PaperTagVariant.muted),
          // "Expiring soon" differs in words and icon, not only in colour.
          if (expires != null)
            _Line(
              key: ValueKey('invite-expiry-${m.userId}'),
              icon: soon || expired ? AppIcons.circleAlert : AppIcons.clock,
              urgent: soon || expired,
              text: expired
                  ? l10n.inviteExpiredOn(_date(l10n, expires))
                  : soon
                  ? l10n.inviteExpiringOn(_date(l10n, expires))
                  : l10n.inviteExpiresOn(_date(l10n, expires)),
            ),
          if (m.mergeRefused != null)
            _Line(key: ValueKey('merge-refused-${m.userId}'), icon: AppIcons.info, text: mergeRefusalText(l10n, m.mergeRefused!)),
          if (m.duplicates.isNotEmpty)
            UTappable(
              key: ValueKey('duplicate-${m.userId}'),
              onTap: onShowDuplicates,
              builder: (context, _) => ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(AppIcons.users, size: 16, color: context.appColors.brick),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        l10n.dupTag,
                        style: TextStyle(color: context.appColors.ink, decoration: TextDecoration.underline),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// D8: the student's own view of an unconfirmed student number — read-only, at the top of the course, saying
/// to ask the teacher (only staff can settle it, SDD §22.69). Nothing for a confirmed or absent number.
/// [state] is the roster state: `claimed` (typed in when joining) or `conflict`.
class MyStudentNoBanner extends StatelessWidget {
  const MyStudentNoBanner({super.key, required this.studentNo, required this.state});

  final String? studentNo;
  final String? state;

  @override
  Widget build(BuildContext context) {
    if (state != 'claimed' && state != 'conflict') return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final conflict = state == 'conflict';
    final no = studentNo ?? '';
    return CourseBanner(
      key: ValueKey(conflict ? 'my-student-no-conflict' : 'my-student-no-claimed'),
      background: conflict ? scheme.errorContainer : scheme.secondaryContainer,
      foreground: conflict ? scheme.onErrorContainer : scheme.onSecondaryContainer,
      icon: AppIcons.circleAlert,
      message: Text(conflict ? l10n.studentNoMineConflict(no) : l10n.studentNoMineClaimed(no)),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({super.key, required this.icon, required this.text, this.urgent = false});
  final IconData icon;
  final String text;
  final bool urgent;

  @override
  Widget build(BuildContext context) {
    final c = context.appColors;
    final color = urgent ? c.brick : c.inkSoft;
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 16, color: color),
          ),
          const SizedBox(width: 6),
          // No line limit (the row's subtitle style would cut the reason off).
          Expanded(
            child: Text(
              text,
              maxLines: 20,
              style: TextStyle(color: color, fontWeight: urgent ? FontWeight.w700 : null),
            ),
          ),
        ],
      ),
    );
  }
}

/// Explains why [member] looks like a duplicate and what staff can actually do. Merging is the student's own action
/// (SDD §22.37, rules in §22.40), so nothing here offers to. True = remove [member] (offered only for a self-joined account
/// whose twin is an invitation still waiting to be claimed).
Future<bool> showDuplicatesDialog(BuildContext context, {required Member member, required String accountCenterUrl}) async {
  final remove = await showUDialog<bool>(
    context: context,
    builder: (context) => _DuplicatesDialog(member: member, accountCenterUrl: accountCenterUrl),
  );
  return remove ?? false;
}

class _DuplicatesDialog extends StatelessWidget {
  const _DuplicatesDialog({required this.member, required this.accountCenterUrl});
  final Member member;
  final String accountCenterUrl;

  bool _selfJoinedTwinOfInvite(DuplicateAccount d) => member.activated && member.joinedVia == 'join_code' && !d.activated;

  String _advice(AppLocalizations l10n, DuplicateAccount d) {
    if (_selfJoinedTwinOfInvite(d)) return l10n.dupAdviceRemoveSelfJoined(d.email);
    if (!member.activated && d.activated) return l10n.dupAdviceTwinActivated(d.email);
    if (member.activated && d.activated) return l10n.dupAdviceBothActivated;
    return l10n.dupAdviceCheck;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final m = member;
    final center = allowedUri(accountCenterUrl, schemes: const {'https'});
    return UDialog(
      key: const ValueKey('duplicates-dialog'),
      title: Text(l10n.dupTitle),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(l10n.dupIntro(m.displayName, m.email)),
          for (final d in m.duplicates) ...[
            const SizedBox(height: 16),
            Text('${d.displayName} · ${d.email}', style: text.titleSmall),
            Text(
              '${d.activated ? l10n.dupActivated : l10n.memberNotActivated} · '
              '${d.reason == 'student_no' ? l10n.dupReasonStudentNo : l10n.dupReasonName}',
              style: text.bodyMedium,
            ),
            const SizedBox(height: 8),
            Text(_advice(l10n, d)),
          ],
          if (m.mergeRefused != null) ...[const SizedBox(height: 16), Text(mergeRefusalText(l10n, m.mergeRefused!))],
          if (center != null) ...[
            const SizedBox(height: 16),
            Text(l10n.dupAccountCenter, style: text.bodyMedium),
            UButton.quiet(
              key: const ValueKey('copy-account-center'),
              icon: AppIcons.copy,
              label: Text(l10n.dupCopyAccountCenter),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: '$center'));
                showToast(context, l10n.copied);
              },
            ),
          ],
        ],
      ),
      actions: [
        UButton.quiet(onPressed: () => Navigator.of(context).pop(false), label: Text(l10n.close)),
        if (m.duplicates.any(_selfJoinedTwinOfInvite))
          UButton.danger(
            key: const ValueKey('duplicate-remove'),
            onPressed: () => Navigator.of(context).pop(true),
            label: Text(l10n.dupRemoveSelfJoined),
          ),
      ],
    );
  }
}
