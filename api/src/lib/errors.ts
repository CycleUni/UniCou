/**
 * Error model (SDD §9.1, §7 #17). Response body: { error: { code, ...extra } }.
 * Codes follow `<domain>.err<Name>`; the frontend maps them to `err_<domain>_err<Name>` l10n keys.
 * Every code thrown anywhere must be listed in ERROR_CODES (exported for the client by M0-B09).
 */
import type { ContentfulStatusCode } from 'hono/utils/http-status';

export const ERROR_CODES = {
  'common.errNotFound': 404,
  'common.errValidation': 400,
  'common.errPayloadTooLarge': 413,
  'common.errUnsupportedMediaType': 415,
  'common.errForbiddenOrigin': 403,
  'common.errForbidden': 403,
  'common.errUnauthorized': 401,
  'common.errThrottled': 429,
  'common.errIdempotencyRequired': 400,
  'common.errIdempotencyMismatch': 422,
  'common.errConflict': 409,
  /** SDD §22.73: there are `max` of `what` already (lib/caps.ts). */
  'common.errLimitReached': 409,
  'common.errInternal': 500,
  'common.errUnavailable': 503,

  'auth.errInvalidCredentials': 401,
  'auth.errTokenExpired': 401,
  'auth.errSessionRevoked': 401,
  'auth.errSessionExpired': 401,
  'auth.errRecentSignInRequired': 401,
  'auth.errAccountDisabled': 403,
  /** The current POLICY.TERMS_VERSION has not been accepted: only GET /me, POST /me/terms, DELETE /me and sign-out work. */
  'auth.errTermsRequired': 403,
  /** POST /me/terms named a version that is not the current one (the documents changed while they were open). */
  'auth.errTermsOutdated': 409,
  'auth.errClientMismatch': 400,
  /** An exam-only session (Safe Exam Browser / Take a Test sign-in, docs/05-seb-api.md §4.2) asked for anything but its exam. */
  'auth.errExamSessionScope': 403,
  /** The exam-only session is over: the student's time on the exam is up, or its cap is reached. Not refreshed. */
  'auth.errExamSessionEnded': 401,
  'auth.errDuplicateRefreshCookie': 400,
  /** Google sign-in: GOOGLE_CLIENT_ID unset (503), or Google's keys unreachable (thrown with status 503 too). */
  'auth.errGoogleNotConfigured': 503,
  /** The credential is not a valid Google ID token for this app. */
  'auth.errGoogleTokenInvalid': 401,
  /** AUTH_BACKEND=uniauth: the CycleUni account's e-mail address was never confirmed. */
  'auth.errEmailNotVerified': 403,
  /** POST /auth/uniauth/exchange: the one-time code from CycleUni is unknown, used, expired or not for this verifier. */
  'auth.errSignInCodeInvalid': 400,
  /** The Google account has no verified address. */
  'auth.errGoogleEmailUnverified': 403,
  /** The address belongs to an account linked to a different Google account. */
  'auth.errGoogleAccountMismatch': 409,
  'auth.errAppleNotConfigured': 503,
  'auth.errAppleTokenInvalid': 401,
  'auth.errAppleAccountMismatch': 409,
  /** POST /auth/rebind: the rebind token is invalid, expired or no longer matches the account. */
  'auth.errRebindTokenInvalid': 400,
  'auth.errDeleteOwnsCourses': 409,
  'auth.errSecondFactorRequired': 403,
  'auth.errSecondFactorEnrolRequired': 403,
  'auth.errPasskeyChallenge': 400,
  'auth.errPasskeyInvalid': 401,
  'auth.errPasskeyLast': 409,
  'auth.errPasskeyLimit': 409,
  'auth.errIdentityTaken': 409,
  'auth.errLastSignInMethod': 409,
  /** One account is staff and the other a student of the same course. */
  'auth.errMergeRoleConflict': 409,
  'auth.errMergeBusy': 409,
  /** The account to be absorbed is banned or not active. */
  'auth.errMergeSuspended': 409,
  'auth.errMergeTokenInvalid': 400,
  /** create_account: false (admin console) and no account has this address. */
  'auth.errGoogleNoAccount': 404,
  /** Password change on an account without a password (created by Google / Apple sign-in). */
  'auth.errNoPassword': 409,
  'auth.errReauthWrongAccount': 403,
  /** AUTH_BACKEND=uniauth: sign-in methods, merging and deleting the account are done in UniAuth's account center. */
  'auth.errManagedByAccountCenter': 409,
  /** School sign-in (SDD §22.20): the account with this address is linked to another account at the same school. */
  'auth.errSchoolAccountMismatch': 409,
  /** School sign-in: the address belongs to an account the school's provider may not claim (not its domain, or an admin). */
  'auth.errSchoolEmailTaken': 409,
  /** School sign-in is not set up (or is off) for this school. */
  'auth.errSchoolSsoUnavailable': 404,
  /** The school's provider refused, the flow expired or was replayed, or its answer did not verify. */
  'auth.errSchoolSsoFailed': 401,
  /** AUTH_BACKEND=uniauth: the school whose password UniAuth checks did not answer. Not a wrong password. */
  'auth.errSchoolUnreachable': 503,
  /** The school's provider did not say who signed in (no subject or e-mail in its answer). */
  'auth.errSchoolSsoNoEmail': 422,
  /** The native app's one-time sign-in code is unknown, used, expired, or not for this verifier. */
  'auth.errSchoolHandoffInvalid': 401,

  'courses.errJoinCodeInvalid': 404,
  /** Join by code: the student number belongs to an unclaimed roster invitation (`email_domain`); sign in with that address. */
  'courses.errClaimInvitation': 409,
  /** SDD §22.13: no active account has this username. */
  'friends.errUserNotFound': 404,
  'friends.errSelf': 409,
  'friends.errAlreadyFriends': 409,
  'friends.errTooMany': 409,
  'friends.errNotFriends': 403,
  /** The user does not take requests by username (friend_requests_open off); a friend pass still works. */
  'friends.errRequestsClosed': 403,
  /** Friend pass (QR) malformed, forged, or its holder is gone. */
  'friends.errPassInvalid': 400,
  /** Friend pass older than the current step ± 1 while its holder has friend_requests_open off. */
  'friends.errPassExpired': 410,
  /** The friend set their timetable to private. */
  'friends.errTimetableHidden': 403,
  /** C-FBK-03 (SDD §22.29): the calendar link is unknown, was reset or turned off (also PATCH with no feed on). */
  'calendar.errFeedNotFound': 404,
  /** PATCH /me username: taken by another account / on the reserved list. */
  'users.errUsernameTaken': 409,
  'users.errUsernameReserved': 409,
  /** SDD §22.42: PATCH /me school_id by a school admin, or by someone bound to another school by its sign-in. */
  'users.errSchoolManaged': 409,
  /** SDD §22.33: POST /me/teacher-application by an account that already is a teacher. */
  'users.errAlreadyTeacher': 409,
  /** SDD §22.33: the user already has a pending teacher application (withdraw it to submit another). */
  'users.errTeacherApplicationPending': 409,
  /** SDD §22.114: the invitation link is unknown, ended or expired (one answer for all three). */
  'users.errTeacherInviteInvalid': 404,
  /** SDD §22.114: the account is bound by its school sign-in to another school than the invitation's. */
  'users.errTeacherInviteOtherSchool': 409,
  // Public play (no sign-in): unknown / switched-off code, activity not eligible, unknown guest.
  'public.errCodeInvalid': 404,
  'public.errNotAllowed': 409,
  'public.errGuestInvalid': 401,
  'courses.errRosterFull': 409,
  /** SDD §22.73: the course has COURSE_STAFF_MAX teachers and TAs (invited ones included); `max`. */
  'courses.errStaffLimit': 409,
  /** SDD §22.62: COURSES_PER_TERM_MAX courses created in this term already. */
  'courses.errTermCourseLimit': 409,
  /** SDD §22.51.3: the course's slide storage or deck count is full. */
  'slides.errQuota': 409,
  'courses.errNotStudentAccount': 403,
  /** T-CRS-08 (D-19): the course hides students' own history. */
  'courses.errHistoryDisabled': 403,
  /** SDD §22.11: the course is archived (read-only): no joining, live units, assignments, announcements or draws. */
  'courses.errArchived': 409,
  /** SDD §22.39: the primary teacher deleted their account; a platform admin assigns a new one before it can be unarchived. */
  'courses.errOwnerDeleted': 409,
  /** SDD §22.39: assigning a teacher to a course whose primary teacher is still there. */
  'courses.errOwnerActive': 409,
  /** Copying questions between courses of different schools (T-CRS-07, T-EXAM-08; SDD §22.31). */
  'courses.errCrossSchool': 403,

  /** T-AUTH-02 (D-11): only global ta / teacher accounts can be TAs. */
  'tas.errNotEligible': 409,
  'tas.errIsOwner': 409,
  'teachers.errNoAccount': 404,
  'teachers.errNotTeacher': 409,
  'teachers.errPrimary': 409,
  'courses.errPrimaryOnly': 403,
  'courses.errNotSample': 409,
  'courses.errSampleHasMembers': 409,

  'roster.errNotStudentAccount': 409,
  /** Renewing one invitation: that member has already signed in, or the invitation has no end. */
  'roster.errInviteNotPending': 409,
  'roster.errCannotRemoveStaff': 409,
  'roster.errImportNotPending': 409,
  'roster.errImportInProgress': 409,
  'roster.errImportConflict': 409,
  'roster.errFrozen': 409,

  /** T-QST-14 question import (SDD §22.27): the file is not a readable csv / xlsx, lacks the question-type / question columns, or has no rows. */
  'qimport.errUnreadable': 400,
  'qimport.errNoHeader': 400,
  'qimport.errEmpty': 400,
  /** More than QUESTION_IMPORT_MAX_ROWS questions (`extra.max`). */
  'qimport.errTooManyRows': 400,
  /** Commit of a file with invalid rows (`extra.errors`, as in the preview); nothing is written. */
  'qimport.errInvalidRows': 422,
  /** QTI (SDD §22.56): the package is too big once unpacked / the bank is too big, or has nothing, to export. */
  'qimport.errTooLarge': 413,
  'qimport.errExportTooLarge': 413,
  'qimport.errNothingToExport': 409,

  /** Personal question sets (SDD §22.72): the person already has QUESTION_SETS_MAX (`extra.max`). */
  'qset.errTooMany': 409,
  /** All their sets together would pass QUESTION_SETS_TOTAL_MAX_BYTES (`extra.max_bytes`, `extra.used_bytes`). */
  'qset.errStorageFull': 409,
  /** A share link that is wrong, turned off, replaced, or whose owner is gone or blocked (SDD §22.82): one answer for all of them. */
  'qset.errShareNotFound': 404,

  'group.errNameTaken': 409,
  'group.errTooMany': 409,

  'admin.errSelfModify': 409,
  /** Docs/04-admin.md §2: school admins cannot modify admin accounts, grant roles above teacher, or set admin_scope. */
  'admin.errForbiddenTarget': 403,
  /** Docs/04-admin.md §4.3: a school admin that is not assigned to a school has nothing to manage. */
  'admin.errNoSchool': 403,
  /** An administrator of several schools asked for something of one school without saying which (`school_id`). */
  'admin.errSchoolRequired': 400,
  /** AUTH_BACKEND=uniauth: a school's administrators are granted in UniAuth, not with admin_scope here. */
  'admin.errRolesInUniauth': 409,
  /** SDD §22.33: approving / rejecting a teacher application that is no longer pending (`status` says what it is). */
  'admin.errApplicationClosed': 409,
  /** A school that still has members cannot be deleted. */
  'admin.errSchoolInUse': 409,
  'admin.errSchoolNameTaken': 409,
  /** The school's OpenID discovery document could not be fetched or is not one. */
  'admin.errSsoDiscoveryFailed': 422,
  /** Roster file: a row is missing a required column, or the file has no rows (details in extra.rows). */
  'admin.errRosterInvalid': 400,
  /** The school's enrollment API could not be reached or answered something other than the expected JSON. */
  'admin.errRosterSourceFailed': 502,
  /** SDD §22.116: the school already has an import that is not finished (`run_id`). */
  'admin.errImportRunExists': 409,
  /** The import is not in a state that allows this (`status` says what it is). */
  'admin.errImportState': 409,
  /** A guard holds the import: applying it needs `accept_held` (`held` lists why). */
  'admin.errImportHeld': 409,
  /** Not every announced row has arrived (`received`, `expected`). */
  'admin.errImportIncomplete': 409,
  /** A platform admin checked this import, so only a platform admin applies it. */
  'admin.errImportPlatformOnly': 403,
  /** SDD §22.117: a term of the school has this code already, or some of these days. */
  'admin.errTermExists': 409,
  'admin.errTermOverlap': 409,

  'attendance.errClosed': 409,
  'attendance.errAnotherOpen': 409,
  'attendance.errNotOpenable': 409,
  'attendance.errNotStarted': 409,
  'attendance.errNotEditable': 409,
  'attendance.errSettling': 409,
  'attendance.errLocationRequired': 400,
  'attendance.errCodeInvalid': 400,
  'attendance.errCodeNotEnabled': 409,
  /** Used as the `fields.radius_m` key of common.errValidation (SDD §9.3, §10.12). */
  'attendance.errRadiusRange': 422,

  'live.errBadMessage': 400,
  'live.errStillOpen': 409,
  /** Photo answers already removed / already kept for the longest time allowed (SDD §12.6). */
  'live.errImagesExpired': 409,
  'live.errImagesKeepMax': 409,
  'live.errSettling': 409,
  'live.errNotEditable': 409,
  'live.errNotOpenable': 409,
  'live.errNotSchedulable': 409,
  'live.errClosed': 409,
  'live.errTimeUp': 409,
  'live.errAlreadyAnswered': 409,
  /** SDD §22.49: between the two votes of peer instruction nobody answers. */
  'live.errDiscussing': 409,
  /** SDD §22.49: confidence, two rounds and transfer checks need one choice question answered individually. */
  'learning.errNotSupported': 409,
  /** The answer is already shown, so a second vote would only copy it. */
  'learning.errRevealed': 409,
  'learning.errNoDiscussion': 409,
  /** No transfer question is linked (or it was deleted). */
  'learning.errNoTransfer': 409,
  /** The linked transfer question was already played: reset it or link another. */
  'learning.errTransferNotReady': 409,
  /** SDD §22.52: the question is not up for review yet (or was just answered). */
  'review.errNotDue': 409,
  /** What an AI tool changed (docs/11 §8) cannot be taken back: done already, nothing to do it with, changed by somebody since, or refused (`reason`). */
  'aiChanges.errAlreadyUndone': 409,
  'aiChanges.errCannotUndo': 409,
  'aiChanges.errChangedSince': 409,
  'aiChanges.errUndoFailed': 409,
  'review.errTooManyExams': 409,
  'live.errInvalidAnswer': 400,
  'live.errExtendBeyondCap': 422,
  'live.errNotRevealed': 403,

  /** T-INT-01/02: nobody eligible (no active students, no non-empty group, or no respondents in the current run). */
  'draw.errEmptyPool': 409,
  /** scope=answered on an anonymous activity would reveal who answered (D-05). */
  'draw.errAnonymous': 409,
  /** SDD §22.18: class feedback is switched off (a student's tap, or a reset). */
  'feedback.errClosed': 409,
  /** SDD §22.57: the 30 seconds are over (or no pulse is running). */
  'feedback.errPulseOver': 409,
  /** SDD §22.57.2: the teacher stopped taking answers to decide what to do next. */
  'live.errHeld': 409,
  /** SDD §22.57.2: this card was already acted on (or there is none to act on). */
  'learning.errNoCard': 409,
  /** SDD §22.21: the Q&A wall is switched off (a question or a vote). */
  'qa.errClosed': 409,
  /** SDD §22.21: the wall holds LIVE_QA_MAX_QUESTIONS, or the student has LIVE_QA_MAX_PER_USER visible questions. */
  'qa.errFull': 409,
  /** SDD §22.21: within LIVE_QA_ASK_COOLDOWN of the student's previous question. */
  'qa.errTooFast': 429,
  /** SDD §22.21: a student upvoting their own question. */
  'qa.errOwnQuestion': 409,
  /** SDD §22.21: no such question on the wall (deleted, hidden from students, or the wall was cleared). */
  'qa.errNotFound': 404,

  'export.errNotReady': 409,
  'export.errExpired': 410,
  /** The course has not turned on students' view of their weighted grade (T-GRD-08, SDD §22.19). */
  'grades.errHidden': 403,
  'grades.errGradebookUnreadable': 400,
  'grades.errReportStale': 409,

  /** Learning alerts (SDD §22.23): one care message per alert episode. */
  'alerts.errCareAlreadySent': 409,
  /** The student left the course or has no device to receive the care message: reach out another way. */
  'alerts.errNoDevice': 409,
  /** Early-warning draft (SDD §22.60): the student has nothing to confirm, or no confirmed student to hand over. */
  'earlyWarning.errNotListed': 409,
  'earlyWarning.errNothingConfirmed': 409,

  'upload.errTypeNotAllowed': 415,
  'upload.errContentMismatch': 415,
  'upload.errAlreadyUploaded': 409,
  'upload.errTokenInvalid': 401,
  'upload.errLengthRequired': 411,
  'upload.errNotAvailable': 404,

  'hw.errPastDue': 403,
  'hw.errNotPublished': 409,
  'hw.errFileInvalid': 400,
  /** A score needs the assignment's full marks (T-HW-03). */
  'hw.errNoMaxScore': 409,
  /** Only a submission can be graded (T-HW-03). */
  'hw.errNotSubmitted': 409,
  /** Feedback-first (SDD §22.61): not switched on for this assignment. */
  'hw.errRevealOff': 409,
  /** Switching it on: scores already released / the assignment still takes submissions / `count` submissions lack a score or feedback. */
  'hw.errRevealReleased': 409,
  'hw.errRevealStillOpen': 409,
  'hw.errRevealUngraded': 409,
  /** The response deadline has passed (or, for a reminder, the scores are already out). */
  'hw.errRevealClosed': 409,
  /** While it is on the graded submission cannot be replaced. */
  'hw.errRevealLocked': 409,
  /** The submitted files are already removed / already kept for the longest time allowed (SDD §12.6). */
  'hw.errFilesExpired': 409,
  'hw.errKeepMax': 409,
  'hw.errRevealNotGraded': 409,
  /** One response only. */
  'hw.errRevealResponded': 409,
  'hw.errRevealNoRevision': 409,
  'hw.errRevealNoResponse': 409,
  'hw.errRevealRemindedRecently': 409,

  'announce.errFileInvalid': 400,
  /** The topic is closed to replies (staff may still reply). */
  'discuss.errClosed': 409,
  /** The teacher has not opened messages for the course: students cannot write. */
  'discuss.errMessagesClosed': 409,
  'live.errTicketInvalid': 401,

  // M5-B05: quick questions, question sets, review, reset
  /** Sets are answered with POST /submission, question/quick with POST /responses. */
  'live.errKindMismatch': 409,
  /** Review data and reset need a settled (`closed`) run. */
  'live.errNotClosed': 409,

  // M5-B04: group answering
  /** Group activity and the student is in no group of its D-14 snapshot (SDD §10.4 rule 4). */
  'live.errNoGroup': 409,

  // M5-B07: peer review (T-PEER-01～04, S-PEER-01～02)
  /** A peer endpoint was called for an activity whose kind is not `peer`. */
  'peer.errNotPeer': 409,
  /** The target is not reviewable right now: group not among the open targets, wrong target type for the mode, or not a teammate. */
  'peer.errNotTarget': 409,
  /** Inter-group review of the reviewer's own group. */
  'peer.errOwnGroup': 409,
  /** Intra-group review of oneself. */
  'peer.errSelfReview': 409,
  // M5-B06: scored exams and grading
  /** Grading / exam statistics on an activity that is not a scored exam. */
  'exam.errNotExam': 409,
  /** Choice items are scored automatically (T-EXAM-03); only text / image items are graded by hand. */
  'exam.errAutoScored': 409,
  /** The response belongs to an earlier run (before a reset, T-LIVE-13); it can no longer be graded. */
  'exam.errStaleRun': 409,
  /** Proctoring events are taken only while the exam is open (T-EXAM-09, S-EXAM-03); the client drops its queue. */
  'exam.errMonitorClosed': 409,
  /** Proctoring is off for this exam (T-EXAM-11, SDD §22.30): nothing is recorded; the client drops its queue. */
  'exam.errMonitorOff': 409,
  /** T-EXAM-07 (SDD §22.31): a text key cannot change while the exam is open; change it once it has ended. */
  'exam.errKeyWhileOpen': 409,
  // SDD §22.32: per-student draws (T-EXAM-13) and individual windows (T-EXAM-14)
  /** An answer (or a grade) names an item that is not on this student's paper. */
  'exam.errItemNotAssigned': 409,
  /** The window's student is not an active student of the course. */
  'exam.errNotStudent': 409,
  /** The student has handed in and the exam does not allow revising: no window (a make-up is not a re-take). */
  'exam.errAlreadySubmitted': 409,
  /** An extension on an exam that has already closed: set a make-up window instead. */
  'exam.errWindowExpired': 409,
  /** This run was revealed once (even if un-revealed since): windows may only shrink or be removed. */
  'exam.errEverRevealed': 409,
  /** Refused while a restricted make-up reopen is running (grading, key, reveal, revise, extend, reset, edit). */
  'exam.errMakeupOpen': 409,
  /** Reveal (or reset without confirm_windows) while students still have a window ahead; details list them. */
  'exam.errWindowsPending': 409,
  /** A proctoring event after the paper was handed in (beyond the post-submit grace) and not being revised. */
  'exam.errMonitorSubmitted': 409,
  // SDD §22.58: retroactive corrections of a closed exam
  /** This correction cannot be made on this kind of question (e.g. "also accept" on a multiple-choice item). */
  'exam.errCorrectionUnsupported': 409,
  /** Nothing would change: neither the key nor anyone's score. */
  'exam.errCorrectionNoChange': 409,
  /** Answers, grades or the roster freeze changed since the preview: preview again. */
  'exam.errCorrectionStale': 409,
  /** The course roster is frozen (§22.43): applying needs `acknowledge_frozen: true`. */
  'exam.errCorrectionRosterFrozen': 409,
  'exam.errAppealPending': 409,
  'exam.errAppealUnavailable': 409,
  'exam.errAppealAnswered': 409,
} as const satisfies Record<string, ContentfulStatusCode>;

export type ErrorCode = keyof typeof ERROR_CODES;

export type ErrorExtra = Record<string, unknown>;

export class AppError extends Error {
  readonly code: ErrorCode;
  readonly status: ContentfulStatusCode;
  readonly extra: ErrorExtra | undefined;
  readonly headers: Record<string, string> | undefined;

  constructor(
    code: ErrorCode,
    opts: { extra?: ErrorExtra; status?: ContentfulStatusCode; headers?: Record<string, string>; cause?: unknown } = {},
  ) {
    super(code, opts.cause === undefined ? undefined : { cause: opts.cause });
    this.name = 'AppError';
    this.code = code;
    this.status = opts.status ?? ERROR_CODES[code];
    this.extra = opts.extra;
    this.headers = opts.headers;
  }
}

export function isAppError(e: unknown): e is AppError {
  return e instanceof AppError;
}
