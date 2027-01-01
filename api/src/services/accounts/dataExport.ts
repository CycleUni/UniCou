/**
 * Download my data (SDD §22.50.1): everything UniCou holds about one person, as JSON. Identity data (password, sign-in
 * methods, devices) belongs to the account (UniAuth) and is not repeated here.
 * Rules, the same as the screens the person already has:
 *  - only their own rows; other people's ids, names and writing are never included;
 *  - anonymous activities are left out entirely (D-05): D1 keeps who answered, a file must not say so;
 *  - only `closed` activities and attendance sheets, and never a course's question, option or answer key (§22.45);
 *    the person's own question sets (§22.72) are theirs and come whole;
 *  - correctness and scores only once revealed (exams) / released (assignments);
 *  - review progress only for revealed questions: a row says the person missed it (or was unsure);
 *  - attendance only for courses that let students see their history (D-19); the weighted grade only where shown.
 */
import { and, asc, eq, inArray, isNull, ne, sql } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  assignments,
  assignmentSubmissions,
  attendanceRecords,
  attendanceSessions,
  calendarFeeds,
  courseMembers,
  courseMessages,
  courses,
  createDb,
  deviceTokens,
  discussionReplies,
  discussionTopics,
  examItemActivity,
  examMonitorBeats,
  examMonitorEvents,
  examMonitorSignals,
  examStudentRules,
  activityItems,
  exportLayouts,
  files,
  gradeSchemes,
  peerReviews,
  personalTimetableEntries,
  personalTimetableHistory,
  responses,
  schools,
  selfTeachers,
  submissions,
  teacherApplications,
  userConsents,
  userSchoolIdentities,
  users,
  runBatch,
} from '../../db';
import { aiChanges } from '../../db/aiChanges';
import { scoreCorrectionChanges, scoreCorrections } from '../../db/regrade';
import { submissionFileIds, submissionLinks } from '../assignments/assignments';
import { gateRows, myReveals, replyRows } from '../assignments/reveal';
import { sebEvents } from '../../db/seb';
import { questionSets } from '../../db/questionSets';
import { reviewStates, studyExams, studyReminders } from '../../db/review';
import { examSettingsOf } from '../../durable-objects/live/policies/exam';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import { audit, type RequestMeta } from '../admin/audit';
import { myGrade } from '../grades/grades';
import { normalizeSetItems } from '../questionSets/media';
import { takenNoSql } from '../roster/studentNo';

const json = (s: string | null): unknown => {
  if (s === null) return null;
  try {
    return JSON.parse(s);
  } catch {
    return null;
  }
};

