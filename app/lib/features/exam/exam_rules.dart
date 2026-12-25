import '../../core/realtime/live_state.dart';
import '../activities/activity_models.dart';

/// Until when the student may write (T-EXAM-14, SDD §22.94): their own deadline, else the class's. Null: no limit.
///
/// The live channel hears of a change first, with one exception. Where the time counts from the student's own start,
/// what it said before that start is null, and the paper, which started it, already knows better.
int? examDeadline(Activity a, LiveActivity? live) {
  final paper = a.myWindow != null || (a.exam?.isPersonal ?? false) ? a.myEndsAt : a.endsAt;
  if (live == null) return paper;
  final personal = live.isPersonal || (a.exam?.isPersonal ?? false);
  if (live.myWindowState == null) return personal || a.myWindow != null ? paper : (live.endsAt ?? a.endsAt);
  if (live.myEndsAt != null || !personal || live.runNo != a.runNo) return live.myEndsAt;
  // Neither a length nor an end for the class any more (reopened without one): this null does mean "no limit".
  final unlimited = live.isPersonal && live.durationSec == null && live.latestEndAt == null && live.myWindowState == 'class';
  return unlimited ? null : paper;
}