export async function exportMyData(env: Env, userId: string, meta: RequestMeta = {}) {
  const db = createDb(env.UNICOU_DB);
  const [user] = await db.select().from(users).where(eq(users.id, userId)).limit(1);
  if (!user) throw new AppError('common.errUnauthorized');

  const [school, timetable, consents, devices, feed, applications, selfTeacher, memberships] = await runBatch(db, [
    db
      .select({ name: schools.name })
      .from(schools)
      .where(eq(schools.id, user.schoolId ?? '')),
    db
      .select({
        title: personalTimetableEntries.title,
        weekday: personalTimetableEntries.weekday,
        period_from: personalTimetableEntries.periodFrom,
        period_to: personalTimetableEntries.periodTo,
        location: personalTimetableEntries.location,
        teacher: personalTimetableEntries.teacher,
      })
      .from(personalTimetableEntries)
      .where(eq(personalTimetableEntries.userId, userId))
      .orderBy(asc(personalTimetableEntries.sort)),
    db
      .select({ version: userConsents.version, accepted_at: userConsents.acceptedAt })
      .from(userConsents)
      .where(eq(userConsents.userId, userId)),
    db
      .select({ platform: deviceTokens.platform, app_version: deviceTokens.appVersion, registered_at: deviceTokens.createdAt })
      .from(deviceTokens)
      .where(eq(deviceTokens.userId, userId)),
    db
      .select({
        include_assignments: calendarFeeds.includeAssignments,
        created_at: calendarFeeds.createdAt,
        last_fetched_at: calendarFeeds.lastFetchedAt,
      })
      .from(calendarFeeds)
      .where(eq(calendarFeeds.userId, userId)),
    db
      .select({
        status: teacherApplications.status,
        reject_reason: teacherApplications.rejectReason,
        school_email: teacherApplications.schoolEmail,
        auto_rule: teacherApplications.autoRule,
        created_at: teacherApplications.createdAt,
        reviewed_at: teacherApplications.reviewedAt,
      })
      .from(teacherApplications)
      .where(eq(teacherApplications.userId, userId)),
    db
      .select({ since: selfTeachers.since, notified_at: selfTeachers.notifiedAt })
      .from(selfTeachers)
      .where(eq(selfTeachers.userId, userId)),
    db
      .select({
        course_id: courses.id,
        title: courses.title,
        semester: courses.semester,
        /** SDD §22.71: a course with dates picked by hand, or no end, has no semester. */
        date_mode: courses.dateMode,
        starts_at: courses.termStartsAt,
        ends_at: courses.termEndsAt,
        role: courseMembers.courseRole,
        status: courseMembers.status,
        seat_no: courseMembers.seatNo,
        student_no: courseMembers.studentNo,
        /** What they typed when joining, where somebody else held it (SDD §22.69). */
        student_no_taken: takenNoSql,
        auditing: courseMembers.auditing,
        joined_at: courseMembers.createdAt,
        removed_at: courseMembers.removedAt,
        history_enabled: courses.studentHistoryEnabled,
        course_deleted_at: courses.deletedAt,
      })
      .from(courseMembers)
      .innerJoin(courses, eq(courses.id, courseMembers.courseId))
      .where(eq(courseMembers.userId, userId))
      .orderBy(asc(courseMembers.createdAt)),
  ]);
  const courseIds = memberships.map((m) => m.course_id);

  const [schoolIdentity, layouts, reminder, studyDates, timetableHistory, throughAi] = await runBatch(db, [
    db
      .select({
        school_id: userSchoolIdentities.uniauthSchoolId,
        student_no: userSchoolIdentities.studentNo,
        affiliation: userSchoolIdentities.affiliation,
        verified_at: userSchoolIdentities.verifiedAt,
        auto_teacher_blocked_at: userSchoolIdentities.autoTeacherBlockedAt,
      })
      .from(userSchoolIdentities)
      .where(eq(userSchoolIdentities.userId, userId)),
    // Their own saved export layouts; a course's shared one has user_id ''.
    db
      .select({
        course_id: exportLayouts.courseId,
        kind: exportLayouts.kind,
        config_json: exportLayouts.configJson,
        updated_at: exportLayouts.updatedAt,
      })
      .from(exportLayouts)
      .where(eq(exportLayouts.userId, userId)),
    db
      .select({ hour: studyReminders.hour, last_sent_day: studyReminders.lastSentDay })
      .from(studyReminders)
      .where(eq(studyReminders.userId, userId)),
    db
      .select({ title: studyExams.title, exam_at: studyExams.examAt, created_at: studyExams.createdAt })
      .from(studyExams)
      .where(eq(studyExams.userId, userId))
      .orderBy(asc(studyExams.examAt)),
    db
      .select({
        action: personalTimetableHistory.action,
        title: personalTimetableHistory.title,
        weekday: personalTimetableHistory.weekday,
        period_from: personalTimetableHistory.periodFrom,
        period_to: personalTimetableHistory.periodTo,
        location: personalTimetableHistory.location,
        teacher: personalTimetableHistory.teacher,
        removed_at: personalTimetableHistory.removedAt,
      })
      .from(personalTimetableHistory)
      .where(eq(personalTimetableHistory.userId, userId))
      .orderBy(asc(personalTimetableHistory.removedAt)),
    // A course's change can hold somebody else's name and grade, so only what kind of change it was leaves the system.
    db
      .select({
        course_id: aiChanges.courseId,
        target: aiChanges.target,
        action: aiChanges.action,
        title: sql<string | null>`CASE WHEN ${aiChanges.courseId} IS NULL THEN ${aiChanges.title} END`,
        before: sql<unknown>`CASE WHEN ${aiChanges.courseId} IS NULL THEN ${aiChanges.before} END`,
        after: sql<unknown>`CASE WHEN ${aiChanges.courseId} IS NULL THEN ${aiChanges.after} END`,
        created_at: aiChanges.createdAt,
        undone_at: aiChanges.undoneAt,
      })
      .from(aiChanges)
      .where(eq(aiChanges.actorId, userId))
      .orderBy(asc(aiChanges.createdAt)),
  ]);

  /** Activities whose content about this person may leave the system: finished and attributed. */
  const exportable = and(eq(activities.status, 'closed'), eq(activities.anonymous, false), isNull(activities.deletedAt));
  const answerCols = {
    course_id: activities.courseId,
    activity_id: activities.id,
    activity_title: activities.title,
    kind: activities.kind,
    revealed: activities.revealed,
    settings_json: activities.settingsJson,
    item_id: responses.itemId,
    answer_json: responses.answerJson,
    is_correct: responses.isCorrect,
    score: responses.score,
    submitted_at: responses.submittedAt,
    sender: responses.userId,
    group_id: responses.groupId,
  };

  const [ownAnswers, groupAnswers, papers, attendance, homework, reviews, topics, replies, messages, monitor] = await runBatch(db, [
    db
      .select(answerCols)
      .from(responses)
      .innerJoin(activities, and(eq(activities.id, responses.activityId), eq(activities.runNo, responses.runNo)))
      .where(and(eq(responses.userId, userId), exportable))
      .orderBy(asc(responses.submittedAt)),
    // A group's answer sent by someone else in it is this person's answer too (S-LIVE-08).
    db
      .select(answerCols)
      .from(activities)
      .innerJoin(
        activityGroupSnapshots,
        and(
          eq(activityGroupSnapshots.activityId, activities.id),
          eq(activityGroupSnapshots.runNo, activities.runNo),
          eq(activityGroupSnapshots.userId, userId),
        ),
      )
      .innerJoin(
        responses,
        and(
          eq(responses.activityId, activities.id),
          eq(responses.runNo, activities.runNo),
          eq(responses.respondentKey, sql`'g:' || ${activityGroupSnapshots.groupId}`),
        ),
      )
      .where(and(inList(activities.courseId, courseIds), eq(activities.answerMode, 'group'), ne(responses.userId, userId), exportable))
      .orderBy(asc(responses.submittedAt)),
    db
      .select({
        course_id: activities.courseId,
        activity_id: activities.id,
        activity_title: activities.title,
        kind: activities.kind,
        revealed: activities.revealed,
        status: submissions.status,
        started_at: submissions.startedAt,
        submitted_at: submissions.submittedAt,
        total_score: submissions.totalScore,
      })
      .from(submissions)
      .innerJoin(activities, and(eq(activities.id, submissions.activityId), eq(activities.runNo, submissions.runNo)))
      .where(and(eq(submissions.userId, userId), exportable))
      .orderBy(asc(submissions.submittedAt)),
    // No coordinates or device id (as GET …/me/attendance).
    db
      .select({
        course_id: attendanceSessions.courseId,
        attendance_id: attendanceSessions.id,
        title: attendanceSessions.title,
        opened_at: attendanceSessions.openedAt,
        status: attendanceRecords.status,
        leave_type: attendanceRecords.leaveType,
        checked_in_at: attendanceRecords.checkedInAt,
      })
      .from(attendanceRecords)
      .innerJoin(attendanceSessions, eq(attendanceSessions.id, attendanceRecords.attendanceId))
      .innerJoin(courses, eq(courses.id, attendanceSessions.courseId))
      .where(
        and(
          eq(attendanceRecords.userId, userId),
          eq(attendanceSessions.status, 'closed'),
          isNull(attendanceSessions.deletedAt),
          eq(courses.studentHistoryEnabled, true),
        ),
      )
      .orderBy(asc(attendanceSessions.createdAt)),
    db
      .select({
        course_id: assignments.courseId,
        assignment_id: assignments.id,
        assignment_title: assignments.title,
        max_score: assignments.maxScore,
        released: assignments.scoresReleased,
        file_id: assignmentSubmissions.fileId,
        file_ids_json: assignmentSubmissions.fileIdsJson,
        links_json: assignmentSubmissions.linksJson,
        file_name: files.originalName,
        file_status: files.status,
        submitted_at: assignmentSubmissions.submittedAt,
        version: assignmentSubmissions.version,
        score: assignmentSubmissions.score,
        feedback: assignmentSubmissions.feedback,
        graded_at: assignmentSubmissions.gradedAt,
      })
      .from(assignments)
      .innerJoin(
        assignmentSubmissions,
        and(eq(assignmentSubmissions.assignmentId, assignments.id), eq(assignmentSubmissions.userId, userId)),
      )
      .leftJoin(files, eq(files.id, assignmentSubmissions.fileId))
      .where(
        and(inList(assignments.courseId, courseIds), inArray(assignments.status, ['published', 'closed']), isNull(assignments.deletedAt)),
      )
      .orderBy(asc(assignmentSubmissions.submittedAt)),
    // Reviews this person wrote. Who they were about is another person's data and is left out.
    db
      .select({
        course_id: activities.courseId,
        activity_id: activities.id,
        activity_title: activities.title,
        criterion_id: peerReviews.criterionId,
        score: peerReviews.score,
        comment: peerReviews.comment,
        submitted_at: peerReviews.submittedAt,
      })
      .from(activities)
      .innerJoin(
        peerReviews,
        and(eq(peerReviews.activityId, activities.id), eq(peerReviews.runNo, activities.runNo), eq(peerReviews.reviewerId, userId)),
      )
      .where(and(inList(activities.courseId, courseIds), exportable))
      .orderBy(asc(peerReviews.submittedAt)),
    db
      .select({
        course_id: discussionTopics.courseId,
        topic_id: discussionTopics.id,
        title: discussionTopics.title,
        body: discussionTopics.body,
        created_at: discussionTopics.createdAt,
      })
      .from(discussionTopics)
      .where(and(inList(discussionTopics.courseId, courseIds), eq(discussionTopics.authorId, userId), isNull(discussionTopics.deletedAt))),
    db
      .select({
        course_id: discussionTopics.courseId,
        topic_id: discussionReplies.topicId,
        body: discussionReplies.body,
        created_at: discussionReplies.createdAt,
      })
      .from(discussionTopics)
      .innerJoin(discussionReplies, eq(discussionReplies.topicId, discussionTopics.id))
      .where(
        and(inList(discussionTopics.courseId, courseIds), eq(discussionReplies.authorId, userId), isNull(discussionReplies.deletedAt)),
      ),
    db
      .select({ course_id: courseMessages.courseId, body: courseMessages.body, sent_at: courseMessages.createdAt })
      .from(courseMessages)
      .where(and(inList(courseMessages.courseId, courseIds), eq(courseMessages.senderId, userId)))
      .orderBy(asc(courseMessages.createdAt)),
    db
      .select({
        activity_id: examMonitorEvents.activityId,
        kind: examMonitorEvents.kind,
        client: examMonitorEvents.client,
        os: examMonitorEvents.os,
        browser: examMonitorEvents.browser,
        left_at: examMonitorEvents.leftAt,
        returned_at: examMonitorEvents.returnedAt,
        duration_ms: examMonitorEvents.durationMs,
        after_submit: sql<boolean>`COALESCE(${examMonitorEvents.afterSubmit}, 0) = 1`.mapWith(Boolean),
        received_at: examMonitorEvents.receivedAt,
      })
      .from(activities)
      .innerJoin(
        examMonitorEvents,
        and(
          eq(examMonitorEvents.activityId, activities.id),
          eq(examMonitorEvents.runNo, activities.runNo),
          eq(examMonitorEvents.userId, userId),
        ),
      )
      .where(and(inList(activities.courseId, courseIds), exportable)),
  ]);
  // 0154: the monitor's other signals, and what the SEB page kept (blocked attempts, ways in, the old browser reports).
  const [monitorData, signals, seb, itemActivity, studentRules] = await runBatch(db, [
    db
      .select({
        activity_id: examMonitorBeats.activityId,
        first_seen_at: examMonitorBeats.firstSeenAt,
        last_seen_at: examMonitorBeats.lastSeenAt,
        gap_ms: examMonitorBeats.gapMs,
        handed_in_at: examMonitorBeats.handedInAt,
      })
      .from(activities)
      .innerJoin(
        examMonitorBeats,
        and(
          eq(examMonitorBeats.activityId, activities.id),
          eq(examMonitorBeats.runNo, activities.runNo),
          eq(examMonitorBeats.userId, userId),
        ),
      )
      .where(and(inList(activities.courseId, courseIds), exportable)),
    db
      .select({
        activity_id: examMonitorSignals.activityId,
        kind: examMonitorSignals.kind,
        action: examMonitorSignals.action,
        count: examMonitorSignals.count,
        suspicious: sql<boolean>`${examMonitorSignals.suspicious} = 1`.mapWith(Boolean),
        duration_ms: examMonitorSignals.durationMs,
        internal: sql<boolean>`COALESCE(${examMonitorSignals.internal}, 0) = 1`.mapWith(Boolean),
        after_submit: sql<boolean>`COALESCE(${examMonitorSignals.afterSubmit}, 0) = 1`.mapWith(Boolean),
        client: examMonitorSignals.client,
        at: examMonitorSignals.at,
        received_at: examMonitorSignals.receivedAt,
      })
      .from(activities)
      .innerJoin(
        examMonitorSignals,
        and(
          eq(examMonitorSignals.activityId, activities.id),
          eq(examMonitorSignals.runNo, activities.runNo),
          eq(examMonitorSignals.userId, userId),
        ),
      )
      .where(and(inList(activities.courseId, courseIds), exportable)),
    db
      .select({
        activity_id: sebEvents.activityId,
        reason: sebEvents.reason,
        enforced: sebEvents.enforced,
        user_agent: sebEvents.userAgent,
        created_at: sebEvents.createdAt,
      })
      .from(activities)
      .innerJoin(sebEvents, and(eq(sebEvents.activityId, activities.id), eq(sebEvents.userId, userId)))
      .where(and(inList(activities.courseId, courseIds), exportable))
      .orderBy(asc(sebEvents.createdAt)),
    db
      .select({
        activity_id: examItemActivity.activityId,
        totals: examItemActivity.totals,
        total_ms: examItemActivity.totalMs,
        total_changes: examItemActivity.totalChanges,
        received_at: examItemActivity.receivedAt,
      })
      .from(activities)
      .innerJoin(
        examItemActivity,
        and(
          eq(examItemActivity.activityId, activities.id),
          eq(examItemActivity.runNo, activities.runNo),
          eq(examItemActivity.userId, userId),
        ),
      )
      .where(and(inList(activities.courseId, courseIds), exportable)),
    // The limits a teacher lifted for them, of the same exams as the rest: an exam not yet closed is not given away.
    db
      .select({
        activity_id: examStudentRules.activityId,
        no_limits: examStudentRules.noLimits,
        set_at: examStudentRules.setAt,
      })
      .from(activities)
      .innerJoin(examStudentRules, and(eq(examStudentRules.activityId, activities.id), eq(examStudentRules.userId, userId)))
      .where(and(inList(activities.courseId, courseIds), exportable)),
  ]);

  // Review progress (§22.52). Never for an anonymous activity, and not before the answer is revealed.
  const review = await db
    .select({
      course_id: activities.courseId,
      activity_id: activities.id,
      activity_title: activities.title,
      item_id: reviewStates.itemId,
      step: reviewStates.step,
      due_at: reviewStates.dueAt,
      reviewed_at: reviewStates.reviewedAt,
    })
    .from(reviewStates)
    .innerJoin(activityItems, eq(activityItems.id, reviewStates.itemId))
    .innerJoin(activities, and(eq(activities.id, activityItems.activityId), eq(activities.runNo, reviewStates.runNo)))
    .where(and(eq(reviewStates.userId, userId), exportable, eq(activities.revealed, true)))
    .orderBy(asc(reviewStates.reviewedAt));

  const sets = await db
    .select({
      title: questionSets.title,
      created_at: questionSets.createdAt,
      updated_at: questionSets.updatedAt,
      last_viewed_at: questionSets.lastViewedAt,
      clear_notified_at: questionSets.clearNotifiedAt,
      questions: questionSets.itemsJson,
      progress: questionSets.progressJson,
      practice_history: questionSets.historyJson,
      // Whether it is shared; the link itself is a secret and stays out of files.
      shared: sql<number>`${questionSets.shareToken} IS NOT NULL`,
    })
    .from(questionSets)
    .where(eq(questionSets.ownerId, userId))
    .orderBy(asc(questionSets.createdAt));

  // Their pictures (§22.95); `media_file_id` in the questions is the id here.
  const setPictures = await db
    .select({
      id: files.id,
      name: files.originalName,
      content_type: files.contentType,
      size_bytes: files.sizeBytes,
      status: files.status,
      created_at: files.createdAt,
    })
    .from(files)
    .where(and(eq(files.ownerId, userId), eq(files.purpose, 'set_media'), inArray(files.status, ['pending', 'committed'])))
    .orderBy(asc(files.createdAt));

  // Corrections of their own exam scores (§22.58), under the same condition as the score itself.
  const correctionRows = await db
    .select({
      course_id: activities.courseId,
      activity_id: activities.id,
      activity_title: activities.title,
      item_id: scoreCorrections.itemId,
      reason: scoreCorrections.reason,
      corrected_at: scoreCorrections.createdAt,
      item_before: scoreCorrectionChanges.itemBefore,
      item_after: scoreCorrectionChanges.itemAfter,
      total_before: scoreCorrectionChanges.totalBefore,
      total_after: scoreCorrectionChanges.totalAfter,
      settings_json: activities.settingsJson,
    })
    .from(scoreCorrectionChanges)
    .innerJoin(scoreCorrections, eq(scoreCorrections.id, scoreCorrectionChanges.correctionId))
    .innerJoin(activities, and(eq(activities.id, scoreCorrections.activityId), eq(activities.runNo, scoreCorrections.runNo)))
    .where(and(eq(scoreCorrectionChanges.userId, userId), exportable, eq(activities.revealed, true)))
    .orderBy(asc(scoreCorrections.createdAt));
  // SDD §22.94: an exam that shows its total only has no marks by question, here either.
  const corrections = correctionRows.flatMap(({ settings_json, ...x }) => (examSettingsOf(settings_json).review === 'score' ? [] : [x]));

  // The weighted grade is computed, not stored: only for courses that show it to this student.
  const shown = await db
    .select({ course_id: gradeSchemes.courseId })
    .from(gradeSchemes)
    .where(
      and(
        inList(
          gradeSchemes.courseId,
          memberships.filter((m) => m.role === 'student' && m.status === 'active' && m.course_deleted_at === null).map((m) => m.course_id),
        ),
        eq(gradeSchemes.visibleToStudents, true),
      ),
    );
  const grades = [];
  for (const { course_id } of shown) {
    const g = await myGrade(env, course_id, userId);
    grades.push({ course_id, total: g.total, auditing: g.auditing, components: g.components, scores: g.scores });
  }

  const answers = [...ownAnswers, ...groupAnswers].map(
    ({ revealed, settings_json, answer_json, is_correct, score, sender, group_id, ...a }) => {
      const review = a.kind === 'exam' ? examSettingsOf(settings_json).review : 'full';
      return {
        ...a,
        answer: json(answer_json),
        ...(group_id === null ? {} : { group_answer: true, sent_by_me: sender === userId }),
        ...(revealed && review === 'full' ? { is_correct } : {}),
        ...(revealed && review !== 'score' ? { score } : {}),
      };
    },
  );

  const homeworkIds = homework.map((h) => h.assignment_id);
  // Every file of a submission (several since 0004): its name, and whether it was removed once its retention ended (§12.6).
  const hwFileIds = homework.flatMap((h) => submissionFileIds({ fileId: h.file_id, fileIdsJson: h.file_ids_json }));
  const hwFiles = new Map(
    hwFileIds.length === 0
      ? []
      : (
          await db.select({ id: files.id, name: files.originalName, status: files.status }).from(files).where(inList(files.id, hwFileIds))
        ).map((f) => [f.id, f] as const),
  );
  const [gateRead, replyRead] = await runBatch(db, [gateRows(db, homeworkIds), replyRows(db, userId, homeworkIds)]);
  const reveal = myReveals(gateRead, replyRead, homeworkIds);

  const data = {
    format: 'unicou.my-data',
    version: 1,
    generated_at: now(),
    profile: {
      user_id: user.id,
      email: user.email,
      display_name: user.displayName,
      username: user.username,
      avatar_url: user.avatarUrl,
      avatar_visibility: user.avatarVisibility,
      student_no: user.defaultStudentNo,
      role: user.role,
      school: school[0]?.name ?? null,
      created_at: user.createdAt,
    },
    settings: {
      locale: user.locale,
      notifications: json(user.notifyPrefsJson),
      timetable_visibility: user.timetableVisibility,
      friend_requests_open: user.friendRequestsOpen,
      periods: json(user.periodsJson),
      calendar_feed: feed[0] ?? null,
      push_devices: devices,
      study_reminder: reminder[0] ?? null,
      export_layouts: layouts.map(({ config_json, ...l }) => ({ ...l, layout: json(config_json) })),
    },
    school_identity: schoolIdentity[0] ?? null,
    personal_timetable: timetable,
    personal_timetable_history: timetableHistory.map((h) => ({ ...h, removed_at: h.removed_at.getTime() })),
    ai_tool_changes: throughAi.map((c) => ({
      ...c,
      created_at: c.created_at.getTime(),
      undone_at: c.undone_at?.getTime() ?? null,
    })),
    study_exams: studyDates,
    review_progress: review,
    question_sets: sets.map((q) => ({
      ...q,
      questions: normalizeSetItems(q.questions),
      shared: Boolean(q.shared),
      created_at: q.created_at.getTime(),
      updated_at: q.updated_at.getTime(),
      last_viewed_at: q.last_viewed_at.getTime(),
      clear_notified_at: q.clear_notified_at?.getTime() ?? null,
    })),
    question_set_pictures: setPictures,
    terms_accepted: consents,
    teacher_applications: applications,
    /** Made themselves a teacher and has no course yet (§22.108). */
    self_teacher: selfTeacher[0] ?? null,
    courses: memberships.map(({ history_enabled, course_deleted_at, ...m }) => ({
      ...m,
      deleted: course_deleted_at !== null,
      // false: the teacher turned off the history view, so this course's attendance is not listed below.
      attendance_included: history_enabled,
    })),
    grades,
    attendance,
    submissions: papers.map(({ revealed, total_score, ...p }) => ({ ...p, ...(revealed ? { total_score } : {}) })),
    answers,
    score_corrections: corrections,
    assignment_submissions: homework.map(
      ({ released, score, feedback, graded_at, max_score, file_ids_json, links_json, file_status, ...h }) => {
        const reply = reveal.replies.get(h.assignment_id);
        const ids = submissionFileIds({ fileId: h.file_id, fileIdsJson: file_ids_json });
        return {
          ...h,
          file_names: ids.map((id) => hwFiles.get(id)?.name ?? null),
          links: submissionLinks(links_json),
          files_expired: file_status === 'expired',
          max_score,
          ...(reveal.visible(h.assignment_id, released) && graded_at !== null
            ? { score: max_score === null ? null : score, feedback, graded_at }
            : {}),
          // Feedback-first (§22.61): what the student did with the feedback.
          ...(reply ? { feedback_response: reply } : {}),
        };
      },
    ),
    peer_reviews_written: reviews,
    discussion_topics: topics,
    discussion_replies: replies,
    messages_sent: messages,
    exam_monitor_events: monitor,
    exam_monitor_signals: signals,
    exam_monitor_data: monitorData,
    exam_item_activity: itemActivity.map((r) => ({ ...r, received_at: r.received_at.getTime() })),
    exam_student_rules: studentRules.map((r) => ({ ...r, set_at: r.set_at.getTime() })),
    seb_events: seb,
  };

  await audit(env, {
    actorId: userId,
    action: 'account.data_export',
    targetType: 'user',
    targetId: userId,
    details: { courses: data.courses.length, answers: answers.length },
    ...meta,
  });
  return data;
}
