// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get mediaImageLabel => 'Image';

  @override
  String get mediaZoom => 'Enlarge picture';

  @override
  String get mediaZoomIn => 'Zoom in';

  @override
  String get mediaZoomOut => 'Zoom out';

  @override
  String get groupAnswering => 'Answers';

  @override
  String get groupAnalysis => 'Analysis';

  @override
  String get groupManage => 'Manage';

  @override
  String get groupDisplay => 'Display';

  @override
  String get groupTools => 'Tools';

  @override
  String get groupExam => 'Exam';

  @override
  String get groupFile => 'Files';

  @override
  String get exportMenu => 'Export';

  @override
  String get mediaReload => 'Reload picture';

  @override
  String get retry => 'Retry';

  @override
  String get loading => 'Loading…';

  @override
  String get empty => 'No data';

  @override
  String get errorGeneric => 'Something went wrong. Please try again later.';

  @override
  String get copied => 'Copied';

  @override
  String get err_admin_errForbiddenTarget => 'School admins cannot modify admin accounts or grant admin roles';

  @override
  String get err_admin_errNoSchool => 'Your account is not assigned to a school, so there is nothing to manage';

  @override
  String get err_admin_errApplicationClosed => 'This teacher request has already been decided or withdrawn';

  @override
  String get err_admin_errSchoolInUse => 'This school still has members and cannot be deleted';

  @override
  String get err_admin_errSchoolNameTaken => 'A school with this name already exists. Use another name.';

  @override
  String get err_admin_errSelfModify => 'You cannot change your own account permissions';

  @override
  String get err_attendance_errAnotherOpen => 'Another attendance session is already open. End it before starting a new one.';

  @override
  String get err_attendance_errClosed => 'Attendance is closed';

  @override
  String get err_attendance_errCodeInvalid => 'The attendance code is wrong or has expired';

  @override
  String get err_attendance_errCodeNotEnabled => 'This attendance check does not use a code';

  @override
  String get err_attendance_errLocationRequired => 'Location is required to check in. Please allow location access.';

  @override
  String get err_attendance_errNotEditable => 'Attendance has started; its settings cannot be changed';

  @override
  String get err_attendance_errNotOpenable => 'This attendance check cannot be opened';

  @override
  String get err_attendance_errNotStarted => 'Attendance hasn\'t started yet';

  @override
  String get err_attendance_errRadiusRange => 'The radius must be between 50 and 500 meters';

  @override
  String get err_attendance_errSettling => 'Attendance is being finalized. Please try again shortly.';

  @override
  String get err_auth_errAccountDisabled => 'This account is disabled. Please contact an administrator.';

  @override
  String get err_auth_errClientMismatch => 'Sign-in method mismatch. Please reload the page and try again.';

  @override
  String get err_auth_errExamSessionScope => 'This sign-in can only be used for this exam.';

  @override
  String get err_auth_errExamSessionEnded => 'The exam is over and its sign-in has ended';

  @override
  String get err_auth_errDuplicateRefreshCookie => 'Your sign-in state is invalid. Please sign in again.';

  @override
  String get err_auth_errInvalidCredentials => 'Incorrect email or password';

  @override
  String get err_auth_errRecentSignInRequired => 'Confirm your identity to do this';

  @override
  String get err_auth_errPasskeyChallenge => 'The passkey request has expired. Try again';

  @override
  String get err_auth_errPasskeyInvalid => 'Passkey verification failed. Please try again.';

  @override
  String get err_auth_errPasskeyLast =>
      'Admins must keep one way to sign in besides a password. Link Google or Apple before removing your last passkey.';

  @override
  String get err_auth_errPasskeyLimit => 'You have reached the passkey limit. Delete an unused passkey first.';

  @override
  String get err_auth_errSecondFactorRequired =>
      'Two-step verification is required; a password alone is not enough. Sign in with Google, Apple or your school account; to use a passkey, choose “Sign in with CycleUni” on the web.';

  @override
  String get err_auth_errSecondFactorEnrolRequired =>
      'Two-step verification is required; a password alone is not enough. Add a passkey, or sign in with Google, Apple or your school account.';

  @override
  String get err_auth_errSessionExpired => 'Your session has expired. Please sign in again.';

  @override
  String get err_auth_errSessionRevoked => 'You were signed out on another device or your session ended. Please sign in again.';

  @override
  String get err_auth_errTokenExpired => 'Your session has expired. Please sign in again.';

  @override
  String get err_client_errNetwork => 'You appear to be offline, or the connection is unstable. Check your connection and try again.';

  @override
  String get err_client_errUnknown => 'An unknown error occurred. Please try again later.';

  @override
  String get err_client_errDemoReadOnly => 'This does not work in the demo, and nothing is saved. Sign in to UniCou to use it.';

  @override
  String get err_client_errDemoNoData => 'The demo has no data for this. Sign in to UniCou to use it.';

  @override
  String get err_common_errConflict => 'This data was changed by someone else. Please reload.';

  @override
  String get err_common_errForbidden => 'You do not have permission to perform this action.';

  @override
  String get err_common_errForbiddenOrigin => 'Request origin not allowed';

  @override
  String get err_common_errIdempotencyMismatch => 'The resent request differs from the original';

  @override
  String get err_common_errIdempotencyRequired => 'The request is missing a required ID';

  @override
  String get err_common_errInternal => 'A server error occurred. Please try again later.';

  @override
  String get err_common_errLimitReached => 'The limit has been reached, so no more can be added';

  @override
  String get err_common_errNotFound => 'The requested data could not be found. Refresh the page and try again.';

  @override
  String get err_common_errPayloadTooLarge => 'The data is too large to upload';

  @override
  String get err_common_errThrottled => 'Too many attempts. Please try again later.';

  @override
  String get err_common_errUnauthorized => 'Please sign in first';

  @override
  String get err_common_errUnavailable => 'The service is temporarily unavailable. Please try again later.';

  @override
  String get err_common_errUnsupportedMediaType => 'Unsupported data format';

  @override
  String get err_common_errValidation => 'Some fields need attention';

  @override
  String get err_courses_errJoinCodeInvalid => 'The join code is wrong or disabled';

  @override
  String get err_courses_errClaimInvitation =>
      'There is an unclaimed invitation for this student ID. Check the ID; if it is yours, sign in with your school address';

  @override
  String get err_roster_errInviteNotPending => 'This member has no invitation waiting to be claimed, so there is nothing to renew';

  @override
  String get err_courses_errNotStudentAccount => 'This account cannot join courses as a student';

  @override
  String get err_courses_errRosterFull => 'The course is full';

  @override
  String get err_courses_errStaffLimit => 'This course has as many teachers and TAs as allowed (pending invitations included)';

  @override
  String get err_courses_errTermCourseLimit => 'You have created as many courses as this period allows';

  @override
  String get err_export_errExpired => 'The export has expired. Please export again.';

  @override
  String get err_export_errNotReady => 'The export is not ready yet. Please try again shortly.';

  @override
  String get err_hw_errFileInvalid => 'The file is invalid. Please upload it again.';

  @override
  String get err_hw_errNotPublished => 'The assignment is not published yet';

  @override
  String get err_hw_errPastDue => 'The due date has passed';

  @override
  String get err_hw_errNoMaxScore => 'This assignment has no full marks, so it cannot be scored';

  @override
  String get err_hw_errNotSubmitted => 'The student has not submitted yet, so this cannot be graded.';

  @override
  String get err_hw_errRevealClosed => 'The response deadline has passed; your score now shows. Refresh to see it';

  @override
  String get err_hw_errRevealLocked => 'Feedback first is on for this assignment, so it can no longer be resubmitted';

  @override
  String get err_hw_errRevealNoResponse => 'This student has not responded yet';

  @override
  String get err_hw_errRevealNoRevision => 'This assignment does not accept revised submissions.';

  @override
  String get err_hw_errRevealNotGraded => 'Your teacher has not graded your work yet';

  @override
  String get err_hw_errRevealOff => 'Feedback first is not on for this assignment';

  @override
  String get err_hw_errRevealReleased => 'Scores are already released, so feedback first is not needed';

  @override
  String get err_hw_errRevealRemindedRecently => 'You reminded the class recently; one reminder per six hours';

  @override
  String get err_hw_errRevealResponded => 'Response recorded. Each assignment can be responded to only once.';

  @override
  String get err_hw_errRevealStillOpen => 'The assignment still takes submissions; close it first';

  @override
  String get err_hw_errRevealUngraded => 'Some submissions have no score or written feedback yet; grade them all first';

  @override
  String get err_live_errAlreadyAnswered => 'You\'ve already answered; this question does not allow changes';

  @override
  String get err_live_errBadMessage => 'Malformed live message';

  @override
  String get err_live_errClosed => 'This question is closed';

  @override
  String get err_live_errExtendBeyondCap => 'Extending would exceed the maximum open time';

  @override
  String get err_live_errInvalidAnswer => 'Invalid answer format';

  @override
  String get err_live_errNotEditable => 'This question has been opened for responses and cannot be edited';

  @override
  String get err_live_errNotOpenable => 'The question is not complete and cannot be opened. Complete the question and try again.';

  @override
  String get err_live_errNotRevealed => 'The teacher hasn\'t revealed the results yet';

  @override
  String get err_live_errSettling => 'The question is being finalized. Please try again shortly.';

  @override
  String get err_live_errStillOpen => 'The question is still open. Stop it first.';

  @override
  String get err_live_errTicketInvalid => 'Live connection check failed. Reconnecting…';

  @override
  String get err_live_errTimeUp => 'Not submitted within the time limit';

  @override
  String get err_roster_errCannotRemoveStaff => 'Teachers and TAs cannot be removed here. Manage them under \"Teachers & TAs\".';

  @override
  String get err_roster_errImportConflict => 'The roster changed during the import. Please preview again.';

  @override
  String get err_roster_errImportInProgress => 'Another roster import is running. Please wait.';

  @override
  String get err_roster_errImportNotPending => 'This import preview was already used or has expired';

  @override
  String get err_roster_errNotStudentAccount => 'This account is not a student account';

  @override
  String get err_upload_errAlreadyUploaded => 'The file has already been uploaded';

  @override
  String get err_upload_errContentMismatch => 'The file content does not match its type';

  @override
  String get err_upload_errLengthRequired => 'Couldn\'t determine the file size. Please choose the file again.';

  @override
  String get err_upload_errNotAvailable => 'The file does not exist or you cannot access it';

  @override
  String get err_upload_errTokenInvalid => 'The upload link has expired. Please upload again.';

  @override
  String get err_upload_errTypeNotAllowed => 'This file type is not supported';

  @override
  String get v_activities_validation_durationTooLong => 'The answer time is too long';

  @override
  String get v_activities_validation_folderNotFound => 'Chapter not found';

  @override
  String get v_activities_validation_itemType => 'Invalid question type';

  @override
  String get v_activities_validation_needTwoOptions => 'At least two options are required';

  @override
  String get v_activities_validation_optionLabelRequired => 'Enter the option text';

  @override
  String get v_activities_validation_optionLabelTooLong => 'The option text is too long';

  @override
  String get v_activities_validation_promptRequired => 'Enter the question';

  @override
  String get v_activities_validation_promptTooLong => 'The question is too long';

  @override
  String get v_activities_validation_questionNeedsOneItem => 'At least one item is required';

  @override
  String get v_activities_validation_singleOneCorrect => 'A single-choice question has exactly one correct answer';

  @override
  String get v_activities_validation_textHasNoOptions => 'Open-answer questions cannot have options';

  @override
  String get v_activities_validation_tooManyOptions => 'Too many options';

  @override
  String get v_attendance_validation_centerRequired => 'Set a location center';

  @override
  String get v_attendance_validation_codeFormat => 'Invalid attendance code format';

  @override
  String get v_attendance_validation_leaveTypeOnlyForLeave => 'A leave type can only be set for leave';

  @override
  String get v_attendance_validation_windowRange => 'Invalid time window';

  @override
  String get v_auth_validation_displayNameRequired => 'Enter your name';

  @override
  String get v_auth_validation_displayNameTooLong => 'Names can be at most 50 characters';

  @override
  String get v_auth_validation_invalidClient => 'Invalid client type';

  @override
  String get v_auth_validation_invalidToken => 'This link is invalid or has expired';

  @override
  String get v_common_validation_emailTooLong => 'The email is too long';

  @override
  String get v_common_validation_idempotencyKeyFormat => 'Invalid request ID format';

  @override
  String get v_common_validation_invalidCursor => 'Invalid page parameter';

  @override
  String get v_common_validation_invalidEmail => 'Invalid email address';

  @override
  String get v_common_validation_invalidId => 'Invalid ID format';

  @override
  String get v_common_validation_invalidJson => 'Invalid data format';

  @override
  String get v_common_validation_invalidLimit => 'Invalid count parameter';

  @override
  String get v_common_validation_nothingToUpdate => 'Nothing changed';

  @override
  String get v_common_validation_unexpectedBody => 'This request takes no content';

  @override
  String get v_common_validation_invalid_type => 'Invalid format';

  @override
  String get v_common_validation_too_small => 'Too short or too small';

  @override
  String get v_common_validation_too_big => 'Too long or too large';

  @override
  String get v_common_validation_invalid_format => 'Invalid format';

  @override
  String get v_common_validation_invalid_value => 'Value not allowed';

  @override
  String get v_common_validation_not_multiple_of => 'Invalid number';

  @override
  String get v_common_validation_unrecognized_keys => 'Contains unsupported fields';

  @override
  String get v_common_validation_invalid_union => 'Invalid format';

  @override
  String get v_common_validation_invalid_key => 'Invalid format';

  @override
  String get v_common_validation_invalid_element => 'Invalid format';

  @override
  String get v_common_validation_custom => 'Invalid value';

  @override
  String get v_courses_validation_descriptionTooLong => 'Descriptions can be at most 2000 characters';

  @override
  String get v_courses_validation_joinCodeFormat => 'Join codes are 6 letters or digits';

  @override
  String get v_courses_validation_studentNoRequired => 'Enter your student ID';

  @override
  String get v_courses_validation_titleRequired => 'Enter a course name';

  @override
  String get v_courses_validation_titleTooLong => 'Course names can be at most 100 characters';

  @override
  String get v_exports_validation_activityRequired => 'Choose a question';

  @override
  String get v_folders_validation_nameRequired => 'Enter a chapter name';

  @override
  String get v_folders_validation_nameTooLong => 'Chapter names can be at most 50 characters';

  @override
  String get v_courses_validation_semesterInvalid => 'Not a valid term';

  @override
  String get v_courses_validation_semesterNotSelectable => 'Pick this term or the next one';

  @override
  String get v_courses_validation_regionInvalid => 'Not a valid term calendar';

  @override
  String get v_courses_validation_dateModeInvalid => 'Pick how the course is dated again';

  @override
  String get v_courses_validation_dateModeManaged => 'A course managed by the school follows its term';

  @override
  String get v_courses_validation_dateNotForMode => 'This kind of course dates does not use this field';

  @override
  String get v_courses_validation_dateInvalid => 'Not a valid date';

  @override
  String get v_courses_validation_dateRequired => 'Pick a date';

  @override
  String get v_courses_validation_dateOrder => 'The end date cannot be before the start date';

  @override
  String get v_courses_validation_dateEnded => 'The end date cannot be before today';

  @override
  String get v_courses_validation_dateTooFar => 'The date must be within 3 years of today';

  @override
  String get v_courses_validation_dateTooLong => 'A course can run for up to 3 years';

  @override
  String get v_hw_validation_titleRequired => 'Enter an assignment title';

  @override
  String get v_hw_validation_tooManyAttachments => 'Too many attachments';

  @override
  String get v_hw_validation_maxScoreRange => 'Full marks must be above 0 and at most 1000, with at most two decimals';

  @override
  String get v_hw_validation_revealUntil => 'The response deadline must be in the future and within 60 days';

  @override
  String get v_hw_validation_revealPoint => 'Select one point from the feedback.';

  @override
  String get v_hw_validation_revealNote => 'Write 20 to 200 characters, or upload a revised file instead';

  @override
  String get v_hw_validation_scoreRange => 'The score must be between 0 and the full marks';

  @override
  String get v_hw_validation_maxBelowScores => 'Some scores are above these full marks; lower them first';

  @override
  String get v_live_validation_invalidAnswer => 'Invalid answer format';

  @override
  String get v_live_validation_upgradeRequired => 'Please update the app and try again';

  @override
  String get v_roster_validation_csvEmpty => 'The file has no data rows';

  @override
  String get v_roster_validation_csvMissingEmailColumn => 'The email column is missing';

  @override
  String get v_roster_validation_csvTooManyRows => 'Too many rows';

  @override
  String get v_roster_validation_duplicateEmail => 'Duplicate email';

  @override
  String get v_roster_validation_duplicateStudentNo => 'Duplicate student ID';

  @override
  String get v_roster_validation_invalidEmail => 'Invalid email address';

  @override
  String get v_roster_validation_isStaff => 'This account is a teacher or TA of the course';

  @override
  String get v_roster_validation_nameTooLong => 'The name is too long';

  @override
  String get v_roster_validation_notStudentAccount => 'This account is not a student account';

  @override
  String get v_roster_validation_studentNoInvalid => 'Invalid student ID';

  @override
  String get v_roster_validation_studentNoTaken => 'This student ID is already used';

  @override
  String get v_upload_validation_contentType => 'Unsupported file type';

  @override
  String get v_upload_validation_lengthMismatch => 'File size mismatch. Please upload again.';

  @override
  String get validationGeneric => 'Invalid value';

  @override
  String retryInSeconds(int n) {
    return 'Try again in $n s';
  }

  @override
  String get loginTitle => 'Sign in';

  @override
  String get loginAction => 'Sign in';

  @override
  String get signInCancelled => 'Sign-in was canceled. Choose a sign-in method to try again.';

  @override
  String get signInInBrowser => 'Finish signing in on the browser page that opened. You will be back here on your own afterwards.';

  @override
  String get deleteAccountTitle => 'Delete account';

  @override
  String get deleteAccountHint => 'Permanently delete your account and personal data';

  @override
  String get deleteAccountMessage =>
      'This cannot be undone: your email, name, sign-in methods, friends and own timetable are erased and every device signs out. Answers and attendance in courses stay for the teachers, shown as \"Deleted user\".';

  @override
  String get deleteAccountWord => 'DELETE';

  @override
  String deleteAccountTypeToConfirm(String word) {
    return 'Type \"$word\" to confirm';
  }

  @override
  String get err_auth_errDeleteOwnsCourses =>
      'You are still the primary teacher of a course; delete it or hand it to another teacher first';

  @override
  String get err_auth_errAppleNotConfigured => 'Sign in with Apple is not available yet';

  @override
  String get err_auth_errAppleTokenInvalid => 'Apple sign-in could not be verified; try again';

  @override
  String get err_auth_errAppleAccountMismatch => 'The account with this email is linked to another Apple ID';

  @override
  String get err_auth_errIdentityTaken =>
      'This sign-in method is linked to another account. Sign in with that account, or merge the accounts.';

  @override
  String get err_auth_errLastSignInMethod => 'An account keeps at least one sign-in method';

  @override
  String get err_auth_errMergeRoleConflict =>
      'In one course, one account is a teacher or TA and the other a student, so they cannot be merged';

  @override
  String get err_auth_errMergeBusy =>
      'A course of the other account has attendance or a question running, or an exam window still to come; merge when it ends';

  @override
  String get err_auth_errMergeSuspended =>
      'The other account is banned or deactivated, so it cannot be merged. An administrator has to look at it first';

  @override
  String get err_auth_errMergeTokenInvalid => 'The merge confirmation expired; link again';

  @override
  String get ssoFormTitle => 'Account sign-in';

  @override
  String get sessionEnded => 'You were signed out on another device or your session ended. Please sign in again.';

  @override
  String get signedOutNotice => 'Signed out';

  @override
  String get signOutOwedNotice =>
      'Signed out here, but the server could not be reached. The sign-out finishes by itself once you are online.';

  @override
  String get fieldEmail => 'Email';

  @override
  String get fieldPassword => 'Password';

  @override
  String get fieldDisplayName => 'Name';

  @override
  String get fieldDate => 'Date';

  @override
  String get fieldTime => 'Time';

  @override
  String get accountTitle => 'Account';

  @override
  String get accountGroupAccount => 'Personal';

  @override
  String get accountGroupClasses => 'Classes';

  @override
  String get accountGroupPrefs => 'Preferences';

  @override
  String get securityTitle => 'Sign-in & security';

  @override
  String get roleStudent => 'Student';

  @override
  String get roleTa => 'TA';

  @override
  String get roleTeacher => 'Teacher';

  @override
  String get roleAdmin => 'Administrator';

  @override
  String get emailNotVerified => 'Email not verified';

  @override
  String get signInAgain => 'Sign in again';

  @override
  String get logout => 'Sign out';

  @override
  String get demoStartOver => 'Clear demo data and start over';

  @override
  String get examTryAsStudent => 'Try as a student';

  @override
  String get logoutAll => 'Sign out of all devices';

  @override
  String get cancel => 'Cancel';

  @override
  String get confirm => 'OK';

  @override
  String labelColon(String label, String value) {
    return '$label: $value';
  }

  @override
  String labelWithNote(String label, String note) {
    return '$label ($note)';
  }

  @override
  String get save => 'Save';

  @override
  String get delete => 'Delete';

  @override
  String get rename => 'Rename';

  @override
  String get reload => 'Reload';

  @override
  String get copy => 'Copy';

  @override
  String get moveUp => 'Move up';

  @override
  String get moveDown => 'Move down';

  @override
  String get coursesTitle => 'My courses';

  @override
  String get courseCreate => 'Create course';

  @override
  String get courseCreateFirst => 'Create your first course';

  @override
  String get courseEdit => 'Edit course';

  @override
  String get courseInfo => 'Course details';

  @override
  String get courseFieldTitle => 'Course name';

  @override
  String get courseFieldSemester => 'Semester';

  @override
  String courseTermCurrent(String term) {
    return '$term (this term)';
  }

  @override
  String courseTermNext(String term) {
    return '$term (next term)';
  }

  @override
  String get courseTermNextHint => 'Until that term begins, switch the timetable to the next term to see it';

  @override
  String get courseTermNone => 'No term';

  @override
  String get courseDateMode => 'Course dates';

  @override
  String get courseDateModeTerm => 'Term';

  @override
  String get courseDateModeRange => 'Custom dates';

  @override
  String get courseDateModeOpen => 'No end date';

  @override
  String get courseStartDate => 'Start date';

  @override
  String get courseStartDateOptional => 'Start date (optional)';

  @override
  String get courseEndDate => 'End date';

  @override
  String get courseEndDateHint => 'The course runs through this day';

  @override
  String get courseOpenHintYear => 'Archived automatically after a year without activity';

  @override
  String courseOpenHint(int days) {
    return 'Archived automatically after $days days without activity';
  }

  @override
  String courseDatesFrom(String date) {
    return 'From $date, no end date';
  }

  @override
  String get courseRegionDateHint => 'Dates follow this region\'s time zone';

  @override
  String get courseFieldRegion => 'Term calendar';

  @override
  String courseRegionOption(String name, String code) {
    return '$name ($code)';
  }

  @override
  String get courseRegionTw => 'Taiwan';

  @override
  String get courseRegionHk => 'Hong Kong';

  @override
  String get courseRegionCn => 'Mainland China';

  @override
  String get courseRegionJp => 'Japan';

  @override
  String get courseRegionKr => 'South Korea';

  @override
  String get courseRegionUs => 'United States';

  @override
  String get courseRegionAu => 'Australia';

  @override
  String get courseRegionUk => 'United Kingdom';

  @override
  String get courseFieldDescription => 'Description';

  @override
  String get courseRoleOwner => 'Teacher';

  @override
  String get courseRoleTa => 'TA';

  @override
  String get courseRoleStudent => 'Student';

  @override
  String get coursesEmptyTeacher => 'No courses yet. Create your first course to get started.';

  @override
  String get coursesEmptyStudent => 'You haven\'t joined a course yet. Enter the join code from your teacher.';

  @override
  String get coursesEmptyOther => 'You are not in any course yet';

  @override
  String get courseJoin => 'Join course';

  @override
  String get courseJoinIntro => 'Enter the 6-character join code from your teacher.';

  @override
  String get courseJoinCode => 'Join code';

  @override
  String get courseJoinAction => 'Join';

  @override
  String get joinCodeDisabled => 'The join code is disabled; students cannot join on their own';

  @override
  String get joinCodeHint => 'Students enter this code under \"Join course\". Resetting it invalidates the old code immediately.';

  @override
  String get joinCodeReset => 'Reset join code';

  @override
  String get joinCodeResetConfirm => 'The old join code stops working immediately. Reset it?';

  @override
  String get joinCodeEnable => 'Enable join code';

  @override
  String get joinCodeDisable => 'Disable join code';

  @override
  String get joinCodeDisableConfirm =>
      'Students will no longer be able to join this course with the current join code. Students who have already joined are not affected. Disable the join code?';

  @override
  String get joinCodeEnableConfirm =>
      'Re-enabling generates a new join code. The code from before it was disabled will not work, and students must use the new code to join this course. Re-enable the join code?';

  @override
  String get courseSetupTitle => 'Set up your course';

  @override
  String get courseSetupSkip => 'Later';

  @override
  String get courseSetupIntro =>
      'The course has been created. Complete the two steps below so students can join and see it in their timetable. Both can be changed later in Settings.';

  @override
  String get courseSetupStepTimes => 'Pick class times';

  @override
  String get courseSetupPeriodsOptional => 'Different period times? Customize this course\'s table (optional)';

  @override
  String get courseSetupStepJoin => 'Let students join';

  @override
  String get courseSetupStepJoinHint => 'Share the join code, or show it full screen';

  @override
  String get courseSetupDone => 'Done, open the course';

  @override
  String get joinCodePresent => 'Show full screen';

  @override
  String get joinCodeFullScreenHint => 'Open UniCou → \"Join course\" and enter the code';

  @override
  String get inviteStudents => 'Invite students';

  @override
  String get inviteByRoster => 'Add or import students';

  @override
  String get inviteByRosterHint => 'By email or student ID, or upload a CSV';

  @override
  String emptyCourseBanner(String code) {
    return 'No students yet. Students can join by entering join code $code under \"Join course\"';
  }

  @override
  String get emptyCourseBannerDisabled =>
      'This course has no students yet and the join code is not enabled. Select \"Invite students\" to add students.';

  @override
  String get foldersTitle => 'Chapters';

  @override
  String get foldersEmpty => 'No chapters yet. Chapters group your questions.';

  @override
  String get folderAdd => 'Add chapter';

  @override
  String get folderName => 'Chapter name';

  @override
  String get folderDelete => 'Delete chapter';

  @override
  String folderDeleteConfirm(String name) {
    return 'Delete \"$name\"? Questions in it are kept.';
  }

  @override
  String get tabLive => 'Live';

  @override
  String get tabActivities => 'Questions';

  @override
  String get tabActivitiesStaff => 'Question bank';

  @override
  String get tabAttendance => 'Attendance';

  @override
  String get tabStats => 'Stats';

  @override
  String get tabSettings => 'Settings';

  @override
  String get tabHubStudent => 'Records';

  @override
  String get groupTeach => 'In class';

  @override
  String get groupWork => 'Assessment';

  @override
  String get groupNews => 'News';

  @override
  String get groupStudents => 'Students & grades';

  @override
  String get tabLiveStaff => 'Live class';

  @override
  String get hubActivityResults => 'Answer results';

  @override
  String get hubMyAttendance => 'My attendance';

  @override
  String get hubRoster => 'Student roster';

  @override
  String get hubStats => 'Answer statistics';

  @override
  String get hubSettings => 'Settings';

  @override
  String get hubRosterHint => 'Add or import students, manage TAs';

  @override
  String get hubGroupsHint => 'For group answers and peer review';

  @override
  String get hubAttendanceHint => 'Each student\'s presence, lateness and absence';

  @override
  String get hubGradesHint => 'Set the weights, see the totals';

  @override
  String get hubStatsHint => 'Answer rate, correct rate and the after-class report';

  @override
  String get hubAlertsHint => 'Students who may need support';

  @override
  String get hubExports => 'Exports';

  @override
  String get hubExportsHint => 'Download CSV or Excel';

  @override
  String get backToCourses => 'Back to my courses';

  @override
  String get staffOnly => 'Only teachers and TAs can use this page';

  @override
  String get optional => 'Optional';

  @override
  String get fieldStudentNo => 'Student ID';

  @override
  String get rosterStudents => 'Students';

  @override
  String get rosterStaff => 'Teachers & TAs';

  @override
  String get rosterSearchHint => 'Search name, student ID or email';

  @override
  String get rosterNoMatch => 'No matching members';

  @override
  String get rosterEmpty => 'The roster is empty. Import a roster or add students one by one.';

  @override
  String get rosterImport => 'Import roster';

  @override
  String get memberAdd => 'Add student';

  @override
  String get memberAddAction => 'Add';

  @override
  String get memberAdded => 'Added to the course';

  @override
  String get memberAddedNewAccount =>
      'Invitation created. They join by signing in with Google or Apple using the same email. The invitation is valid for 90 days and can be renewed from the roster. UniCou sends no email, so let them know yourself.';

  @override
  String get memberAlreadyIn => 'This student is already in the course';

  @override
  String get memberRemove => 'Remove';

  @override
  String memberRemoveConfirm(String name) {
    return 'Remove \"$name\" from the course? Their answers and attendance are kept.';
  }

  @override
  String get memberNotActivated => 'Invited';

  @override
  String get importIntro =>
      'Choose an Excel or CSV file, or a roster exported from your school system. An ordinary table needs a student_no or email column, or a single column of student IDs.';

  @override
  String get importTemplatesTitle => 'Templates';

  @override
  String get importTemplatesNote =>
      'Only lists with email addresses add or invite students; without emails nobody is added—student IDs are compared with students who joined by code, and the list can be kept for those who join later.';

  @override
  String get importTemplateFullTitle => 'Full roster (student ID, name, email, group)';

  @override
  String get importTemplateNumbersTitle => 'Student IDs only';

  @override
  String get importTemplateXlsx => 'Download Excel';

  @override
  String get importTemplateCsv => 'Download CSV';

  @override
  String get importPick => 'Choose roster file';

  @override
  String get importParsing => 'Reading…';

  @override
  String importTotal(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n rows', one: '1 row');
    return '$_temp0';
  }

  @override
  String importNew(int n) {
    return 'New accounts $n';
  }

  @override
  String importExisting(int n) {
    return 'Existing accounts $n';
  }

  @override
  String importAlready(int n) {
    return 'Already in course $n';
  }

  @override
  String importErrors(int n) {
    return 'Errors $n';
  }

  @override
  String get importErrorsSkipped => 'Rows with errors are skipped. Fix the file and choose it again if needed.';

  @override
  String get importStatusNew => 'No account yet; an invitation will be created';

  @override
  String get importStatusExisting => 'Existing account; will be added to the course';

  @override
  String get importStatusAlready => 'Already in the course; skipped';

  @override
  String get importChooseAnother => 'Choose another file';

  @override
  String get importNotYetBanner =>
      'Not imported yet: this is only a preview. Students on the roster will join the course after you select \"Confirm import\".';

  @override
  String importConfirm(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return 'Import $_temp0';
  }

  @override
  String importDone(int n, int created) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    String _temp1 = intl.Intl.pluralLogic(created, locale: localeName, other: '$created new accounts', one: '1 new account');
    return 'Added $_temp0, $_temp1';
  }

  @override
  String importPendingInvitations(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n invitations created', one: '1 invitation created');
    return '$_temp0 for people without an account. They join by signing in with Google or Apple using the same email. Invitations are valid for 90 days and can be renewed from the roster. UniCou sends no email, so let them know yourself.';
  }

  @override
  String get importBackToRoster => 'Back to roster';

  @override
  String get languageTitle => 'Language';

  @override
  String get languageSystem => 'System default';

  @override
  String get languageZhTw => '繁體中文';

  @override
  String get languageEn => 'English';

  @override
  String get attOnTime => 'On time';

  @override
  String get attLate => 'Late';

  @override
  String get attLeave => 'Leave';

  @override
  String get attAbsent => 'Absent';

  @override
  String get attModeQuick => 'Quick';

  @override
  String get attModeGps => 'GPS';

  @override
  String get attModeManual => 'Manual';

  @override
  String get attModeQuickHint => 'Students must select \"Check in\" before the time limit expires.';

  @override
  String get attModeGpsHint => 'Your current position is the center; check-ins outside the radius are flagged for you to confirm.';

  @override
  String get attModeManualHint => 'Students cannot check in themselves. Mark attendance for each student on the roster.';

  @override
  String get attPhaseOpen => 'Open';

  @override
  String get attPhaseSettling => 'Finalizing…';

  @override
  String get attPhaseScheduled => 'Scheduled';

  @override
  String get attPhaseCancelled => 'Canceled';

  @override
  String get attPhaseClosed => 'Closed';

  @override
  String get gpsOutOfRange => 'Possibly off-site';

  @override
  String get gpsLowAccuracy => 'Low accuracy';

  @override
  String get gpsConfirmed => 'Location confirmed';

  @override
  String get gpsConfirmAction => 'Confirm location';

  @override
  String get attLeaveType => 'Leave type';

  @override
  String get attStart => 'Start attendance';

  @override
  String get attOnTimeMin => 'On-time window';

  @override
  String get attLateMin => 'Late window';

  @override
  String get minutesUnit => 'min';

  @override
  String get attRecordLate => 'Record lateness (off: everyone is on time)';

  @override
  String get attCodeRequired => 'Require a code';

  @override
  String get attCodeRequiredHint => 'Students enter the 6-digit code shown on the projector (changes every 10 s)';

  @override
  String get attScanButton => 'Scan the projector QR';

  @override
  String get attScanOtherSheet => 'This QR is for another roll call. Scan the one on the projector now.';

  @override
  String get attScanNotCheckIn => 'This is not a UniCou roll-call QR';

  @override
  String get scanTitle => 'Scan a QR code';

  @override
  String get scanHint => 'Point the camera at a roll-call, course, friend or shared question set QR code. The right page opens by itself.';

  @override
  String get scanOpening => 'Opening the camera. Allow it if asked.';

  @override
  String get scanUnknown => 'This is not a UniCou roll-call, course, friend or shared question set QR code.';

  @override
  String get scanDenied => 'No permission to use the camera. Allow it in the system or browser settings and try again.';

  @override
  String get scanBusy => 'Another app or tab is using the camera. Close it and try again.';

  @override
  String get scanUnavailable => 'The camera cannot be used.';

  @override
  String get attCameraLabel => 'Camera view';

  @override
  String get attCameraHint => 'Point the camera at the QR on the projector, or type the code below.';

  @override
  String get attCameraOpening => 'Opening the camera. Allow it if asked, or type the code below.';

  @override
  String get attCameraClose => 'Close the camera';

  @override
  String get attCameraDenied =>
      'No permission to use the camera. Type the code, or allow the camera in the system or browser settings and scan again.';

  @override
  String get attCameraBusy => 'Another app or tab is using the camera. Type the code, or close it and scan again.';

  @override
  String get attCameraUnavailable => 'The camera cannot be used. Type the code.';

  @override
  String get attProjectorClosed => 'Attendance closed';

  @override
  String attRadius(int n) {
    return 'Radius $n m';
  }

  @override
  String get attCreateManual => 'Create attendance session';

  @override
  String get attOpenNow => 'Start';

  @override
  String get locServiceDisabled => 'Location services are off. Turn them on and try again.';

  @override
  String get locDenied => 'Location permission is required for GPS attendance. Allow permission and try again.';

  @override
  String get locDeniedForever => 'Location permission was denied. Allow UniCou to use your location in Settings.';

  @override
  String get locUnavailable => 'Location is temporarily unavailable. Move to a place with a better signal and try again.';

  @override
  String get locOpenSettings => 'Open Settings';

  @override
  String get locOpenBrowserSettings => 'Allow location access in the site settings of your browser\'s address bar.';

  @override
  String get attSummary => 'Attendance summary';

  @override
  String get attNoSheets => 'No attendance records yet';

  @override
  String attRecordCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n records', one: '1 record');
    return '$_temp0';
  }

  @override
  String get attClose => 'End attendance';

  @override
  String get attCloseConfirm => 'Students will no longer be able to check in after attendance ends. End attendance?';

  @override
  String get attClosesIn => 'Time left';

  @override
  String attOnTimeUntil(String time) {
    return 'On time until $time';
  }

  @override
  String get attShowCode => 'Project code';

  @override
  String get liveDegraded => 'Live connection lost';

  @override
  String get attNoneOpen => 'No attendance session is currently open.';

  @override
  String get attCode => 'Attendance code';

  @override
  String get attGpsNotice => 'Your location is read once when you check in.';

  @override
  String get offlineNotice =>
      'You are offline. Your check-in will be saved on this device and sent automatically when the connection is restored. The time received by the server will be used.';

  @override
  String get attLocating => 'Getting location…';

  @override
  String get attCheckIn => 'Check in';

  @override
  String get attLiveTag => 'Attendance open';

  @override
  String get attTimeLeft => 'until check-in closes';

  @override
  String get attOnTimeLeft => 'left to check in on time';

  @override
  String get attLateTimeLeft => 'left to check in late';

  @override
  String attCodeEnterHint(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Enter the $n digits your teacher shows',
      one: 'Enter the digit your teacher shows',
    );
    return '$_temp0';
  }

  @override
  String get attStampChar => 'IN';

  @override
  String attCheckedInAt(String time) {
    return 'Checked in at $time';
  }

  @override
  String get attSubmittedTeacherWillCheck => 'Submitted — your teacher will confirm your location';

  @override
  String get attDelete => 'Delete attendance session';

  @override
  String get attDeleteConfirm => 'The sheet and its records will no longer count. Delete it?';

  @override
  String get attRecords => 'Attendance records';

  @override
  String get exportCsv => 'Export CSV';

  @override
  String get exportSaved => 'Exported';

  @override
  String get statsTabSummary => 'Grade summary';

  @override
  String get statsTabStudents => 'By student';

  @override
  String get statsTabFolders => 'By chapter';

  @override
  String get statsSeat => 'Seat';

  @override
  String get statsStudent => 'Student';

  @override
  String get statsItems => 'Items';

  @override
  String get statsAnswered => 'Answered';

  @override
  String get statsAnswerRate => 'Answer rate';

  @override
  String get statsCorrect => 'Correct';

  @override
  String get statsCorrectRate => 'Correct rate';

  @override
  String get statsAttendanceRate => 'Attendance rate';

  @override
  String get statsFolder => 'Chapter';

  @override
  String get statsActivities => 'Questions';

  @override
  String get statsUnfiled => 'Unfiled';

  @override
  String get statsAllFolders => 'All chapters';

  @override
  String get statsClosedOnly => 'Only closed questions and attendance sessions count; ones still open count once they end';

  @override
  String statsRoster(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return '$_temp0';
  }

  @override
  String get statsEmpty => 'No closed questions or attendance sessions yet';

  @override
  String get statsFolderEmpty => 'No closed questions in this chapter yet';

  @override
  String get statsComputing => 'This course has a lot of data; statistics are being computed';

  @override
  String statsComputingRetry(int n) {
    return 'Refreshing automatically in $n s';
  }

  @override
  String get statsRefreshNow => 'Refresh now';

  @override
  String get exportTitle => 'Exports & downloads';

  @override
  String get exportKind => 'Export type';

  @override
  String get exportFormat => 'Format';

  @override
  String get exportKindGradeSummary => 'Grade summary';

  @override
  String get exportKindAttendance => 'Attendance';

  @override
  String get exportKindActivityResult => 'Answer results';

  @override
  String get exportFormatCsv => 'CSV';

  @override
  String get exportFormatXlsx => 'Excel (xlsx)';

  @override
  String get exportCreate => 'Create export';

  @override
  String get exportCreating => 'Creating';

  @override
  String get exportCreated => 'The export has been created. It will download automatically when it is ready.';

  @override
  String get exportHistory => 'Download history';

  @override
  String exportRetention(int days) {
    return 'Exports are kept for $days days; export again after that';
  }

  @override
  String get exportEmpty => 'No exports yet';

  @override
  String get exportStatusQueued => 'Queued';

  @override
  String get exportStatusRunning => 'Generating';

  @override
  String get exportStatusDone => 'Ready';

  @override
  String get exportStatusFailed => 'Failed';

  @override
  String get exportStatusExpired => 'Expired';

  @override
  String exportRows(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n rows', one: '1 row');
    return '$_temp0';
  }

  @override
  String exportExpiresAt(String time) {
    return 'Available until $time';
  }

  @override
  String exportFailedReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get exportDownload => 'Download';

  @override
  String get exportDownloaded => 'Downloaded';

  @override
  String get exportReadyDownloaded => 'The export is complete. The file has been downloaded.';

  @override
  String get exportDownloadFailed => 'The export is complete, but the file download failed. Try again.';

  @override
  String toastErrorCode(String code) {
    return 'Error code: $code';
  }

  @override
  String get attSummaryEmpty => 'No finished attendance yet';

  @override
  String attClosedSessions(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n sessions', one: '1 session');
    return '$_temp0 (finished sheets only)';
  }

  @override
  String attCodeRefreshIn(int n) {
    return 'Refreshes in $n s';
  }

  @override
  String get actTypeSingle => 'Single choice';

  @override
  String get actTypeMulti => 'Multiple choice';

  @override
  String get actTypeText => 'Open answer';

  @override
  String get actStatusDraft => 'Draft';

  @override
  String get actStatusReady => 'Ready to open';

  @override
  String get actStatusOpen => 'Live';

  @override
  String get actStatusSettling => 'Finalizing…';

  @override
  String get actStatusSettleFailed => 'Finalization failed';

  @override
  String get actStatusClosed => 'Closed';

  @override
  String get actNoLimit => 'No time limit';

  @override
  String get actUnitSeconds => 'seconds';

  @override
  String get actUnitMinutes => 'minutes';

  @override
  String get actUnitHours => 'hours';

  @override
  String get actDurationInvalid => 'Enter a whole number from 1';

  @override
  String get actDurationTooLong => '3 hours at most';

  @override
  String get actDurationMore => 'More';

  @override
  String get actDurationLess => 'Less';

  @override
  String get actNew => 'New question';

  @override
  String get actEdit => 'Edit question';

  @override
  String get actAllFolders => 'All chapters';

  @override
  String get actEmpty => 'No questions yet';

  @override
  String get actStudentEmpty => 'No questions to show yet';

  @override
  String get actPickOne => 'Pick a question on the left, or add one';

  @override
  String get actAnonymousShort => 'Anonymous';

  @override
  String actResponseCount(int n) {
    return '$n answered';
  }

  @override
  String get actPrompt => 'Question';

  @override
  String get mathPreview => 'Formula preview';

  @override
  String mathSyntaxHint(String examples) {
    return 'Formulas and chemistry: $examples';
  }

  @override
  String actOption(String letter) {
    return 'Option $letter';
  }

  @override
  String get actAddOption => 'Add option';

  @override
  String get actMarkCorrect => 'Mark as correct';

  @override
  String get actOptionsSingleHint => 'Select the circle to mark the correct answer (optional)';

  @override
  String get actOptionsMultiHint => 'Tick every correct answer (optional)';

  @override
  String get actAnonymous => 'Anonymous answers';

  @override
  String get actAnonymousHint => 'Staff cannot see who answered; this cannot be turned off after the question opens';

  @override
  String get actAllowRevise => 'Allow changing answers';

  @override
  String get actDuration => 'Time limit';

  @override
  String get examShortDurationTitle => 'Answering time too short';

  @override
  String get examShortDurationMessage =>
      'The answering time is 5 minutes or less. Answering will end automatically when time expires. Save anyway?';

  @override
  String get actTitle => 'Title';

  @override
  String get actTitleHint => 'Leave empty to use the start of the question';

  @override
  String get actTitleHintExam => 'Required for exams. Students see it before the exam opens, so keep the questions out of it';

  @override
  String get sebNeedTitle =>
      'Give this exam a title first. Its current title is taken from a question, which students can read in the list.';

  @override
  String get actFolder => 'Chapter';

  @override
  String get actFolderAuto => 'Automatic (by opening date)';

  @override
  String get actSaveDraft => 'Save draft';

  @override
  String get actLockedNotice =>
      'This question has been opened before: only the title and chapter can change. Duplicate it to edit the content.';

  @override
  String get actLockedNoticeTags =>
      'This question has been opened before, so its content is locked. You can still change the title, chapter, and misconception tags. Duplicate it to edit the content.';

  @override
  String get actConflictTitle => 'Question changed';

  @override
  String get actConflictMessage =>
      'Someone else just saved this question. Reload their version (discarding your edits), or overwrite it with yours?';

  @override
  String get actConflictOverwrite => 'Overwrite with current version';

  @override
  String get actPlay => 'Open for responses';

  @override
  String get actReplay => 'Open again';

  @override
  String get actStatusScheduled => 'Scheduled';

  @override
  String get actSchedule => 'Schedule opening';

  @override
  String get actScheduleEdit => 'Change schedule';

  @override
  String get actScheduleCancel => 'Cancel schedule';

  @override
  String get actScheduleTitle => 'Schedule opening';

  @override
  String get actScheduleDuration => 'Open for (closes automatically)';

  @override
  String actScheduledAt(String at) {
    return 'Opens automatically at $at';
  }

  @override
  String get actOpenConsole => 'Answer screen';

  @override
  String get actDuplicate => 'Duplicate';

  @override
  String get actMore => 'More';

  @override
  String get helpLess => 'Show less';

  @override
  String get actDelete => 'Delete question';

  @override
  String get actDeleteConfirm => 'The question and its answers will no longer count in statistics. Delete it?';

  @override
  String get liveReadyToPlay => 'Prepared questions';

  @override
  String get liveDraftToPlay => 'Draft questions';

  @override
  String get liveSaveAndPlay => 'Save and open for responses';

  @override
  String get liveNoReady => 'No prepared questions yet. Add one now and open it in class.';

  @override
  String get liveNoReadyArchived => 'No prepared questions';

  @override
  String get classQaHint => 'Anonymous questions and upvotes; can be projected';

  @override
  String get classQaOpen => 'Open';

  @override
  String get classFeedbackHint => 'Collects understanding and pace throughout class';

  @override
  String get classFeedbackOpen => 'Open';

  @override
  String get classPulseHint => 'One-time survey, 30 seconds';

  @override
  String get classPulseStart => 'Start';

  @override
  String get classRemoteHint => 'Control the classroom projector from your phone';

  @override
  String get classRemoteOpen => 'Open';

  @override
  String get classSlidesHint => 'Project PDF slides and ask on any page';

  @override
  String get classSlidesOpen => 'Choose slides';

  @override
  String classCheckedIn(int n, int total) {
    return '$n／$total';
  }

  @override
  String classCheckedInSemantics(int n, int total) {
    return '$n of $total checked in';
  }

  @override
  String get classSeeResults => 'See results';

  @override
  String get classOtherTools => 'Other class tools';

  @override
  String get classToolsHear => 'Student input';

  @override
  String get classToolsScreen => 'Projector';

  @override
  String get toolOn => 'On';

  @override
  String feedbackLostCount(int n) {
    return '$n not clear';
  }

  @override
  String feedbackTrendOf(String choice) {
    return '$choice, share over time';
  }

  @override
  String feedbackTrendChange(int from, int to) {
    return '$from% → $to%';
  }

  @override
  String get feedbackTrendNow => 'Now';

  @override
  String get qaTurnOn => 'Open Q&A wall';

  @override
  String get attRecordsLink => 'Attendance records';

  @override
  String get attViewCurrent => 'Now';

  @override
  String get attViewHistory => 'Past sheets';

  @override
  String get classReadyAll => 'Show all';

  @override
  String get liveStop => 'Stop';

  @override
  String liveExtend(int n) {
    return '+$n s';
  }

  @override
  String get liveReveal => 'Reveal correct answer';

  @override
  String get liveQuickKeyTitle => 'Set correct answer';

  @override
  String get liveQuickKeyHintMulti => 'Pick all that apply';

  @override
  String get liveQuickKeySkip => 'Later';

  @override
  String get liveQuickStart => 'Start';

  @override
  String get liveRevealConfirm => 'Reveal';

  @override
  String get liveChangeKey => 'Change correct answer';

  @override
  String get liveShowNames => 'Names on projector';

  @override
  String get liveShowNamesConfirmTitle => 'Show names on the projector?';

  @override
  String get liveShowNamesConfirmMessage => 'Student names will be shown on the projector for the whole class to see. Turn this on?';

  @override
  String get liveProjector => 'Projector';

  @override
  String liveAnsweredCount(int n) {
    return '$n answered';
  }

  @override
  String liveAnsweredOf(int n, int total) {
    return '$n / $total answered';
  }

  @override
  String liveTextAnswers(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n answers', one: '1 answer');
    return '$_temp0';
  }

  @override
  String liveCorrectRate(int n, int pct) {
    return '$n correct ($pct%)';
  }

  @override
  String liveResponses(int n) {
    return 'Answers ($n)';
  }

  @override
  String get liveNoResponses => 'No answers yet';

  @override
  String get liveAnonymousRespondent => 'Anonymous';

  @override
  String liveVotes(int n, int pct) {
    return '$n · $pct%';
  }

  @override
  String get liveCorrectAnswer => 'Correct answer';

  @override
  String get liveYourChoice => 'Your choice';

  @override
  String get liveCheckInPrompt => 'Attendance is open; you have not checked in yet';

  @override
  String get liveGoCheckIn => 'Check in';

  @override
  String get liveNoneOpen => 'No question is live right now';

  @override
  String get liveEnded => 'Answering has ended';

  @override
  String get liveEndedUnanswered => 'Answering has ended. You did not submit an answer';

  @override
  String get liveAnonymousNotice => 'Anonymous: staff cannot see your name';

  @override
  String get liveTextHint => 'Enter your answer';

  @override
  String get liveCorrect => 'Correct';

  @override
  String get liveWrong => 'Incorrect';

  @override
  String get liveAnswered => 'Answered';

  @override
  String liveAnsweredAt(String time) {
    return 'Answered $time';
  }

  @override
  String get liveOfflineNotice =>
      'You are offline. Your answer will be saved on this device and sent automatically when the connection is restored.';

  @override
  String get liveSubmit => 'Submit';

  @override
  String get liveSubmitRevision => 'Submit change';

  @override
  String get liveRevise => 'Change answer';

  @override
  String get liveDone => 'Done';

  @override
  String get tabAssignments => 'Assignments';

  @override
  String get uploadPickFile => 'Choose a file';

  @override
  String get uploadPickPhoto => 'Choose from photos';

  @override
  String get uploadTakePhoto => 'Take a photo';

  @override
  String get uploadPreparing => 'Preparing…';

  @override
  String uploadProgress(int pct) {
    return 'Uploading $pct%';
  }

  @override
  String get uploadDone => 'Uploaded';

  @override
  String get uploadCancelled => 'Upload canceled';

  @override
  String get uploadCancel => 'Cancel upload';

  @override
  String get uploadRemove => 'Remove';

  @override
  String get uploadEmpty => 'The file is empty';

  @override
  String uploadTooLarge(String max) {
    return 'The file is too large (limit $max)';
  }

  @override
  String uploadMaxSize(String max) {
    return 'Up to $max per file';
  }

  @override
  String get uploadDownload => 'Download';

  @override
  String get uploadPasteImage => 'Paste image from clipboard';

  @override
  String get uploadPasteNone => 'There is no image on the clipboard';

  @override
  String get showInFinder => 'Show in Finder';

  @override
  String get showInExplorer => 'Show in File Explorer';

  @override
  String get dropHint => 'You can also drop the file on this window';

  @override
  String dropWrongType(String types) {
    return 'Only these files can be dropped here: $types';
  }

  @override
  String uploadSaved(String name) {
    return 'Downloaded $name';
  }

  @override
  String get hwNew => 'New assignment';

  @override
  String get hwEdit => 'Edit assignment';

  @override
  String get hwEmpty => 'There are no assignments yet. Select \"New assignment\" to create one.';

  @override
  String get hwStudentEmpty => 'No assignments';

  @override
  String get hwMissing => 'This assignment was not found; it may have been deleted';

  @override
  String get hwTitle => 'Title';

  @override
  String get hwBody => 'Description';

  @override
  String get hwHasDue => 'Set a deadline';

  @override
  String get hwDue => 'Deadline';

  @override
  String hwFilesExpireOn(String date) {
    return 'Submitted files are kept until $date, then deleted (grades and feedback stay)';
  }

  @override
  String get hwFilesExpired => 'The submitted files passed their retention period and were deleted (grades and feedback stay)';

  @override
  String get hwMoreOptions => 'More options';

  @override
  String actImagesExpireOn(String date) {
    return 'Students\' photo answers are kept until $date, then deleted (text and marks stay)';
  }

  @override
  String get actImagesExpired => 'Students\' photo answers passed their retention period and were deleted (text and marks stay)';

  @override
  String get actKeepImages => 'Keep photos another year';

  @override
  String get mediaExpired => 'This photo passed its retention period and was deleted';

  @override
  String get err_live_errImagesExpired => 'The photo answers were already deleted after their retention period, so they cannot be kept';

  @override
  String get err_live_errImagesKeepMax =>
      'The photo answers are already kept for the longest time allowed (two years after the activity closed)';

  @override
  String get hwKeepFiles => 'Keep files another year';

  @override
  String get err_hw_errFilesExpired => 'The submitted files were already deleted after their retention period, so they cannot be kept';

  @override
  String get err_hw_errKeepMax => 'The files are already kept for the longest time allowed (two years after the deadline)';

  @override
  String hwDueAt(String time) {
    return 'Due $time';
  }

  @override
  String get hwNoDue => 'No deadline';

  @override
  String get hwDueInPast => 'This deadline has passed; students will not be able to submit';

  @override
  String get hwAttachments => 'Attachments';

  @override
  String get hwAddAttachment => 'Add attachment';

  @override
  String hwAttachmentsHint(int n) {
    return 'Up to $n files of any type';
  }

  @override
  String get hwSaveDraft => 'Save draft';

  @override
  String get hwPublish => 'Publish';

  @override
  String get hwClose => 'Close submissions';

  @override
  String get hwCloseConfirm => 'Students will no longer be able to submit. Close submissions?';

  @override
  String get hwDeleteConfirm => 'Students will no longer see this assignment. Delete it?';

  @override
  String get hwStatusDraft => 'Draft';

  @override
  String get hwStatusPublished => 'Open';

  @override
  String get hwStatusClosed => 'Closed';

  @override
  String get hwSubmissions => 'Submissions';

  @override
  String hwSubmittedCount(int n, int total) {
    return '$n of $total submitted';
  }

  @override
  String get hwNoStudents => 'This course has no students yet';

  @override
  String get hwNotSubmitted => 'Not submitted';

  @override
  String get hwSubmitted => 'Submitted';

  @override
  String get hwMissed => 'Missed';

  @override
  String hwSubmittedAt(String time, int version) {
    return 'Submitted $time (version $version)';
  }

  @override
  String hwVersion(int version) {
    return 'Version $version';
  }

  @override
  String get hwMySubmission => 'My submission';

  @override
  String get hwReuploadHint => 'Submitting again replaces the previous submission with these files and links';

  @override
  String get hwPastDue => 'The deadline has passed; uploads are closed';

  @override
  String get hwSubmitDone => 'Assignment submitted';

  @override
  String hwFilesNotAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files were', one: '1 file was');
    return '$_temp0 not added. Check and add again';
  }

  @override
  String get hwAdd => 'Add';

  @override
  String get zoneTaipei => 'Taipei';

  @override
  String get zoneHongKong => 'Hong Kong';

  @override
  String get zoneShanghai => 'Shanghai';

  @override
  String get zoneTokyo => 'Tokyo';

  @override
  String get zoneSeoul => 'Seoul';

  @override
  String get zoneNewYork => 'New York';

  @override
  String get zoneSydney => 'Sydney';

  @override
  String get zoneLondon => 'London';

  @override
  String zoneWithCourse(String time, String course) {
    return '$time · course time $course';
  }

  @override
  String zoneTimeIn(String time, String city) {
    return '$time ($city)';
  }

  @override
  String zoneCourseTime(Object time) {
    return 'Course time $time';
  }

  @override
  String zoneNote(Object city) {
    return 'Shown in your time; the course runs on $city time';
  }

  @override
  String get hwAddFile => 'File';

  @override
  String get hwAddLinkItem => 'Link';

  @override
  String get hwAddLink => 'Add link';

  @override
  String get hwLinkLabel => 'Link address';

  @override
  String get hwLinkHelp => 'For example a shared document, a video or a website. Make sure your teacher may open it.';

  @override
  String get hwLinkAdd => 'Add';

  @override
  String get hwLinkOpen => 'Open link';

  @override
  String get hwLinkOpenFailed => 'The link could not be opened';

  @override
  String hwLinkCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count links', one: '1 link');
    return '$_temp0';
  }

  @override
  String get hwOpenSubmission => 'Open what was handed in';

  @override
  String get v_hw_validation_link => 'Enter a full address that starts with https://';

  @override
  String get v_hw_validation_submissionCount => 'Attach 1 to 10 files or links';

  @override
  String get hwSubmit => 'Submit assignment';

  @override
  String get hwResubmit => 'Resubmit';

  @override
  String get hwRemoveFile => 'Remove';

  @override
  String get hwStagedTag => 'Not yet submitted';

  @override
  String get hwStagedHint => 'The items above are not submitted yet. Select the button below to complete submission.';

  @override
  String hwFilesLimit(int max) {
    return 'Up to $max files and links together; add all of them, then press Submit once';
  }

  @override
  String hwFileCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count files', one: '1 file');
    return '$_temp0';
  }

  @override
  String get hwScored => 'Grading';

  @override
  String get hwScoredHint => 'Set full marks to score each submission; without them the course grade only counts whether it was submitted';

  @override
  String get hwMaxScore => 'Full marks';

  @override
  String hwScoreOf(String score, String max) {
    return '$score / $max';
  }

  @override
  String hwFullMarksOf(String max) {
    return 'Out of $max';
  }

  @override
  String get hwNotGraded => 'Not graded';

  @override
  String hwGradedCount(int n, int total) {
    return '$n of $total graded';
  }

  @override
  String get hwGrade => 'Grade';

  @override
  String hwGradeTitle(String name) {
    return 'Grade: $name';
  }

  @override
  String get hwScore => 'Score';

  @override
  String get hwFeedback => 'Feedback';

  @override
  String get hwFeedbackHint => 'Feedback for the student (optional)';

  @override
  String get hwGiveFullMarks => 'Set to full marks';

  @override
  String get hwGradeSaved => 'Grading saved';

  @override
  String get hwRelease => 'Release grades';

  @override
  String get hwUnrelease => 'Hide grades';

  @override
  String get hwReleaseConfirm =>
      'Students will see their own score and feedback, and the scores will count in the course grade. Release them?';

  @override
  String hwReleaseUngraded(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n submissions are not graded yet; once released they count as 0 in the course grade.',
      one: '1 submission is not graded yet; once released it counts as 0 in the course grade.',
    );
    return '$_temp0';
  }

  @override
  String get hwUnreleaseConfirm =>
      'Students will no longer see their score and feedback, and this assignment will not count in the course grade for now. Hide them?';

  @override
  String get hwReleaseGradeHidden =>
      'Students cannot see their course grade yet. To show it, open Course grade under Students & grades and turn on “Visible to students”.';

  @override
  String get hwReleased => 'Grades released';

  @override
  String get hwNotReleased => 'Grades not released — students cannot see them yet';

  @override
  String get hwResubmitted => 'Submitted again after grading — needs regrading';

  @override
  String get hwGradeHandedInAgain => 'The student handed in again, so nothing was saved. Check the files, then save again.';

  @override
  String get hwUnscoreTitle => 'Turn off grading?';

  @override
  String get hwUnscoreMessage =>
      'This assignment already has scores. Turning grading off hides them and leaves them out of the course grade; turn it back on to restore them.';

  @override
  String get hwUnscoreConfirm => 'Turn off grading';

  @override
  String get hwMyGrade => 'Grade';

  @override
  String get hwGradePending => 'The score and feedback will appear here after the teacher releases grades.';

  @override
  String get hwGradeForPrevious => 'This grade is for an earlier submission; your teacher has not regraded the new one yet';

  @override
  String get hwFfTitle => 'Feedback first';

  @override
  String get hwFfOnLabel => 'Feedback first is on';

  @override
  String get hwFfIntro =>
      'Once on, students read the feedback first and say what they will change (or upload one revised file) before they see the score. At the deadline every score shows by itself, and you can release scores at any time. Scores still count toward the course grade only after release.';

  @override
  String get hwFfOff => 'Feedback first is off for this assignment';

  @override
  String hwFfUngraded(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n submissions have no score or written feedback yet; grade them all first',
      one: '1 submission has no score or written feedback yet; grade it first',
    );
    return '$_temp0';
  }

  @override
  String get hwFfEnable => 'Turn on feedback first';

  @override
  String get hwFfEdit => 'Change deadline';

  @override
  String get hwFfDays => 'Response deadline';

  @override
  String hwFfDaysN(int n) {
    return '$n days';
  }

  @override
  String get hwFfAllowRevision => 'Allow one revised file';

  @override
  String get hwFfAllowRevisionHint => 'The original submission is kept; the revision is stored beside it';

  @override
  String hwFfUntil(String date) {
    return 'Respond by $date';
  }

  @override
  String get hwFfRevisionOn => 'Revised submissions accepted';

  @override
  String get hwFfRevisionOff => 'Revised submissions not accepted';

  @override
  String hwFfCounts(int students, int notOpened, int opened, int responded, int toReview) {
    String _temp0 = intl.Intl.pluralLogic(students, locale: localeName, other: '$students students', one: '1 student');
    return '$_temp0: $notOpened not opened, $opened opened, $responded responded ($toReview to review)';
  }

  @override
  String get hwFfRemind => 'Remind those who have not responded';

  @override
  String hwFfReminded(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return 'Reminded $_temp0';
  }

  @override
  String get hwFfRemindNone => 'Everyone has responded';

  @override
  String get hwFfTurnOff => 'Turn off feedback first';

  @override
  String get hwFfTurnOffConfirm =>
      'Scores go back to the ordinary release switch: students who have not responded will not see theirs, those who have still will, and their responses are kept. Turn it off?';

  @override
  String get hwFfStateNotOpened => 'Not opened';

  @override
  String get hwFfStateOpened => 'Opened, no response yet';

  @override
  String get hwFfStateResponded => 'Responded';

  @override
  String hwFfPoint(String text) {
    return 'To work on: $text';
  }

  @override
  String get hwFfRevision => 'Revised file';

  @override
  String get hwFfAccept => 'Accept';

  @override
  String get hwFfReject => 'Reject';

  @override
  String get hwFfAccepted => 'Accepted';

  @override
  String get hwFfRejected => 'Rejected';

  @override
  String hwFfLocked(String date) {
    return 'Your teacher turned on feedback first: read the feedback and say what you will change to see your score. It shows by itself after $date.';
  }

  @override
  String get hwFfOpen => 'Read the feedback';

  @override
  String get hwFfPick => 'Select one follow-up revision focus.';

  @override
  String get hwFfNote => 'Revision plan (20–200 characters)';

  @override
  String get hwFfNoteOptional => 'Revision plan (20–200 characters; optional when uploading a revised version)';

  @override
  String get hwFfRevise => 'Upload a revised file';

  @override
  String get hwFfReviseHint => 'One upload only; your original submission is kept';

  @override
  String get hwFfSubmit => 'Submit response';

  @override
  String hwFfOnce(String date) {
    return 'One response only, by $date';
  }

  @override
  String hwFeedbackLine(String text) {
    return 'Feedback: $text';
  }

  @override
  String gradeHwColumn(String title, String marks) {
    return '$title ($marks)';
  }

  @override
  String gradeHwUnreleased(String marks) {
    return '$marks, not released';
  }

  @override
  String get err_tas_errIsOwner => 'The primary teacher cannot also be added as a TA';

  @override
  String get err_tas_errNotEligible => 'This account cannot be a TA (TA or teacher accounts only)';

  @override
  String get err_courses_errHistoryDisabled => 'The teacher has turned off history for this course';

  @override
  String get err_group_errNameTaken => 'A group with this name already exists';

  @override
  String get err_group_errTooMany => 'This course has reached the maximum number of groups';

  @override
  String get v_attendance_validation_dateFormat => 'Invalid date';

  @override
  String get v_attendance_validation_dateRange => 'The end date cannot be before the start date';

  @override
  String get v_attendance_validation_scheduleEmpty => 'No sessions fall within these dates';

  @override
  String get v_attendance_validation_scheduleTooMany => 'Too many scheduled sessions; shorten the date range';

  @override
  String get v_attendance_validation_timeFormat => 'Invalid time (HH:mm)';

  @override
  String get v_attendance_validation_timezone => 'Invalid time zone';

  @override
  String get v_attendance_validation_weekdays => 'Pick at least one weekday';

  @override
  String get v_auth_validation_invalidLocale => 'Unsupported language';

  @override
  String get v_common_validation_duplicateIds => 'The list has duplicate entries';

  @override
  String get v_courses_validation_copyActivityNotFound => 'Some questions no longer exist; select again';

  @override
  String get v_courses_validation_copyDuplicateIds => 'The same question is selected more than once';

  @override
  String get v_courses_validation_copyNothingSelected => 'Select at least one question';

  @override
  String get v_courses_validation_copyTooMany => 'Too many questions to copy at once';

  @override
  String get v_group_validation_countRange => 'The number of groups is out of range';

  @override
  String get v_group_validation_countTooLarge => 'There cannot be more groups than students';

  @override
  String get v_group_validation_nameRequired => 'Enter a group name';

  @override
  String get v_group_validation_nameTooLong => 'Group names can be at most 30 characters';

  @override
  String get v_group_validation_notStudent => 'Only students can be put in groups';

  @override
  String get v_group_validation_tooMany => 'Too many groups';

  @override
  String get v_group_validation_tooManyMembers => 'Too many members';

  @override
  String get v_roster_validation_groupNameTooLong => 'Group names can be at most 30 characters';

  @override
  String get v_roster_validation_notMember => 'This person is not a student in this course';

  @override
  String get v_roster_validation_pasteEmpty => 'Paste the roster first';

  @override
  String get v_roster_validation_reorderMismatch => 'The roster has changed; reload and sort again';

  @override
  String get v_schools_validation_nameRequired => 'Enter a school name';

  @override
  String get v_schools_validation_nameTooLong => 'The school name can be at most 60 characters';

  @override
  String get v_schools_validation_unknown => 'School not found';

  @override
  String get err_live_errKindMismatch => 'This action does not apply to this kind of question';

  @override
  String get err_live_errNotClosed => 'Close the question before resetting it';

  @override
  String get err_live_errNotSchedulable => 'This question cannot be scheduled or unscheduled in its current state';

  @override
  String get err_public_errCodeInvalid => 'The code is invalid or the question is not open to the public';

  @override
  String get err_public_errGuestInvalid => 'Your guest session has expired. Enter the code again';

  @override
  String get err_public_errNotAllowed => 'This question cannot be opened to the public';

  @override
  String get v_activities_validation_duplicateLabel => 'The correct answer is listed twice';

  @override
  String get v_activities_validation_itemsRequired => 'A question set needs at least one question';

  @override
  String get v_activities_validation_kind => 'Invalid question kind';

  @override
  String get v_activities_validation_quickLabel => 'Invalid quick-question option';

  @override
  String get v_activities_validation_tooManyItems => 'Too many questions in this set';

  @override
  String get v_live_validation_answersRequired => 'Answer at least one question';

  @override
  String get v_live_validation_duplicateItem => 'The same question was answered twice';

  @override
  String get err_announce_errFileInvalid => 'An attachment is invalid or not in this course; upload it again';

  @override
  String get err_draw_errAnonymous => 'Cannot draw from answers to an anonymous question';

  @override
  String get err_draw_errEmptyPool => 'There are no students to draw from';

  @override
  String get v_announce_validation_bodyTooLong => 'Announcements can be at most 10,000 characters';

  @override
  String get v_announce_validation_titleRequired => 'Enter a title';

  @override
  String get v_announce_validation_titleTooLong => 'Titles can be at most 100 characters';

  @override
  String get v_announce_validation_tooManyAttachments => 'At most 5 attachments';

  @override
  String get v_draw_validation_activityNotAllowed => 'Only the answered scope takes a question';

  @override
  String get v_draw_validation_activityRequired => 'Pick the question to draw answerers from';

  @override
  String get v_draw_validation_countRange => 'Draw between 1 and 10 people';

  @override
  String get v_draw_validation_scope => 'Invalid draw scope';

  @override
  String get v_push_validation_appVersionInvalid => 'Invalid app version';

  @override
  String get v_push_validation_platformInvalid => 'Invalid device platform';

  @override
  String get v_push_validation_tokenInvalid => 'Invalid push token';

  @override
  String get profileTitle => 'Profile';

  @override
  String get fieldDefaultStudentNo => 'Default student ID';

  @override
  String get defaultStudentNoHint => 'Filled in when you join a course; optional';

  @override
  String get profileSave => 'Save profile';

  @override
  String get profileSaved => 'Profile saved';

  @override
  String get notifyTitle => 'Push notifications';

  @override
  String get notifyAnnouncement => 'Course announcements';

  @override
  String get notifyActivityOpen => 'Questions open';

  @override
  String get tasManage => 'Manage teachers and TAs';

  @override
  String get staffTitle => 'Teachers and TAs';

  @override
  String get staffIntro =>
      'Teachers manage everything in the course; only the primary teacher deletes the course or removes other teachers. TAs help with attendance, questions and the roster.';

  @override
  String get staffAdd => 'Add teacher or TA';

  @override
  String get staffRemove => 'Remove';

  @override
  String get staffLevelPrimary => 'Primary teacher';

  @override
  String get staffLevelTeacher => 'Teacher';

  @override
  String get staffLevelTa => 'TA';

  @override
  String get staffTeacherHint => 'Enter the email of an existing teacher account. A TA of this course becomes a teacher.';

  @override
  String get staffTaHint =>
      'An email without an account gets a TA invitation; they join by signing in with Google or Apple using the same email.';

  @override
  String get teacherAdded => 'Teacher added';

  @override
  String get teacherAlreadyMember => 'Already a teacher of this course';

  @override
  String get teacherRemove => 'Remove teacher';

  @override
  String teacherRemoveConfirm(String name) {
    return 'Remove \"$name\" as a teacher? They will no longer manage this course.';
  }

  @override
  String get teacherRemoved => 'Teacher removed';

  @override
  String get teacherLeave => 'Leave course';

  @override
  String get teacherLeaveConfirm => 'You will no longer manage this course until the primary teacher adds you again.';

  @override
  String get err_teachers_errNoAccount => 'No account uses this email; ask them to sign in and switch to a teacher account first';

  @override
  String get err_teachers_errNotTeacher => 'This is not a teacher account';

  @override
  String get err_teachers_errPrimary => 'The primary teacher cannot be removed';

  @override
  String get err_courses_errPrimaryOnly => 'Only the primary teacher can perform this action.';

  @override
  String get taInvited => 'TA added';

  @override
  String get taInvitedNewAccount =>
      'TA invitation created. They join by signing in with Google or Apple using the same email. The invitation is valid for 90 days and can be renewed from the roster. UniCou sends no email, so let them know yourself.';

  @override
  String get taAlreadyMember => 'This user is already a TA in this course';

  @override
  String get taRemove => 'Remove TA';

  @override
  String taRemoveConfirm(String name) {
    return 'Remove \"$name\" as a TA? They will no longer be able to manage this course.';
  }

  @override
  String get taRemoved => 'TA removed';

  @override
  String get attSchedules => 'Scheduled attendance';

  @override
  String get attSchedulesEmpty => 'No scheduled attendance yet';

  @override
  String get attSchedulesHint => 'Creates attendance sheets at a fixed weekly time.';

  @override
  String get attScheduleUpcoming => 'Sheets still to open';

  @override
  String get attUpcomingMore => 'Show more';

  @override
  String get attScheduleAutoOpen => 'Open automatically on schedule';

  @override
  String get attScheduleNew => 'New schedule';

  @override
  String get attScheduleCreate => 'Create schedule';

  @override
  String get attScheduleStartDate => 'Start date';

  @override
  String get attScheduleEndDate => 'End date';

  @override
  String get attScheduleWeekdays => 'Repeat on';

  @override
  String get attScheduleTime => 'Opens at';

  @override
  String attScheduleTimezoneNote(Object city) {
    return 'Dates and times are those of the course ($city); times already past are skipped.';
  }

  @override
  String get attScheduleGpsHint => 'Your current position becomes the center of every sheet: create it in the classroom.';

  @override
  String attSchedulePreview(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n sheets', one: '1 sheet');
    return '$_temp0 will be created';
  }

  @override
  String attScheduleTooMany(int max) {
    return 'At most $max sheets at once: shorten the dates or pick fewer days';
  }

  @override
  String get attScheduleNoDays => 'No matching day in this date range';

  @override
  String attScheduleRangeTooLong(int days) {
    return 'Shorten the date range to $days days or fewer.';
  }

  @override
  String attScheduleCreated(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n scheduled sheets', one: '1 scheduled sheet');
    return '$_temp0 created';
  }

  @override
  String attScheduleWindow(int onTime, int late) {
    return 'On time $onTime min, late $late min';
  }

  @override
  String attScheduleCounts(int scheduled, int started, int cancelled) {
    return 'Pending $scheduled · opened $started · canceled $cancelled';
  }

  @override
  String attScheduleNext(String time) {
    return 'Next opens $time';
  }

  @override
  String get attScheduleDelete => 'Delete schedule';

  @override
  String get attScheduleDeleteConfirm => 'Sheets that have not opened yet are canceled; opened and closed ones stay. Delete?';

  @override
  String attScheduleDeleted(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n pending sheets', one: '1 pending sheet');
    return 'Schedule deleted; $_temp0 canceled';
  }

  @override
  String attScheduledFor(String time) {
    return 'Opens $time';
  }

  @override
  String get attScheduleAutoOpenHint => 'When off, you start each sheet yourself; a sheet nobody starts in time is canceled.';

  @override
  String get attStartNow => 'Start now';

  @override
  String get attStartEarlyTitle => 'Start early';

  @override
  String attStartEarlyConfirm(String time) {
    return 'This sheet is due to open $time. Once started, students can check in. Start it now?';
  }

  @override
  String get attScheduledHint =>
      'If the schedule does not open sheets automatically, start this one here; a sheet nobody starts in time is canceled.';

  @override
  String get attScheduledGpsHint => 'The center is the position saved with the schedule, not where you are now.';

  @override
  String get attNotOpenedYet => 'Not open yet';

  @override
  String get attCancelledNeverOpened => 'This sheet never opened, so it has no records';

  @override
  String attCancelledWas(String time) {
    return 'It was due to open $time';
  }

  @override
  String get attFilterAll => 'All';

  @override
  String get attFilterReview => 'To review';

  @override
  String get attRecordsSearchHint => 'Search name or student number';

  @override
  String get attRecordsNoMatch => 'No students match the search or filter';

  @override
  String get attReviewSharedDevice => 'Same device used by several students';

  @override
  String get attReviewMockLocation => 'Device reported a simulated location';

  @override
  String get attReviewOther => 'Something else to check';

  @override
  String get attReviewNote => 'These are signs to check, not proof of anything.';

  @override
  String get attReviewConfirm => 'Mark as checked';

  @override
  String get attReviewed => 'Checked';

  @override
  String get attTable => 'Attendance table';

  @override
  String get attTableHint => 'Select a date or a cell to open that sheet.';

  @override
  String get attTableSearchHint => 'Search name or student number';

  @override
  String get attTableNoMatch => 'No students match the search';

  @override
  String get attTableNoStudents => 'This course has no students yet';

  @override
  String get attTableInProgress =>
      'Attendance, a question or an exam is still in progress or being finalized. It is not included in this table yet.';

  @override
  String get attTableExcel => 'Go to Excel export';

  @override
  String get attTableStudent => 'Student';

  @override
  String get attNotOnRoster => 'Not on roster';

  @override
  String get attRateNone => 'No attendance records yet';

  @override
  String attTableCell(String student, String sheet, String status) {
    return '$student, $sheet, $status';
  }

  @override
  String attTableTotal(String student, String status, int n) {
    return '$student, $status: $n';
  }

  @override
  String attMarkRest(int n) {
    return 'Mark the other $n on time';
  }

  @override
  String get attMarkRestTitle => 'Mark the rest on time';

  @override
  String attMarkRestConfirm(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n absent students have', one: '1 absent student has');
    return '$_temp0 not checked in and not been changed by staff. Mark them on time? Check-ins, leave and changed records stay as they are.';
  }

  @override
  String attMarkRestDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return '$_temp0 marked on time';
  }

  @override
  String get attMarkRestNone => 'There was nothing left to change';

  @override
  String attMarkRestUndone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return '$_temp0 restored to absent';
  }

  @override
  String attMarkRestPartlyUndone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return '$_temp0 restored to absent. The others were changed since and stay as they are.';
  }

  @override
  String get attUndo => 'Undo';

  @override
  String get attWeekday0 => 'Sun';

  @override
  String get attWeekday1 => 'Mon';

  @override
  String get attWeekday2 => 'Tue';

  @override
  String get attWeekday3 => 'Wed';

  @override
  String get attWeekday4 => 'Thu';

  @override
  String get attWeekday5 => 'Fri';

  @override
  String get attWeekday6 => 'Sat';

  @override
  String get gpsMap => 'GPS map review';

  @override
  String gpsMapSummary(int radius, int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n positions', one: '1 position');
    return 'Radius $radius m · $_temp0';
  }

  @override
  String get gpsMapHint =>
      'North is up; the center is the teacher\'s position when the sheet opened. Tap a dot or use the list below to see the student.';

  @override
  String get gpsMapNoPins => 'No attendance records with location yet';

  @override
  String get gpsMapPurged => 'Positions were deleted after the retention period';

  @override
  String get gpsMapNoCenter => 'This sheet has no center, so there is no map';

  @override
  String get gpsMapInside => 'Inside';

  @override
  String get gpsMapReview => 'Possibly off-site or another sign';

  @override
  String gpsMapDistance(int n) {
    return '$n m from the center';
  }

  @override
  String gpsMapAccuracy(int n) {
    return 'Accuracy ±$n m';
  }

  @override
  String get gpsMapMarkAbsent => 'Mark absent';

  @override
  String get myAttendance => 'My attendance';

  @override
  String get myAttendanceEmpty => 'No closed attendance yet';

  @override
  String myAttendanceRate(String rate) {
    return 'Attendance $rate';
  }

  @override
  String get myNotOnRoster => 'Not on the roster then';

  @override
  String get myHistoryDisabled => 'The teacher has turned off personal history for this course';

  @override
  String get myStats => 'My statistics';

  @override
  String get myStatsEmpty => 'No closed attendance sessions or questions yet';

  @override
  String myStatsAnsweredOf(int answered, int total) {
    return 'Answered $answered of $total';
  }

  @override
  String myStatsCorrectOf(int n) {
    return '$n correct (items with an answer key)';
  }

  @override
  String myStatsAttendedOf(int n, int attended) {
    return 'Present at $attended of $n';
  }

  @override
  String get myStatsByFolder => 'By chapter';

  @override
  String get courseStudentAccess => 'Student access';

  @override
  String get courseVisibleToStudents => 'Show this course to students';

  @override
  String get courseVisibleToStudentsHint => 'When off, students no longer see or open this course';

  @override
  String get courseHistoryEnabled => 'Students can view their history';

  @override
  String get courseHistoryEnabledHint => 'Lets students look back at their own answers and attendance';

  @override
  String get courseDelete => 'Delete course';

  @override
  String get courseDeleteHint => 'Students and TAs lose access; running attendance and questions are ended.';

  @override
  String get courseDeleteOwnerOnly => 'Only the primary teacher can delete the course';

  @override
  String courseDeleteConfirmTitle(String title) {
    return 'Delete \"$title\"?';
  }

  @override
  String get courseDeleteTypeName => 'Type the course name to confirm';

  @override
  String get courseDeleted => 'Course deleted';

  @override
  String get copyActivities => 'Copy from another course';

  @override
  String get copyActivitiesHint => 'Copies become drafts; responses are not copied';

  @override
  String get copySourceCourse => 'Source course';

  @override
  String get copyNoActivities => 'This course has no questions';

  @override
  String get copyTargetFolder => 'Put into chapter';

  @override
  String get copyNoFolder => 'No chapter';

  @override
  String copySelected(int n, int max) {
    return '$n selected (up to $max)';
  }

  @override
  String copyAction(int n) {
    return 'Copy $n';
  }

  @override
  String copyDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return 'Copied $_temp0';
  }

  @override
  String get rosterReorder => 'Reorder seats';

  @override
  String get rosterReorderDone => 'Done';

  @override
  String get rosterReorderHint => 'Drag or use the arrows; seat numbers are renumbered automatically';

  @override
  String get seatMoveUp => 'Move up';

  @override
  String get seatMoveDown => 'Move down';

  @override
  String get rosterGroups => 'Groups';

  @override
  String get importModeFile => 'File';

  @override
  String get importModePaste => 'Paste';

  @override
  String get importPasteIntro =>
      'Copy the columns \"student ID or email, name, group (optional)\" from a spreadsheet and paste them, one student per line.';

  @override
  String get importPasteLabel => 'Roster';

  @override
  String get importPastePreview => 'Preview';

  @override
  String get importGroupNote => 'Add a group column to put students into groups as they are imported.';

  @override
  String get importGroupsTitle => 'Groups';

  @override
  String importGroupChip(String name, int n) {
    return '$name ($n)';
  }

  @override
  String get importGroupNew => 'New group';

  @override
  String importGrouped(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return '$_temp0 placed in groups';
  }

  @override
  String get groupsTitle => 'Groups';

  @override
  String get groupsEmpty => 'No groups yet';

  @override
  String get groupAdd => 'Add group';

  @override
  String get groupName => 'Group name';

  @override
  String get groupNameHint => 'Leave blank to number it automatically';

  @override
  String get groupDelete => 'Delete group';

  @override
  String groupDeleteConfirm(String name) {
    return 'Delete \"$name\"? Its members become ungrouped.';
  }

  @override
  String get groupEditMembers => 'Edit members';

  @override
  String groupMemberCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n members', one: '1 member');
    return '$_temp0';
  }

  @override
  String get groupUngrouped => 'Not in a group';

  @override
  String groupInOther(String name) {
    return 'Now in \"$name\"';
  }

  @override
  String get groupNoMembers => 'No members yet';

  @override
  String get groupAuto => 'Auto-group';

  @override
  String get groupAutoCount => 'Number of groups';

  @override
  String groupAutoHint(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return 'Shuffles $_temp0 into balanced groups. This replaces every existing group.';
  }

  @override
  String groupAutoCountInvalid(int max) {
    return 'Enter 1 to $max';
  }

  @override
  String get groupAutoAction => 'Group';

  @override
  String get groupDisband => 'Disband all';

  @override
  String get groupDisbandConfirm => 'Disband every group? All students become ungrouped.';

  @override
  String get myGroup => 'My group';

  @override
  String get myGroupNone => 'Not in any group yet';

  @override
  String get courseNoMeetings => 'No class times yet';

  @override
  String get courseHiddenFromStudents => 'Hidden from students';

  @override
  String get tabAnnouncements => 'Announcements';

  @override
  String get annTitle => 'Announcement';

  @override
  String get annNew => 'New announcement';

  @override
  String get annEdit => 'Edit announcement';

  @override
  String get annDelete => 'Delete announcement';

  @override
  String get annDeleteConfirm => 'Students will no longer see this announcement and its attachments will be removed. Delete it?';

  @override
  String get annDeleted => 'Announcement deleted';

  @override
  String annEditedAt(Object time) {
    return 'Edited $time';
  }

  @override
  String get annAttachments => 'Attachments';

  @override
  String annAttachmentCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n attachments', one: '1 attachment');
    return '$_temp0';
  }

  @override
  String get annUnread => 'Unread';

  @override
  String annMarkAllRead(Object n) {
    return 'Mark all read ($n)';
  }

  @override
  String get annEmpty => 'No announcements yet';

  @override
  String liveNewAnnouncements(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new announcements. Select to show',
      one: '1 new announcement. Select to show',
    );
    return '$_temp0';
  }

  @override
  String liveNewTopics(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new topics. Select to show',
      one: '1 new topic. Select to show',
    );
    return '$_temp0';
  }

  @override
  String get liveNewReply => 'New reply';

  @override
  String get liveNewMessage => 'New message';

  @override
  String liveNewAssignments(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count new assignments. Select to show',
      one: '1 new assignment. Select to show',
    );
    return '$_temp0';
  }

  @override
  String get rosterLiveStale => 'The roster changed. Select to reload';

  @override
  String rosterLiveAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count new members', one: '1 new member');
    return '$_temp0';
  }

  @override
  String rosterLiveRemoved(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count members left', one: '1 member left');
    return '$_temp0';
  }

  @override
  String get hwFilesStale => 'Submitted again. Reload to get the files';

  @override
  String get hwEditedElsewhere =>
      'Someone else changed this assignment while you were editing. Saving will report a conflict first; save again to overwrite their change.';

  @override
  String get hwSaveOverwrites => 'Nothing was saved. Saving again overwrites their change.';

  @override
  String get annPickOne => 'Select an announcement to view its contents';

  @override
  String get hwPickOne => 'Select an assignment to view its contents';

  @override
  String get attPickOne => 'Pick a sheet to see its records';

  @override
  String get annFieldTitle => 'Title';

  @override
  String get annFieldBody => 'Body';

  @override
  String get annAddAttachment => 'Add attachment';

  @override
  String annAttachmentsHint(Object n) {
    return 'Up to $n files, PDF or images';
  }

  @override
  String get annPost => 'Post';

  @override
  String get annPosted => 'Announcement posted';

  @override
  String get annSaved => 'Announcement saved';

  @override
  String get annConflictTitle => 'Announcement changed';

  @override
  String get annConflictMessage =>
      'This announcement was just changed elsewhere. Load the latest version (discarding your changes) or overwrite it with yours?';

  @override
  String get annConflictOverwrite => 'Overwrite with current version';

  @override
  String get pushOpen => 'View';

  @override
  String get actTypeImage => 'Image answer';

  @override
  String get actKindQuestion => 'Question';

  @override
  String get actKindSet => 'Question set';

  @override
  String actSetCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n items', one: '1 item');
    return 'Set · $_temp0';
  }

  @override
  String actItemNo(int n) {
    return 'Item $n';
  }

  @override
  String get actAddItem => 'Add item';

  @override
  String get actRemoveItem => 'Remove item';

  @override
  String get sectionStart => 'Start a new part here';

  @override
  String get sectionTitleLabel => 'Part heading';

  @override
  String get sectionTitleHint => 'For example “Part 1: Networking basics”. The questions below belong to it, up to the next heading';

  @override
  String get sectionRemove => 'Remove this part heading';

  @override
  String get sectionTitleRequired => 'Enter a heading, or remove it';

  @override
  String get sectionTitleSame => 'Same heading as the part before, so the two would become one. Use a different heading';

  @override
  String sectionContinued(String title) {
    return '$title (continued)';
  }

  @override
  String get actQuickShort => 'Quick';

  @override
  String get actGroupShort => 'Group';

  @override
  String get actGroupMode => 'Answer as groups';

  @override
  String get actGroupModeHint => 'One answer per group, using the groups when answering opens; members see their group\'s answer';

  @override
  String get actRequireImage => 'Require an image';

  @override
  String get actRequireImageHint => 'Students answer with a photo or image and an optional note';

  @override
  String get actImageAnswerHint => 'Students upload one image, with an optional note';

  @override
  String get actAddImage => 'Add image';

  @override
  String get actPromptImage => 'Question image';

  @override
  String get actOptionImage => 'Option image';

  @override
  String get actRemoveImage => 'Remove image';

  @override
  String get liveQuickTitle => 'Quick question';

  @override
  String get liveQuickHint => 'Pick a type and it starts right away; ask the question aloud';

  @override
  String liveQuickChoice(String type) {
    return '$type (A–D)';
  }

  @override
  String liveAnsweredGroups(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n groups', one: '1 group');
    return '$_temp0 answered';
  }

  @override
  String liveAnsweredGroupsOf(int n, int total) {
    String _temp0 = intl.Intl.pluralLogic(total, locale: localeName, other: '$total groups', one: '1 group');
    return '$n / $_temp0 answered';
  }

  @override
  String get liveNoGroupName => 'No group';

  @override
  String get liveImageRequired => 'Image answer';

  @override
  String get liveUploadImage => 'Upload an image';

  @override
  String get liveImageNote => 'Note (optional)';

  @override
  String get liveSubmitSet => 'Submit all answers';

  @override
  String liveMyGroup(String name) {
    return 'Your group: $name';
  }

  @override
  String get liveGroupHint => 'Any member\'s answer counts for the whole group';

  @override
  String get liveAnsweredByGroup => 'A group member has submitted the group answer';

  @override
  String get liveReview => 'Review';

  @override
  String get liveExport => 'Export results';

  @override
  String get liveExportDownload => 'Download';

  @override
  String get liveReset => 'Clear records';

  @override
  String get liveResetConfirm =>
      'After clearing, this question can be opened again as a new run; earlier records stay in the review page. Clear the records?';

  @override
  String get liveResetDone => 'Records cleared. This question can be opened again';

  @override
  String liveRunNo(int n) {
    return 'Run $n';
  }

  @override
  String get liveCloseDialog => 'Close';

  @override
  String get reviewScoreDistribution => 'Score distribution';

  @override
  String reviewCorrectItems(int n, int total) {
    return '$n / $total correct';
  }

  @override
  String reviewAnsweredItems(int n, int total) {
    return '$n / $total answered';
  }

  @override
  String reviewPeople(int n) {
    return '$n';
  }

  @override
  String reviewGroups(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n groups', one: '1 group');
    return '$_temp0';
  }

  @override
  String get reviewNotAnswered => 'Not answered';

  @override
  String get reviewByStudent => 'By student';

  @override
  String get reviewByGroup => 'By group';

  @override
  String get reviewAnonymous => 'Anonymous: respondents are not listed';

  @override
  String get drawTitle => 'Draw';

  @override
  String get drawScope => 'Draw from';

  @override
  String get drawScopeAll => 'Whole class';

  @override
  String get drawScopeGroup => 'Groups';

  @override
  String get drawScopeAnswered => 'Respondents';

  @override
  String get drawScopeOption => 'Students who selected a specific option';

  @override
  String get drawOptionLabel => 'Option';

  @override
  String drawOtherOfItem(String item) {
    return '$item: Other';
  }

  @override
  String drawCountPeople(int n) {
    return 'Draw $n';
  }

  @override
  String drawCountGroups(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n groups', one: '1 group');
    return 'Draw $_temp0';
  }

  @override
  String get drawGo => 'Draw';

  @override
  String get drawResultTitle => 'Draw result';

  @override
  String get drawYou => 'You have been selected';

  @override
  String drawSeat(int n) {
    return 'Seat $n';
  }

  @override
  String drawPool(int n) {
    return 'Drawn from $n';
  }

  @override
  String get err_live_errNoGroup =>
      'You are not in any group for this question, so you cannot answer. Ask your teacher to check your group.';

  @override
  String get v_activities_validation_answerMode => 'Invalid answer mode';

  @override
  String get v_activities_validation_mediaNotUsable => 'This image cannot be used; upload it again';

  @override
  String get v_activities_validation_noGroups => 'The course has no groups yet';

  @override
  String get v_activities_validation_requireImage => 'Invalid \"require an image\" setting';

  @override
  String get v_activities_validation_requireImageType => 'Only open-answer items can require an image';

  @override
  String get v_live_validation_answerShape => 'Invalid answer format';

  @override
  String get v_live_validation_imageNotUsable => 'This image cannot be used; upload it again';

  @override
  String get v_live_validation_imageRequired => 'This question needs an image';

  @override
  String get actKindPeer => 'Peer review';

  @override
  String get actKindQuestionHint => 'One item at a time, for live in-class responses.';

  @override
  String get actKindSetHint => 'Several items in one set, answered and submitted together.';

  @override
  String get actKindExamHint => 'A scored exam with points and a time limit.';

  @override
  String get actKindPeerHint => 'Students rate each other against the scoring criteria.';

  @override
  String get actKindLockedHint => 'The type cannot be changed after creation. Confirm the type before saving.';

  @override
  String get peerMode => 'Mode';

  @override
  String get peerModeInter => 'Between groups';

  @override
  String get peerModeIntra => 'Within groups';

  @override
  String get peerModeInterHint => 'Groups rate the presenting group(s); the teacher can switch the presenting group at any time.';

  @override
  String get peerModeIntraHint => 'Members rate their teammates (not themselves).';

  @override
  String get peerNeedsGroups => 'The course needs groups before this can open.';

  @override
  String get peerCriteria => 'Criteria';

  @override
  String peerCriterionNo(int n) {
    return 'Criterion $n';
  }

  @override
  String get peerCriterionName => 'Name';

  @override
  String get peerRatingEnabled => 'Score';

  @override
  String get peerCommentEnabled => 'Comment';

  @override
  String get peerMaxScore => 'Max score';

  @override
  String get peerDescriptions => 'Score descriptions (optional)';

  @override
  String get peerDescriptionsHint => 'One per line: line 1 describes score 1, and so on';

  @override
  String get peerAddCriterion => 'Add criterion';

  @override
  String get peerRemoveCriterion => 'Remove criterion';

  @override
  String get peerAnonymousHint => 'Results never show who rated';

  @override
  String peerReviewerCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n reviewers', one: '1 reviewer');
    return '$_temp0 so far';
  }

  @override
  String get peerPresenting => 'Presenting';

  @override
  String get peerOpenGroupsIntra => 'Groups rating each other';

  @override
  String get peerTargetsHint => 'Select a group to expand or collapse it for rating';

  @override
  String get peerNoTargets => 'No group is open for rating';

  @override
  String get peerMultiTargets => 'Several at once';

  @override
  String get peerOpenAll => 'Open all';

  @override
  String get peerCloseAll => 'Close all';

  @override
  String get peerHideReviewers => 'Hide reviewers';

  @override
  String get peerResults => 'Results';

  @override
  String get peerNoResults => 'No ratings yet';

  @override
  String peerTotalOf(String total, int max) {
    return '$total / $max';
  }

  @override
  String get peerUnrated => 'Not rated yet';

  @override
  String peerReviewers(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n reviewers', one: '1 reviewer');
    return '$_temp0';
  }

  @override
  String peerCriterionAvg(String name, String avg, int max, int n) {
    return '$name: average $avg / $max ($n)';
  }

  @override
  String get peerComments => 'Comments';

  @override
  String get peerNoComments => 'No comments';

  @override
  String get peerUnknownMember => 'Member';

  @override
  String peerPresentingNow(String names) {
    return 'Presenting: $names';
  }

  @override
  String get peerRateGroups => 'Select a group to rate';

  @override
  String get peerRateTeammates => 'Rate your teammates';

  @override
  String peerOwnGroupLabel(String name) {
    return '$name (your group)';
  }

  @override
  String peerRating(String name) {
    return 'Rating $name';
  }

  @override
  String get peerNotScored => 'Drag to score';

  @override
  String peerScoreOf(int score, int max) {
    return '$score / $max';
  }

  @override
  String get peerCommentHint => 'Comment (optional)';

  @override
  String get peerSubmit => 'Submit rating';

  @override
  String get peerScoreAll => 'Please rate all criteria';

  @override
  String peerRated(String name) {
    return 'You rated $name';
  }

  @override
  String get peerWaitTargets => 'Waiting for the teacher to open a group';

  @override
  String get peerOwnGroupPresenting => 'Your group is presenting; you cannot rate your own group';

  @override
  String get peerNoTeammates => 'Your group has no one else to rate';

  @override
  String get peerAnonymousNotice => 'Anonymous rating';

  @override
  String get peerResultsTeacherOnly => 'Only the teacher sees the results';

  @override
  String get err_peer_errNotPeer => 'This is not a peer review';

  @override
  String get err_peer_errNotTarget => 'You cannot rate this target right now';

  @override
  String get err_peer_errOwnGroup => 'You cannot rate your own group';

  @override
  String get err_peer_errSelfReview => 'You cannot rate yourself';

  @override
  String get v_peer_validation_commentDisabled => 'This criterion takes no comment';

  @override
  String get v_peer_validation_commentEnabled => 'Invalid comment setting';

  @override
  String get v_peer_validation_commentTooLong => 'Comments are at most 1000 characters';

  @override
  String get v_peer_validation_criteriaIncomplete => 'Fill in every criterion';

  @override
  String get v_peer_validation_criteriaRequired => 'Add at least one criterion';

  @override
  String get v_peer_validation_criterionEmpty => 'Turn on scoring or comments';

  @override
  String get v_peer_validation_criterionNameRequired => 'Enter a name';

  @override
  String get v_peer_validation_criterionNameTooLong => 'Names are at most 50 characters';

  @override
  String get v_peer_validation_descriptionTooLong => 'Each description is at most 200 characters';

  @override
  String get v_peer_validation_descriptionsTooMany => 'There are more descriptions than the maximum score';

  @override
  String get v_peer_validation_duplicateCriterion => 'Each criterion can be scored once';

  @override
  String get v_peer_validation_duplicateGroup => 'A group is listed twice';

  @override
  String get v_peer_validation_groupIds => 'Invalid groups';

  @override
  String get v_peer_validation_hideReviewers => 'Invalid option';

  @override
  String get v_peer_validation_individualOnly => 'Peer reviews are rated individually';

  @override
  String get v_peer_validation_maxScoreRange => 'Max score must be 1–30';

  @override
  String get v_peer_validation_mode => 'Choose a mode';

  @override
  String get v_peer_validation_noGroups => 'The course has no groups yet';

  @override
  String get v_peer_validation_noItems => 'A peer review has no questions';

  @override
  String get v_peer_validation_notPeer => 'Only peer reviews have criteria';

  @override
  String get v_peer_validation_oneTarget => 'Pick one target';

  @override
  String get v_peer_validation_ratingDisabled => 'This criterion takes no score';

  @override
  String get v_peer_validation_ratingEnabled => 'Invalid scoring setting';

  @override
  String get v_peer_validation_scoreRange => 'Score out of range';

  @override
  String get v_peer_validation_scoreRequired => 'Give a score';

  @override
  String get v_peer_validation_scoresRequired => 'Fill in the rating';

  @override
  String get v_peer_validation_settingsRequired => 'Set up the criteria';

  @override
  String get v_peer_validation_tooManyCriteria => 'At most 20 criteria';

  @override
  String get v_peer_validation_tooManyTargets => 'Too many groups';

  @override
  String get v_peer_validation_unknownCriterion => 'Unknown criterion';

  @override
  String get v_peer_validation_unknownGroup => 'Unknown group';

  @override
  String get examKind => 'Exam';

  @override
  String examKindCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n items', one: '1 item');
    return 'Exam · $_temp0';
  }

  @override
  String get examPoints => 'Points';

  @override
  String get examPointsUnit => 'pts';

  @override
  String examPointsValue(String points) {
    return '$points pts';
  }

  @override
  String examTotalPoints(String points) {
    return 'Full marks $points';
  }

  @override
  String get examShuffleItems => 'Shuffle item order';

  @override
  String get examShuffleOptions => 'Shuffle option order';

  @override
  String get examMultiScoring => 'Multiple-choice scoring';

  @override
  String get examMultiAllOrNothing => 'All or nothing';

  @override
  String get examMultiPerOption => 'Per option';

  @override
  String get examMultiAllOrNothingHint => 'Full points only when every option is correct.';

  @override
  String get examMultiPerOptionHint =>
      'Each option is judged separately; points are proportional to the options judged correctly, never negative.';

  @override
  String get examNamedNotice => 'Scored exams are always named and answered individually.';

  @override
  String get examExplanation => 'Explanation';

  @override
  String get examExplanationAdd => 'Explanation (image or PDF)';

  @override
  String get examExplanationRemove => 'Remove explanation';

  @override
  String get examExplanationPdf => 'Download explanation (PDF)';

  @override
  String get examSubmit => 'Submit';

  @override
  String examSubmitAnswered(int answered, int total) {
    String _temp0 = intl.Intl.pluralLogic(total, locale: localeName, other: '$total items', one: '1 item');
    return '$answered of $_temp0 answered';
  }

  @override
  String examSubmitMissing(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n items are still unanswered', one: '1 item is still unanswered');
    return '$_temp0';
  }

  @override
  String get examSubmitFinal => 'You cannot change your answers after handing in.';

  @override
  String get examDraftRestored => 'Restored your unsubmitted answers';

  @override
  String liveDraftSavedAt(String time) {
    return 'Draft saved $time · not sent yet';
  }

  @override
  String get liveDraftSaveFailed => 'This device could not back up the answer. Keep this page open and submit as soon as possible.';

  @override
  String get examAwaitReveal => 'Submitted. Your score and explanations appear once the teacher reveals them';

  @override
  String get examNotHandedIn => 'The exam has ended; not submitted';

  @override
  String get examMyScore => 'My score';

  @override
  String examScoreOf(String score, String points) {
    return '$score / $points pts';
  }

  @override
  String examScoreBreakdown(String auto, String manual) {
    return 'Auto $auto · Manual $manual';
  }

  @override
  String get examStatusNotStarted => 'Not started';

  @override
  String get examStatusInProgress => 'In progress';

  @override
  String get examStatusSubmitted => 'Submitted';

  @override
  String get examTimeLeft => 'Time left';

  @override
  String hotspotAnswerAt(String x, String y) {
    return 'Your answer is at $x across and $y down the picture.';
  }

  @override
  String get hotspotNoAnswer => 'No answer yet.';

  @override
  String hotspotCursorAt(String x, String y) {
    return 'Cursor at $x across, $y down.';
  }

  @override
  String get hotspotKeyboardHint =>
      'Move the cursor with the arrow keys (hold Shift for bigger steps) and press Enter or Space to place your answer; you can also tap the picture.';

  @override
  String examTimeLeftSemantics(int minutes, int seconds) {
    return '$minutes min $seconds sec left';
  }

  @override
  String get examTimeLeftFiveMin => '5 minutes left';

  @override
  String get examTimeLeftOneMin => '1 minute left';

  @override
  String get examTimeLow => 'Time is running out';

  @override
  String examDraftSavedAt(String time) {
    return 'Draft saved $time · not submitted yet';
  }

  @override
  String get examDraftSaveFailed => 'This device could not back up the answers. Keep this page open and submit as soon as possible.';

  @override
  String examAnswerProgress(int answered, int total) {
    return 'Progress $answered / $total';
  }

  @override
  String get liveAnsweredNote => 'Your answer was sent.';

  @override
  String get answerNotAnswered => '(Not answered)';

  @override
  String get examStatusGraded => 'Graded';

  @override
  String examSubmittedCount(int n) {
    return '$n submitted';
  }

  @override
  String examSubmittedOf(int n, int total) {
    return '$n of $total submitted';
  }

  @override
  String get examStatsTitle => 'Exam statistics';

  @override
  String get examExportScores => 'Export scores';

  @override
  String examGradedPapers(int n) {
    return '$n graded';
  }

  @override
  String examInProgressPapers(int n) {
    return '$n in progress';
  }

  @override
  String examNotSubmittedPapers(int n) {
    return '$n not submitted';
  }

  @override
  String get examAverage => 'Average';

  @override
  String get examMedian => 'Median';

  @override
  String get examMax => 'Highest';

  @override
  String get examMin => 'Lowest';

  @override
  String get examStdev => 'Std. dev.';

  @override
  String get examDistribution => 'Score distribution';

  @override
  String get examByItem => 'By item';

  @override
  String get examByStudent => 'By student';

  @override
  String examItemCorrect(int n, String rate) {
    return '$n correct ($rate)';
  }

  @override
  String examItemGraded(int graded, int total) {
    return '$graded of $total graded';
  }

  @override
  String examItemAverage(String score, String rate) {
    return 'Avg $score ($rate)';
  }

  @override
  String get examSeat => 'Seat';

  @override
  String get examStudent => 'Student';

  @override
  String get examStatus => 'Status';

  @override
  String get examAutoScore => 'Auto';

  @override
  String get examManualScore => 'Manual';

  @override
  String get examTotalScore => 'Total';

  @override
  String examTotalScoreValue(String score) {
    return 'Total $score';
  }

  @override
  String get gradingTitle => 'Grading';

  @override
  String get gradingByItem => 'By item';

  @override
  String get gradingByStudent => 'By student';

  @override
  String get gradingPickItem => 'Item';

  @override
  String get gradingPickStudent => 'Student';

  @override
  String get gradingPrev => 'Previous';

  @override
  String get gradingNext => 'Next';

  @override
  String gradingProgress(int graded, int total) {
    return '$graded of $total graded';
  }

  @override
  String get gradingFullMarks => 'Set to full marks';

  @override
  String gradingAuto(String score) {
    return 'Auto-scored $score';
  }

  @override
  String gradingSaveN(int n) {
    return 'Save $n';
  }

  @override
  String gradingSaved(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n grades', one: '1 grade');
    return 'Saved $_temp0';
  }

  @override
  String gradingConflict(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n grades were changed by someone else and have been reloaded; check them and save again',
      one: '1 grade was changed by someone else and has been reloaded; check it and save again',
    );
    return '$_temp0';
  }

  @override
  String gradingSynced(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Synced $n grades from another grader',
      one: 'Synced 1 grade from another grader',
    );
    return '$_temp0';
  }

  @override
  String gradingTheirs(String score) {
    return 'Someone just graded this $score. Your edit is not saved yet.';
  }

  @override
  String get gradingTheirsCleared => 'not graded';

  @override
  String get gradingTheirsUse => 'Use their score';

  @override
  String gradeItemActivity(String duration, int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count changes', one: '1 change');
    return 'About $duration, $_temp0';
  }

  @override
  String gradingTheirsAnnounce(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Another grader changed $n scores you are editing; your edits are kept',
      one: 'Another grader changed 1 score you are editing; your edit is kept',
    );
    return '$_temp0';
  }

  @override
  String get gradingNothing => 'This exam has no open-answer items to grade';

  @override
  String get gradingNoAnswers => 'No answers';

  @override
  String get gradingNoAnswer => 'None chosen';

  @override
  String get gradingNotSettled => 'Grading opens once the exam has ended and been finalized';

  @override
  String get gradingUnsavedTitle => 'Unsaved grades';

  @override
  String get gradingUnsavedMessage => 'Grades you have not saved will be lost.';

  @override
  String get gradingDiscard => 'Discard';

  @override
  String get err_exam_errAutoScored => 'Choice items are scored automatically and cannot be graded by hand';

  @override
  String get err_exam_errNotExam => 'This is not a scored exam';

  @override
  String get err_exam_errStaleRun => 'These answers belong to an earlier, cleared run and cannot be graded';

  @override
  String get v_exam_validation_duplicateResponse => 'The same answer appears twice';

  @override
  String get v_exam_validation_gradesRequired => 'Grade at least one answer';

  @override
  String get v_exam_validation_individualOnly => 'Scored exams are answered individually';

  @override
  String get v_exam_validation_itemNotInExam => 'The item is not part of this exam';

  @override
  String get v_exam_validation_keyRequired => 'Choice items need a key to be scored';

  @override
  String get v_exam_validation_multiScoring => 'Invalid multiple-choice scoring rule';

  @override
  String get v_exam_validation_monitor => 'Invalid proctoring setting';

  @override
  String get v_exam_validation_notAnonymous => 'Scored exams cannot be anonymous';

  @override
  String get v_exam_validation_noOther => 'Exams cannot offer \"Other\"';

  @override
  String get v_exam_validation_pointsRequired => 'Set the points';

  @override
  String get v_exam_validation_responseNotInItem => 'The answer is not for this item';

  @override
  String get v_exam_validation_scoreAbovePoints => 'The score cannot exceed the points';

  @override
  String get v_exam_validation_scoreNumber => 'Enter a number';

  @override
  String get v_exam_validation_scorePrecision => 'At most two decimals';

  @override
  String get v_exam_validation_scoreRange => 'The score must be between 0 and 1000';

  @override
  String get v_exam_validation_tooManyGrades => 'At most 500 grades at once';

  @override
  String get navHome => 'Home';

  @override
  String get navCourses => 'Courses';

  @override
  String get navTimetable => 'Timetable';

  @override
  String get homeTitle => 'Home';

  @override
  String get homeLiveTitle => 'Happening now';

  @override
  String get homeTodayTitle => 'Today\'s classes';

  @override
  String get homeTodayEmpty => 'No classes today';

  @override
  String get homeTodoTitle => 'To do';

  @override
  String get homeAnnTitle => 'Latest announcements';

  @override
  String homeUnreadCount(int n) {
    return '$n unread';
  }

  @override
  String get homeKindAttendance => 'Attendance';

  @override
  String get homeKindQuestion => 'Question';

  @override
  String get homeKindQuick => 'Quick question';

  @override
  String get homeKindSet => 'Question set';

  @override
  String get homeKindExam => 'Exam';

  @override
  String get homeKindPeer => 'Peer review';

  @override
  String get homeCheckedIn => 'Checked in';

  @override
  String get homeAnswered => 'Answered';

  @override
  String get homeInProgress => 'In progress';

  @override
  String get homeNext => 'Next';

  @override
  String homeDueToday(String time) {
    return 'Today $time';
  }

  @override
  String homeDueTomorrow(String time) {
    return 'Tomorrow $time';
  }

  @override
  String homeDueWeekday(String day, String time) {
    return '$day $time';
  }

  @override
  String homeDueDate(String date, String time) {
    return '$date $time';
  }

  @override
  String homeDue(String when) {
    return 'Due $when';
  }

  @override
  String get homeNoDue => 'No due date';

  @override
  String get homeDuePassed => 'Closed';

  @override
  String homeSubmittedOf(int submitted, int roster) {
    return '$submitted / $roster submitted';
  }

  @override
  String get homeToSubmit => 'To submit';

  @override
  String get homeToReview => 'Submissions to review';

  @override
  String get homeRefreshFailed => 'Refresh failed. Showing previous data. Try again later.';

  @override
  String weekdayFull(String day) {
    return '$day';
  }

  @override
  String get timetableTitle => 'Timetable';

  @override
  String get friendsTitle => 'Friends';

  @override
  String get friendsMe => 'Me';

  @override
  String get friendsIntro =>
      'Share your link or show your friend pass. Once a request is accepted, friends can see each other\'s timetable as their privacy settings allow.';

  @override
  String get friendsAdd => 'Add friend';

  @override
  String get friendsIncoming => 'Received';

  @override
  String get friendsOutgoing => 'Sent';

  @override
  String get friendsWaiting => 'Awaiting response';

  @override
  String get friendsAccept => 'Accept';

  @override
  String get friendsDecline => 'Decline';

  @override
  String get friendsList => 'My friends';

  @override
  String get friendsNone => 'No friends yet';

  @override
  String get friendsViewProfile => 'View profile';

  @override
  String get friendsRemove => 'Remove friend';

  @override
  String friendsRemoveConfirm(String name) {
    return 'You will no longer see each other\'s timetable. Remove \"$name\"?';
  }

  @override
  String friendsRequestSent(String name) {
    return 'Friend request sent to $name';
  }

  @override
  String friendsNowFriends(String name) {
    return 'You and $name are now friends';
  }

  @override
  String get friendsTimetableEmpty => 'This friend\'s timetable is empty';

  @override
  String get friendsMyLink => 'My link';

  @override
  String get friendsCopyLink => 'Copy link';

  @override
  String get friendsMyPass => 'My friend pass';

  @override
  String get friendsShowPass => 'Friend pass';

  @override
  String get friendsScan => 'Scan a friend pass';

  @override
  String get friendsScanHint => 'Point the camera at a friend pass';

  @override
  String get friendsScanNoCamera => 'The camera is unavailable. Allow UniCou to use the camera in system settings.';

  @override
  String get friendsScanInvalid => 'This code or link is not a UniCou friend code or profile link. Scan again.';

  @override
  String get friendsNeedUsername => 'Set a username to share your link';

  @override
  String get friendsSetUsername => 'Set username';

  @override
  String get friendsAddByUsername => 'Enter a friend\'s username';

  @override
  String get friendsRequests => 'Friend requests';

  @override
  String get friendsNoRequests => 'No friend requests';

  @override
  String get friendsTimetableHidden => 'This friend\'s timetable is not shared';

  @override
  String friendsPassCountdown(int s) {
    return 'Refreshes in $s s';
  }

  @override
  String get friendsPassPaused => 'The friend pass has stopped refreshing';

  @override
  String get friendsPassRegenerate => 'Generate again';

  @override
  String get friendsPassHelp => 'Ask your friend to scan it in UniCou or with a phone camera';

  @override
  String get profileNotFound => 'User not found';

  @override
  String get profileTimetableHidden => 'This user\'s timetable is not public';

  @override
  String get profileTimetableEmpty => 'This user\'s timetable has no classes';

  @override
  String get profileOnlyInPerson => 'This user accepts friends only by scanning their pass in person';

  @override
  String get profileRequestSent => 'Request sent';

  @override
  String get profileFriends => 'Friends';

  @override
  String get profileLoginToAdd => 'Sign in to add friend';

  @override
  String get profileThisIsYou => 'This is your profile';

  @override
  String get profileEditSettings => 'Edit settings';

  @override
  String get privacyTitle => 'Privacy';

  @override
  String get privacyTimetable => 'Who can see my timetable';

  @override
  String get visibilityPrivate => 'Only me';

  @override
  String get visibilityFriends => 'Friends';

  @override
  String get visibilityPublic => 'Public';

  @override
  String get visibilityHelpPrivate => 'Only you can see your timetable';

  @override
  String get visibilityHelpFriends => 'Accepted friends can see it';

  @override
  String get visibilityHelpPublic => 'Anyone with your link can see it, including visitors who are not signed in';

  @override
  String get privacyRequestsOpen => 'Accept requests by link';

  @override
  String get privacyRequestsOpenOn => 'Anyone with your link can send you a friend request';

  @override
  String get privacyRequestsOpenOff => 'People can add you only by scanning your friend pass in person';

  @override
  String get gradeWhatIf => 'What-if grade';

  @override
  String get gradeWhatIfNote =>
      'Enter scores you might get to see the weighted total. This is only a trial calculation: nothing is sent and your grade does not change. Enter 0 for work you will not submit.';

  @override
  String get gradeWhatIfPending => 'Not graded yet; left empty it does not count';

  @override
  String get gradeWhatIfMissing => 'No score yet, counted as 0';

  @override
  String gradeWhatIfCurrent(String value) {
    return 'Now $value; leave empty to keep it';
  }

  @override
  String get gradeWhatIfInvalid => 'Enter 0 to 100';

  @override
  String get gradeWhatIfTotal => 'Trial result (not your actual grade)';

  @override
  String gradeWhatIfActual(String value) {
    return 'Course grade now: $value';
  }

  @override
  String get dataExportTitle => 'Download my data';

  @override
  String get dataExportHint =>
      'Saves what UniCou holds about you as one JSON file: profile, settings, courses, attendance, grades, answers, and assignment submissions. Anonymous answers, exam questions, answers still in progress, and sign-in data such as passwords are not in it.';

  @override
  String get usernameTitle => 'Username';

  @override
  String get usernameHelper => '3–20 characters: lowercase letters, digits and underscores';

  @override
  String get usernameSaved => 'Username updated';

  @override
  String get usernameLink => 'Your link';

  @override
  String get err_friends_errUserNotFound => 'User not found';

  @override
  String get err_friends_errRequestsClosed => 'This user accepts friends only by scanning their pass in person';

  @override
  String get err_friends_errPassInvalid => 'This friend pass is not valid';

  @override
  String get err_friends_errPassExpired => 'This friend pass has expired. Ask your friend to show it again.';

  @override
  String get err_friends_errTimetableHidden => 'This friend\'s timetable is not shared';

  @override
  String get err_users_errUsernameTaken => 'This username is already in use. Choose another username.';

  @override
  String get err_users_errUsernameReserved => 'This username is not available. Choose another username.';

  @override
  String get err_users_errAlreadyTeacher => 'Your account is already a teacher account';

  @override
  String get err_users_errTeacherApplicationPending =>
      'You already have a teacher request under review. Wait for the result or withdraw it first.';

  @override
  String get v_users_validation_usernameFormat => 'Usernames are 3–20 lowercase letters, digits or underscores';

  @override
  String get v_users_validation_timetableVisibility => 'Choose who can see your timetable';

  @override
  String get v_friends_validation_passFormat => 'The friend pass is not valid';

  @override
  String get v_friends_validation_usernameOrPass => 'Enter a username or scan a friend pass';

  @override
  String get err_friends_errSelf => 'You cannot add yourself';

  @override
  String get err_friends_errAlreadyFriends => 'You are already friends';

  @override
  String get err_friends_errTooMany => 'The limit for friends and requests has been reached. Remove a friend or cancel a request first.';

  @override
  String get err_friends_errNotFriends => 'You are not friends and cannot view this timetable';

  @override
  String get ttPersonalAdd => 'Add a class';

  @override
  String get ttPersonalEdit => 'Edit class';

  @override
  String get ttPersonalTitle => 'Class name';

  @override
  String get ttPersonalWeekday => 'Day';

  @override
  String get ttPersonalFrom => 'From';

  @override
  String get ttPersonalTo => 'To';

  @override
  String get ttPersonalLocation => 'Room (optional)';

  @override
  String get ttPersonalTeacher => 'Teacher (optional)';

  @override
  String get ttPersonalDelete => 'Delete';

  @override
  String ttPersonalDeleteConfirm(String title) {
    return 'Delete \"$title\" from your timetable? You can restore it for 30 days under \"Deleted and edited classes\".';
  }

  @override
  String get v_timetable_validation_titleRequired => 'Enter a class name';

  @override
  String get v_timetable_validation_titleTooLong => 'Class names are at most 100 characters';

  @override
  String get v_timetable_validation_teacherTooLong => 'Teacher names are at most 50 characters';

  @override
  String get v_timetable_validation_periodRange => 'Outside your period table';

  @override
  String get v_timetable_validation_tooMany => 'At most 40 hand-added classes';

  @override
  String get timetableEmptyStaff => 'No meeting times yet. Add them in a course\'s Settings and they will appear here.';

  @override
  String get timetableEmptyStudent => 'Your courses have no meeting times yet';

  @override
  String get timetableTerm => 'Timetable term';

  @override
  String get timetableThisTerm => 'This term';

  @override
  String get timetableEarlierTerms => 'Earlier terms';

  @override
  String timetableNextNotice(String term) {
    return 'Next term\'s timetable ($term)';
  }

  @override
  String get timetableTermEmpty => 'No class times in this term';

  @override
  String get timetableEarlierEmpty => 'No courses in earlier terms';

  @override
  String get timetableDayEmpty => 'No classes on this day';

  @override
  String get meetingsTitle => 'Meeting times';

  @override
  String get meetingsHint =>
      'Set as class periods; times follow this course\'s period table (Taipei time). Students see them in their timetable and on the home page.';

  @override
  String get meetingsEmpty => 'No meeting times';

  @override
  String get meetingsAdd => 'Add a time';

  @override
  String get meetingsSave => 'Save meeting times';

  @override
  String get meetingsSaved => 'Meeting times saved';

  @override
  String get meetingsStale => 'Someone else updated the meeting times. Saving now would overwrite their changes.';

  @override
  String get meetingsStaleReload => 'Load the latest and drop my changes';

  @override
  String get liveListUpdated => 'The list was updated';

  @override
  String get meetingLocation => 'Location (optional)';

  @override
  String get meetingRemove => 'Remove this time';

  @override
  String meetingsMax(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n times', one: '1 time');
    return 'At most $_temp0';
  }

  @override
  String get close => 'Close';

  @override
  String get v_courses_validation_meetingLocationTooLong => 'The location can be at most 50 characters';

  @override
  String get v_courses_validation_meetingWeekday => 'Invalid day';

  @override
  String get v_courses_validation_meetingsOverlap => 'Overlaps another time on the same day';

  @override
  String get v_courses_validation_meetingsTooMany => 'Too many meeting times';

  @override
  String get timetableShowDay => 'Show one day';

  @override
  String get timetableShowWeek => 'Show the week';

  @override
  String get timetableOpenCourse => 'Open course';

  @override
  String get timetableInstructor => 'Instructor';

  @override
  String get courseInstructor => 'Instructor';

  @override
  String periodNth(String label) {
    return 'Period $label';
  }

  @override
  String periodRangeNth(String from, String to) {
    return 'Periods $from–$to';
  }

  @override
  String get periodSourceCourse => 'This course\'s own';

  @override
  String get periodSourceUser => 'Your own';

  @override
  String get periodSourceSchool => 'School default';

  @override
  String get periodSourceBuiltin => 'Built-in';

  @override
  String get periodsTitle => 'Class periods';

  @override
  String periodsSource(String source) {
    return 'Source: $source';
  }

  @override
  String periodsSummary(int n, String from, String to) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n periods', one: '1 period');
    return '$_temp0, $from–$to';
  }

  @override
  String periodEditorHint(int n) {
    return 'Labels can be numbers or letters (e.g. 1–10, A–D), at most $n characters. Times are Taipei time (UTC+8); periods go in order and may not overlap (adjacent periods are allowed).';
  }

  @override
  String get periodLabel => 'Label';

  @override
  String get periodStart => 'Start';

  @override
  String get periodEnd => 'End';

  @override
  String get periodAdd => 'Add a period';

  @override
  String get periodRemove => 'Remove this period';

  @override
  String periodsMax(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n periods', one: '1 period');
    return 'At most $_temp0';
  }

  @override
  String get periodsFromMine => 'Copy my own table';

  @override
  String get periodsFromSchool => 'Copy the school default';

  @override
  String get periodsSaved => 'Period table saved';

  @override
  String get coursePeriodsHint => 'Meeting times are stored as periods; after changing the table every meeting shows the new period times.';

  @override
  String get coursePeriodsCustomize => 'Customize course periods';

  @override
  String get coursePeriodsEditTitle => 'This course\'s periods';

  @override
  String get coursePeriodsReset => 'Use the school default';

  @override
  String get coursePeriodsResetConfirm => 'This course will use the school default table; meeting times follow its period times.';

  @override
  String get coursePeriodsResetRefused =>
      'The school default has fewer periods than this course\'s meeting times use. Adjust the meeting times first, then switch back.';

  @override
  String get coursePeriodsFitTitle => 'Some meeting times fall outside the new table';

  @override
  String coursePeriodsFitBody(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n periods', one: '1 period');
    return 'The new table has only $_temp0. Saving also adjusts these meeting times:';
  }

  @override
  String coursePeriodsFitRemove(String meeting) {
    return '$meeting: removed';
  }

  @override
  String coursePeriodsFitTrim(String meeting, String to) {
    return '$meeting: ends at $to';
  }

  @override
  String get coursePeriodsFitHint => 'To adjust them yourself, cancel and edit the meeting times first.';

  @override
  String get coursePeriodsFitSave => 'Adjust and save';

  @override
  String get myPeriodsTitle => 'My class periods';

  @override
  String get myPeriodsNote =>
      'Only changes the rows of your own timetable, never a course\'s times; you can also copy it into a course\'s period table.';

  @override
  String get myPeriodsCustomize => 'Customize';

  @override
  String get myPeriodsReset => 'Use the school default';

  @override
  String get myPeriodsResetConfirm => 'Your timetable will use the school default table.';

  @override
  String get meetingFrom => 'First period';

  @override
  String get meetingTo => 'Last period';

  @override
  String meetingSummary(String day, String periods, String times) {
    return '$day $periods ($times)';
  }

  @override
  String get timetableCourseOwnTimes => 'This course uses its own period times, different from your table.';

  @override
  String get v_periods_validation_required => 'Add at least one period';

  @override
  String get v_periods_validation_tooMany => 'Too many periods';

  @override
  String get v_periods_validation_labelRequired => 'Enter a label';

  @override
  String get v_periods_validation_labelTooLong => 'The label is too long. Shorten it.';

  @override
  String get v_periods_validation_labelDuplicate => 'Duplicate label';

  @override
  String get v_periods_validation_timeFormat => 'Times are written HH:MM';

  @override
  String get v_periods_validation_endBeforeStart => 'The end must be after the start';

  @override
  String get v_periods_validation_overlap => 'Overlaps the previous period or is out of order';

  @override
  String get v_courses_validation_meetingPeriodRange => 'The period is outside this course\'s table';

  @override
  String get v_courses_validation_meetingPeriodOrder => 'The last period cannot be before the first';

  @override
  String get v_courses_validation_periodsMeetingOutOfRange => 'Some meeting times fall outside the new table; adjust them first';

  @override
  String get homeGreetingMorning => 'Good morning';

  @override
  String get homeGreetingAfternoon => 'Good afternoon';

  @override
  String get homeGreetingEvening => 'Good evening';

  @override
  String homeGreetingNamed(String greeting, String name) {
    return '$greeting, $name';
  }

  @override
  String homeDate(int month, int day, String weekday) {
    return '$weekday $month/$day';
  }

  @override
  String homeSummaryLive(int n) {
    return '$n happening now';
  }

  @override
  String homeSummaryClasses(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n classes', one: '1 class');
    return '$_temp0';
  }

  @override
  String homeSummaryTodo(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n to-dos', one: '1 to-do');
    return '$_temp0';
  }

  @override
  String homeSummaryUnread(int n) {
    return '$n unread';
  }

  @override
  String get homeActionCheckIn => 'Check in';

  @override
  String get homeActionAnswer => 'Answer';

  @override
  String get homeActionView => 'View';

  @override
  String get homeActionConsole => 'Open answer screen';

  @override
  String homeTimeLeft(String time) {
    return '$time left';
  }

  @override
  String get homeOpenNoTimer => 'Open';

  @override
  String homeClassStartsInBig(int n) {
    return 'in $n min';
  }

  @override
  String get homeHeadline => 'Today';

  @override
  String homeClassEndsIn(int n) {
    return '$n min left';
  }

  @override
  String get homeClassFinished => 'Finished';

  @override
  String get homeOpenTimetable => 'Open timetable';

  @override
  String get homeAllClearTitle => 'Nothing pending';

  @override
  String get homeRelJustNow => 'Just now';

  @override
  String homeRelMinutes(int n) {
    return '$n min ago';
  }

  @override
  String homeRelHours(int n) {
    return '$n h ago';
  }

  @override
  String get homeRelYesterday => 'Yesterday';

  @override
  String homeRelDays(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n days ago', one: '1 day ago');
    return '$_temp0';
  }

  @override
  String get homeMarkAllRead => 'Mark all read';

  @override
  String homeSectionCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n items', one: '1 item');
    return '$_temp0';
  }

  @override
  String get attShowOnHome => 'Show on students\' Home page';

  @override
  String get attShowOnHomeHint => 'When off, students only see this attendance after opening the course';

  @override
  String get v_attendance_validation_revRequired => 'Missing version; refresh and try again';

  @override
  String get err_courses_errArchived => 'This course is archived and is read-only';

  @override
  String get err_courses_errOwnerDeleted => 'The primary teacher deleted their account. A platform admin has to assign a new teacher first';

  @override
  String get err_courses_errOwnerActive => 'This course still has its primary teacher';

  @override
  String get archivedCoursesTitle => 'Archived courses';

  @override
  String get archivedCoursesEmpty => 'No archived courses';

  @override
  String courseArchivedOn(String date) {
    return 'Archived $date';
  }

  @override
  String get courseArchive => 'Archive course';

  @override
  String get courseArchiveHint =>
      'An archived course moves to Archived courses and becomes read-only; records stay viewable and you can restore it any time.';

  @override
  String get courseArchiveOwnerOnly => 'Only the primary teacher can archive the course';

  @override
  String courseArchiveConfirmTitle(String title) {
    return 'Archive \"$title\"?';
  }

  @override
  String get courseArchiveConfirm =>
      'The course moves to Archived courses and becomes read-only: no new attendance, questions, assignments or announcements, and students cannot join with the code. Existing records stay viewable and exportable, and you can restore it any time.';

  @override
  String get courseLeave => 'Leave course';

  @override
  String courseLeaveConfirmTitle(String title) {
    return 'Leave \"$title\"?';
  }

  @override
  String get courseLeaveConfirm =>
      'The course is removed from your course list. Your answers and attendance stay in the course, and you can rejoin with the join code.';

  @override
  String get courseLeft => 'You left the course';

  @override
  String get courseArchived => 'Course archived';

  @override
  String get courseUnarchive => 'Restore';

  @override
  String get courseUnarchiveHint => 'This course is archived and read-only. Restore it to use it normally again.';

  @override
  String courseUnarchiveConfirmTitle(String title) {
    return 'Restore \"$title\"?';
  }

  @override
  String get courseUnarchiveConfirm => 'The course returns to My courses and you can take attendance, ask questions and add content again.';

  @override
  String get courseUnarchived => 'Course restored';

  @override
  String get courseArchivedBanner => 'This course is archived and is view-only';

  @override
  String get schoolTitle => 'School';

  @override
  String get schoolNote =>
      'Your school sets the periods of your own timetable (unless you customize them); a teacher\'s courses use the period table of the teacher\'s school. Optional.';

  @override
  String get schoolNone => 'Not selected';

  @override
  String get schoolSaved => 'School updated';

  @override
  String get schoolPickerTitle => 'Choose a school';

  @override
  String get schoolPickerNone => 'No school';

  @override
  String get schoolSearch => 'Search schools';

  @override
  String get schoolsEmpty => 'No schools available yet';

  @override
  String get orDivider => 'or';

  @override
  String get appleSignIn => 'Sign in with Apple';

  @override
  String schoolAccountSignIn(String school) {
    return 'Sign in with $school';
  }

  @override
  String get googleSignIn => 'Sign in with Google';

  @override
  String get googleUnavailable => 'Google sign-in could not load. Use another way to sign in.';

  @override
  String get err_auth_errGoogleNotConfigured => 'Google sign-in is unavailable right now. Use your CycleUni account instead';

  @override
  String get err_auth_errGoogleTokenInvalid => 'Google sign-in could not be verified. Please try again';

  @override
  String get err_auth_errGoogleEmailUnverified =>
      'This Google account\'s email address is not verified. Verify it first or use another sign-in method.';

  @override
  String get err_auth_errEmailNotVerified =>
      'Open the confirmation message from CycleUni to verify your email address, or reset your password to complete verification.';

  @override
  String get err_auth_errSignInCodeInvalid => 'That sign-in has expired. Please sign in again';

  @override
  String get err_auth_errGoogleAccountMismatch => 'The account with this email is linked to a different Google account';

  @override
  String get err_auth_errGoogleNoAccount => 'No account uses this Google email address';

  @override
  String get err_auth_errNoPassword =>
      'This account has no password. Use another sign-in method or set a password through \"Forgot password\".';

  @override
  String get reauthTitle => 'Confirm your identity';

  @override
  String get reauthIntro => 'This action needs you to confirm your identity again. Once verified, it will continue.';

  @override
  String get accountWindowBlocked => 'Your browser blocked the sign-in window. Allow pop-ups for this site and try again.';

  @override
  String get accountWindowDone => 'You can close this window now.';

  @override
  String get reauthConfirm => 'Verify';

  @override
  String get reauthNoMethod => 'None of this account\'s sign-in methods can be used on this device. Sign out and sign in again.';

  @override
  String get err_auth_errReauthWrongAccount =>
      'That is not the account you are signed in with; use a sign-in method linked to this account';

  @override
  String get registerLink => 'Create a CycleUni account';

  @override
  String get linkOpenFailed => 'Could not open the page. Check your connection and try again.';

  @override
  String get accountSignInTitle => 'Sign in with CycleUni';

  @override
  String get accountCenterTitle => 'CycleUni account';

  @override
  String get accountCenterIntro => 'Your password, email, sign-in methods and devices are managed in the CycleUni account center.';

  @override
  String get accountCenterManage => 'Open the account center';

  @override
  String get accountCenterDeleteHint =>
      'Delete it in the CycleUni account center; your personal data is removed from every service. Courses you teach as primary teacher are archived.';

  @override
  String get usernameFirstHint => 'You can set it here only once.';

  @override
  String get profileNamesInAccountCenter => 'Change your name and username in the CycleUni account center.';

  @override
  String get profileNameInAccountCenter => 'Change your name in the CycleUni account center.';

  @override
  String get err_auth_errManagedByAccountCenter => 'Do this in the CycleUni account center';

  @override
  String get pulseButton => '30s understanding check';

  @override
  String pulseCollecting(int n) {
    return '$n answered';
  }

  @override
  String get pulseEndNow => 'End now';

  @override
  String get pulseStudentTitle => 'Anonymous teacher check-in';

  @override
  String get pulseAxisUnderstanding => 'Following';

  @override
  String get pulseAxisPace => 'Pace';

  @override
  String get pulseAxisVolume => 'Volume';

  @override
  String get pulseClear => 'Understood';

  @override
  String get pulsePartly => 'Partly understood';

  @override
  String get pulseLost => 'Not understood';

  @override
  String get pulseSlow => 'Too slow';

  @override
  String get pulseOk => 'Just right';

  @override
  String get pulseFast => 'Too fast';

  @override
  String get pulseQuiet => 'Too quiet';

  @override
  String get pulseLoud => 'Too loud';

  @override
  String get pulseSent => 'Submitted';

  @override
  String pulseAlertReteach(int percent) {
    return '$percent% are lost: explain it another way';
  }

  @override
  String pulseAlertSlowDown(int percent) {
    return '$percent% say too fast: slow down';
  }

  @override
  String pulseAlertSpeedUp(int percent) {
    return '$percent% say too slow: you can speed up';
  }

  @override
  String pulseAlertLouder(int percent) {
    return '$percent% can barely hear: speak up';
  }

  @override
  String pulseAlertQuieter(int percent) {
    return '$percent% say too loud: turn it down';
  }

  @override
  String get pulseAllFine => 'The class is keeping up';

  @override
  String pulseTooFew(int n) {
    return 'Only $n answered: too few to show shares';
  }

  @override
  String pulseResultCount(int n) {
    return 'Last quick feedback · $n answered';
  }

  @override
  String pulseTrend(String values) {
    return 'Lost: $values';
  }

  @override
  String get pulseHide => 'Hide';

  @override
  String get err_feedback_errPulseOver => 'This quick feedback has ended';

  @override
  String decisionThresholds(String version) {
    return 'Thresholds $version';
  }

  @override
  String get decisionAsk => 'End responses and view recommendation';

  @override
  String get decisionAskClosed => 'View recommendation';

  @override
  String get decisionRecAdvance => 'Show the answer and move on';

  @override
  String get decisionRecDiscuss => 'Let them discuss, then vote again';

  @override
  String get decisionRecReteach => 'Explain it again, then check';

  @override
  String get decisionRecNone => 'Too few answers to advise';

  @override
  String decisionWhyAdvance(int p) {
    return '$p% got it, above 70%.';
  }

  @override
  String decisionWhyDiscuss(int p) {
    return '$p% got it: between 35% and 70%, discussion helps most.';
  }

  @override
  String decisionWhyReteach(int p) {
    return 'Only $p% got it, under 35%: they can hardly teach each other.';
  }

  @override
  String decisionWhyFew(int answered, int joined) {
    return 'Only $answered of $joined answered: check the network and who is taking part.';
  }

  @override
  String decisionClarify(String option) {
    return 'Before moving on, clear up $option.';
  }

  @override
  String decisionNumbers(int answered, int joined, int p) {
    return '$answered of $joined answered · $p% did not';
  }

  @override
  String decisionDistractor(String option, int p) {
    return 'Most picked wrong: $option ($p%)';
  }

  @override
  String get decisionLowParticipation => 'Participation is low. Interpret the results with caution';

  @override
  String get decisionConfidenceHigh => 'Confidence: high';

  @override
  String get decisionConfidenceMedium => 'Confidence: medium';

  @override
  String get decisionConfidenceLow => 'Low confidence: small sample';

  @override
  String decisionSureWrong(int n) {
    return '$n answered with high confidence but were incorrect';
  }

  @override
  String get decisionDiscuss => 'Discuss for 90 seconds, then answer again';

  @override
  String get decisionVerify => 'After re-teaching, open the check question';

  @override
  String get decisionAdvance => 'Show the answer';

  @override
  String get decisionIgnore => 'End without following the recommendation';

  @override
  String get decisionNoVerify => 'No check question linked yet (link one below)';

  @override
  String get decisionNoDiscuss => 'The question has ended or already had its second vote';

  @override
  String decisionDoneAccepted(String action) {
    return 'Recommendation followed: $action';
  }

  @override
  String decisionDoneChanged(String action) {
    return 'Selected instead: $action';
  }

  @override
  String get decisionDoneIgnored => 'Advice ignored';

  @override
  String get decisionWhyNot => 'Why not the advice? (optional)';

  @override
  String get decisionReasonThreshold => 'Wrong bar for this question';

  @override
  String get decisionReasonNoTime => 'No time';

  @override
  String get decisionReasonUnderstood => 'Students already understand';

  @override
  String get decisionReasonExplain => 'Needs explaining first';

  @override
  String get decisionReasonBadQuestion => 'The question is flawed';

  @override
  String get decisionReasonOther => 'Other';

  @override
  String get decisionRepairPending => 'Check question: the result shows once it ends';

  @override
  String get decisionRepaired => 'Improved';

  @override
  String get decisionNotRepaired => 'Not improved yet: teach it again if you wish';

  @override
  String get decisionRepairFew => 'Too few answers to tell';

  @override
  String decisionRepairRate(int p) {
    return '$p% right';
  }

  @override
  String decisionRepairCluster(int p) {
    return '$p% still hold the same idea';
  }

  @override
  String get decisionRepairNoCluster => 'No matching misconception label: judged on the share right';

  @override
  String get decisionProjectorConfirming => 'Your teacher is checking';

  @override
  String get decisionProjectorAnswering => 'Answering';

  @override
  String get decisionStudentHeld => 'Answers are closed; awaiting teacher confirmation';

  @override
  String get decisionSuggested => 'Suggested check questions';

  @override
  String get decisionSharedIdea => 'Same misconception label';

  @override
  String get decisionSharedTag => 'Same question tag';

  @override
  String get decisionSameFolder => 'Same folder';

  @override
  String get err_live_errHeld => 'The teacher has closed responses';

  @override
  String get err_learning_errNoCard => 'No suggestion card is available to act on. Refresh and try again.';

  @override
  String get v_learning_validation_overrideReason => 'Invalid reason';

  @override
  String get feedbackTitle => 'Class feedback';

  @override
  String get feedbackOk => 'Got it';

  @override
  String get feedbackLost => 'Not clear';

  @override
  String get feedbackFast => 'Too fast';

  @override
  String get feedbackSlow => 'Too slow';

  @override
  String get feedbackReset => 'Clear and restart';

  @override
  String get feedbackTurnOff => 'Turn off feedback';

  @override
  String feedbackResponders(int n) {
    return '$n responded';
  }

  @override
  String feedbackShare(int n, int pct) {
    return '$n · $pct%';
  }

  @override
  String get err_feedback_errClosed => 'Class feedback is off';

  @override
  String get v_feedback_validation_open => 'Invalid switch value';

  @override
  String get v_feedback_validation_choice => 'Unknown feedback choice';

  @override
  String get gradeTab => 'Course grade';

  @override
  String get gradeSettings => 'Weights';

  @override
  String get gradeCompAttendance => 'Attendance';

  @override
  String get gradeCompExam => 'Exams';

  @override
  String get gradeCompHomework => 'Homework';

  @override
  String get gradeCompPeer => 'Peer review';

  @override
  String gradeWeightTotal(int n) {
    return 'Total $n%';
  }

  @override
  String get gradeLeaveExcluded => 'Not counted';

  @override
  String get gradeVisibleToStudents => 'Visible to students';

  @override
  String get gradeEmpty => 'Nothing to grade yet';

  @override
  String get gradeSchemeSaved => 'Weights saved';

  @override
  String get exportKindWeightedGrades => 'Course grade';

  @override
  String get err_grades_errHidden => 'Course grades are not yet available to view';

  @override
  String get v_grades_validation_weightRange => 'Weights must be whole numbers from 0 to 100';

  @override
  String get v_grades_validation_weightsTotal => 'Weights must add up to 100%';

  @override
  String get v_grades_validation_creditRange => 'Credit must be from 0 to 100';

  @override
  String get aboutUniCou => 'About UniCou';

  @override
  String get privacyPolicy => 'Privacy Policy';

  @override
  String get termsOfService => 'Terms of Service';

  @override
  String get err_auth_errTermsRequired => 'Please accept the latest Terms of Service and Privacy Policy first';

  @override
  String get err_auth_errTermsOutdated => 'The terms have been updated. Review and accept the latest terms to continue.';

  @override
  String get consentTitle => 'Our terms have changed';

  @override
  String get consentBody => 'We updated our Terms of Service and Privacy Policy. Please read them below; agree to keep using the app.';

  @override
  String get consentAccept => 'Agree and continue';

  @override
  String get legalNoticePrefix => 'By signing in, you agree to our ';

  @override
  String get legalNoticeAnd => ' and ';

  @override
  String get legalNoticeSuffix => '.';

  @override
  String get rebindTitle => 'Switch the linked account?';

  @override
  String get rebindGoogleBody =>
      'The account with this email is linked to a different Google account. Link the Google account you just used instead?';

  @override
  String get rebindAppleBody => 'The account with this email is linked to a different Apple ID. Link the Apple ID you just used instead?';

  @override
  String get rebindVerifyIntro =>
      'To verify account ownership, authenticate using a current sign-in method. The link will then be switched and you will be signed in.';

  @override
  String get rebindNoMethod =>
      'None of this account\'s current sign-in methods can be used on this device, so the link cannot be switched here.';

  @override
  String get rebindContinue => 'Switch';

  @override
  String get err_auth_errRebindTokenInvalid => 'The switch confirmation expired; sign in again';

  @override
  String get err_auth_errSchoolAccountMismatch =>
      'The account with this email is linked to another account at this school. Contact your school admin';

  @override
  String get err_auth_errSchoolEmailTaken => 'This email already has a UniCou account. Sign in using your existing sign-in method.';

  @override
  String get err_auth_errSchoolSsoUnavailable => 'School sign-in is not available at this school';

  @override
  String get err_auth_errSchoolSsoFailed => 'School sign-in did not finish. Please try again';

  @override
  String get err_auth_errSchoolSsoNoEmail => 'Your school did not share your email, so you cannot sign in. Contact your school admin';

  @override
  String get err_auth_errSchoolHandoffInvalid => 'Sign-in timed out. Sign in with your school account again';

  @override
  String get err_admin_errSsoDiscoveryFailed => 'Unable to read the OpenID configuration at this URL. Check the URL and try again.';

  @override
  String get err_admin_errRosterInvalid => 'The enrollment file format is invalid. Correct it and upload it again.';

  @override
  String get err_admin_errRosterSourceFailed => 'Unable to connect to the school\'s enrollment service. Try again later.';

  @override
  String get qaTitle => 'Q&A';

  @override
  String qaQuestions(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0';
  }

  @override
  String get qaTurnOff => 'Close Q&A wall';

  @override
  String get qaClear => 'Clear the wall';

  @override
  String get qaClearConfirm => 'Every question and upvote will be deleted. This cannot be undone.';

  @override
  String get qaSortTop => 'Top';

  @override
  String get qaSortNewest => 'Newest';

  @override
  String get qaAskHint => 'Enter your question';

  @override
  String get qaAnonymousNote => 'Anonymous: the teacher and classmates cannot see who asked';

  @override
  String get qaSend => 'Send';

  @override
  String get qaEmpty => 'No questions yet';

  @override
  String get qaClosedNote => 'The Q&A wall is closed: no new questions or upvotes for now';

  @override
  String get qaAnswered => 'Answered';

  @override
  String get qaPinned => 'Pinned';

  @override
  String get qaHidden => 'Hidden';

  @override
  String get qaMarkAnswered => 'Mark answered';

  @override
  String get qaUnmarkAnswered => 'Mark unanswered';

  @override
  String get qaPin => 'Pin';

  @override
  String get qaUnpin => 'Unpin';

  @override
  String get qaHide => 'Hide';

  @override
  String get qaUnhide => 'Unhide';

  @override
  String get qaWithdraw => 'Withdraw question';

  @override
  String get qaMine => 'Yours';

  @override
  String qaUpvote(int n) {
    return 'Upvote ($n)';
  }

  @override
  String get wordCloud => 'Word cloud';

  @override
  String get wordCloudCards => 'Answer cards';

  @override
  String get err_qa_errClosed => 'The Q&A wall is closed';

  @override
  String get err_qa_errFull => 'The question limit has been reached';

  @override
  String get err_qa_errTooFast => 'You are asking too often. Please wait a moment';

  @override
  String get err_qa_errOwnQuestion => 'You cannot upvote your own question';

  @override
  String get err_qa_errNotFound => 'This question no longer exists. Refresh the page.';

  @override
  String get v_qa_validation_open => 'Invalid switch value';

  @override
  String get v_qa_validation_text => 'Enter a question';

  @override
  String get v_qa_validation_textTooLong => 'A question is at most 200 characters';

  @override
  String get v_qa_validation_up => 'Invalid upvote value';

  @override
  String get v_qa_validation_flag => 'Choose a status to change';

  @override
  String get hubAlerts => 'Learning alerts';

  @override
  String get alertsTitle => 'Learning alerts';

  @override
  String get alertsSettings => 'Alert settings';

  @override
  String get alertStatusOpen => 'To follow up';

  @override
  String get alertStatusCared => 'Contacted';

  @override
  String get alertStatusResolved => 'Resolved';

  @override
  String get alertsFilterAll => 'All';

  @override
  String get alertsShowCleared => 'Show improved';

  @override
  String get alertsCleared => 'Improved';

  @override
  String get alertsEmpty => 'No students need attention right now';

  @override
  String get alertsPrivacyNote => 'Learning alerts are visible only to teachers and TAs. Students are not notified.';

  @override
  String get alertsDisabled => 'Learning alerts are off for this course.';

  @override
  String get alertRuleConsecutiveAbsence => 'Consecutive absences';

  @override
  String get alertRuleAbsenceRate => 'High absence rate';

  @override
  String get alertRuleAnswerRate => 'Low answer rate';

  @override
  String get alertRuleGrade => 'Low course grade';

  @override
  String get alertRuleOverdueHomework => 'Overdue homework';

  @override
  String alertValueConsecutive(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n times', one: '1 time');
    return 'Absent $_temp0 in a row';
  }

  @override
  String alertValueAbsenceRate(String value, String threshold) {
    return 'Absence rate $value% (threshold $threshold%)';
  }

  @override
  String alertValueAnswerRate(String value, String threshold) {
    return 'Recent answer rate $value% (threshold $threshold%)';
  }

  @override
  String alertValueGrade(String value, String threshold) {
    return 'Course grade $value (threshold $threshold)';
  }

  @override
  String alertValueOverdue(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n overdue assignments', one: '1 overdue assignment');
    return '$_temp0';
  }

  @override
  String alertTriggeredOn(String date) {
    return 'Flagged $date';
  }

  @override
  String alertHandledBy(String name, String date) {
    return 'Marked by $name on $date';
  }

  @override
  String get alertHandle => 'Follow up';

  @override
  String get alertNote => 'Note';

  @override
  String get alertNoteHint => 'e.g. talked after class';

  @override
  String get alertSaved => 'Alert updated';

  @override
  String get alertCareSend => 'Send a care message';

  @override
  String get alertCareSent => 'Care message sent';

  @override
  String alertCareSentOn(String date) {
    return 'Care message sent $date';
  }

  @override
  String get alertCareHint =>
      'The student will receive a push notification containing only your message. It will not mention the learning alert.';

  @override
  String get alertCareMessage => 'Message';

  @override
  String get alertCareDefault => 'How has your coursework been going? Please contact me if you need assistance with the course.';

  @override
  String get alertCareSendAction => 'Send';

  @override
  String get alertSettingsEnabled => 'Enable learning alerts';

  @override
  String get alertSettingsDaily => 'Checked every morning at 7; new alerts are pushed to the teacher and TAs.';

  @override
  String get alertFieldConsecutiveCount => 'Absences in a row';

  @override
  String get alertFieldAbsencePercent => 'Absence rate above';

  @override
  String get alertFieldMinSheets => 'After at least (roll calls)';

  @override
  String get alertFieldRecent => 'Last questions';

  @override
  String get alertFieldAnswerPercent => 'Answer rate below';

  @override
  String get alertFieldGradeBelow => 'Course grade below';

  @override
  String get alertFieldOverdueCount => 'Overdue assignments';

  @override
  String get alertDepartment => 'Department (for school statistics)';

  @override
  String get alertSettingsSaved => 'Alert settings saved';

  @override
  String get err_alerts_errCareAlreadySent => 'A care message was already sent for this alert';

  @override
  String get err_alerts_errNoDevice => 'The student cannot receive notifications right now; please reach out another way';

  @override
  String get v_alerts_validation_thresholdRange => 'A threshold is out of range';

  @override
  String get v_alerts_validation_departmentTooLong => 'Department names are at most 60 characters';

  @override
  String get v_alerts_validation_noteTooLong => 'Notes are at most 1000 characters';

  @override
  String get v_alerts_validation_messageLength => 'Messages must be 1 to 200 characters';

  @override
  String get tabDiscussions => 'Discussion';

  @override
  String get discTopics => 'Discussions';

  @override
  String get discMessagesStudent => 'Message teacher';

  @override
  String get discMessagesStaff => 'Student messages';

  @override
  String get discNew => 'New topic';

  @override
  String get discEdit => 'Edit topic';

  @override
  String get discDelete => 'Delete topic';

  @override
  String get discDeleteConfirm => 'The whole class will lose this topic and every reply. Delete it?';

  @override
  String get discDeleted => 'Topic deleted';

  @override
  String get discEmpty => 'No discussion topics yet';

  @override
  String discReplyCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n replies', one: '1 reply');
    return '$_temp0';
  }

  @override
  String get discClosed => 'Replies closed';

  @override
  String get discCloseReplies => 'Close replies';

  @override
  String get discOpenReplies => 'Open replies';

  @override
  String get discFieldTitle => 'Title';

  @override
  String get discFieldBody => 'Description (optional)';

  @override
  String get discCreate => 'Create';

  @override
  String get discReplyHint => 'Write a reply…';

  @override
  String get discSend => 'Send';

  @override
  String get discNoReplies => 'No replies yet';

  @override
  String get discDeleteReply => 'Delete reply';

  @override
  String get discDeleteReplyConfirm => 'Delete this reply?';

  @override
  String get discClosedHint => 'Replies to this topic are closed';

  @override
  String get discTeacher => 'Teacher';

  @override
  String get discRepliesHeading => 'Replies';

  @override
  String get msgOpenSwitch => 'Let students message you';

  @override
  String get msgOpenHint => 'Students can then message the teacher and TAs. Messages are visible only to the student, teacher, and TAs.';

  @override
  String get msgClosedTitle => 'Messages are off';

  @override
  String get msgClosedBody => 'You can write once your teacher turns messages on';

  @override
  String get msgEmptyStudent => 'Ask the teacher here. Messages are visible only to the teacher and TAs.';

  @override
  String get msgEmptyStaff => 'No messages from students yet';

  @override
  String get msgEmptyWithStudent => 'No messages yet';

  @override
  String get msgAwaiting => 'Awaiting reply';

  @override
  String get msgHint => 'Write a message…';

  @override
  String get err_discuss_errClosed => 'Replies to this topic are closed';

  @override
  String get err_discuss_errMessagesClosed => 'Your teacher has not turned messages on';

  @override
  String get v_discuss_validation_titleRequired => 'Enter a title';

  @override
  String get v_discuss_validation_titleTooLong => 'Titles are at most 100 characters';

  @override
  String get v_discuss_validation_bodyTooLong => 'Descriptions are at most 5000 characters';

  @override
  String get v_discuss_validation_replyRequired => 'Enter some text';

  @override
  String get v_discuss_validation_replyTooLong => 'At most 2000 characters';

  @override
  String get actAllowOther => 'Offer \"Other\"';

  @override
  String get actAllowOtherHint =>
      'Students may pick \"Other\" and write their own answer (up to 200 characters); \"Other\" is never correct';

  @override
  String get actAllowOtherExam => 'Exams cannot offer \"Other\" (a free answer cannot be scored)';

  @override
  String get liveOtherOption => 'Other';

  @override
  String liveOtherWithText(String text) {
    return 'Other: $text';
  }

  @override
  String get liveOtherHint => 'Enter your answer (up to 200 characters)';

  @override
  String liveOtherAnswers(int n) {
    return '\"Other\" answers ($n)';
  }

  @override
  String get liveExamResultsLater => 'Results are shown after the exam ends';

  @override
  String examOtherEmpty(int n) {
    return 'Question $n: \"Other\" is selected but no answer has been entered. Enter an answer or select another option before submitting.';
  }

  @override
  String get qimpTitle => 'Import questions';

  @override
  String get qimpIntro =>
      'One question per row. Columns: type (single, multi, text), prompt, option1, option2… (or Option A, Option B…, A, B…), correct, allow_other (yes / no), chapter, tags (comma-separated), and optionally misconception1, misconception2… (for the option with the same number; only teachers see them). Give the correct answer as option numbers (1, 2…), letters (A, B…) or the option text; separate several with commas. When the options themselves are numbers, use letters so they are not mistaken for positions.';

  @override
  String qimpLimits(int max) {
    return 'Up to $max questions and 1 MB per file; save CSV files as UTF-8. Missing chapters are created.';
  }

  @override
  String get qimpFormats =>
      'Excel turns entries like 1/2 or 3-4 into dates, 50% into 0.5 and fractions into decimals, and the import reads the converted value. The template\'s columns are already formatted as text; in your own file, format the columns as Text before typing, or use CSV.';

  @override
  String get qimpTemplateXlsx => 'Download Excel template';

  @override
  String get qimpTemplateCsv => 'Download CSV template';

  @override
  String get qimpPick => 'Choose .xlsx, .csv or QTI';

  @override
  String get qimpParsing => 'Checking the file…';

  @override
  String qimpTotal(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0';
  }

  @override
  String qimpValid(int n) {
    return '$n ready to import';
  }

  @override
  String qimpErrors(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n rows', one: '1 row');
    return '$_temp0 with errors';
  }

  @override
  String qimpNewFolders(String names) {
    return 'New chapters: $names';
  }

  @override
  String get qimpFixErrors => 'Fix the rows with errors in the file and choose it again; nothing is imported while any row has an error.';

  @override
  String qimpRow(int n) {
    return 'Row $n';
  }

  @override
  String qimpKey(String answers) {
    return 'Correct: $answers';
  }

  @override
  String qimpParenthetical(String text) {
    return ' ($text)';
  }

  @override
  String qimpFieldError(String field, String message) {
    return '$field: $message';
  }

  @override
  String get listSeparator => ', ';

  @override
  String quoted(String text) {
    return '“$text”';
  }

  @override
  String get rosterSampleRow => 'B11200001,Alex Chen,alex@example.edu,Group 1';

  @override
  String get rosterSamplePasted => 'B11200001\tAlex Chen\tGroup 01';

  @override
  String get qimpSaveAs => 'Import as';

  @override
  String get qimpStatusReady => 'Ready to open';

  @override
  String get qimpStatusDraft => 'Draft';

  @override
  String qimpConfirm(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return 'Import $_temp0';
  }

  @override
  String qimpDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0 imported';
  }

  @override
  String qimpDoneFolders(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n chapters', one: '1 chapter');
    return '$_temp0 created';
  }

  @override
  String get qimpBack => 'Back to the question bank';

  @override
  String get qimpFieldType => 'Type';

  @override
  String get qimpFieldPrompt => 'Prompt';

  @override
  String get qimpFieldOptions => 'Options';

  @override
  String get qimpFieldCorrect => 'Correct answer';

  @override
  String get qimpFieldOther => 'Allow other';

  @override
  String get qimpFieldFolder => 'Chapter';

  @override
  String get qimpFieldTags => 'Tags';

  @override
  String get qimpFieldFile => 'File';

  @override
  String get qimpWmHint =>
      'Moving from Wisdom Master: choose the exported .zip, or the .xml (QTI) inside it. The CSV cannot be imported on its own.';

  @override
  String get qimpZuvioHint =>
      'Moving from Zuvio: on each question choose More → Download data, then select all the files here at once (up to 200, 1 MB each and 20 MB together). Only the questions are imported, never the students\' answers. Only single choice, multiple choice and open-answer questions can be imported.';

  @override
  String qimpFilesPicked(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n files', one: '1 file');
    return '$_temp0 selected';
  }

  @override
  String get qimpBundleSetTitle => 'Imported questions';

  @override
  String qimpSourceRow(String file, int row) {
    return '$file, row $row';
  }

  @override
  String get qimpMixedFiles => 'When selecting several files, use only .xlsx or .csv. Import a QTI question bank on its own.';

  @override
  String get qimpFilesTooLarge => 'These files are over 20 MB together. Import them in smaller groups.';

  @override
  String qimpTooManyFiles(int max) {
    return 'Select up to $max files at a time and import the rest afterwards.';
  }

  @override
  String get err_qimport_errUnreadable => 'This file cannot be read; use .xlsx or a UTF-8 .csv';

  @override
  String get err_qimport_errNoHeader => 'The first row needs the \"type\" and \"prompt\" columns; see the template';

  @override
  String get err_qimport_errEmpty => 'No questions were found in the file. Check the file and try again.';

  @override
  String get err_qimport_errTooManyRows => 'At most 200 questions per import; split the file';

  @override
  String get err_qimport_errInvalidRows => 'Some rows have errors, so nothing was imported. Fix them and choose the file again.';

  @override
  String get v_activities_validation_allowOther => 'Invalid \"Other\" setting';

  @override
  String get v_activities_validation_allowOtherType => 'Only single-choice items can offer \"Other\"';

  @override
  String get v_activities_validation_tagRequired => 'A tag cannot be blank';

  @override
  String get v_activities_validation_tagTooLong => 'At most 30 characters per tag';

  @override
  String get v_activities_validation_tagInvalid => 'Tags cannot contain line breaks or control characters';

  @override
  String get v_activities_validation_tooManyTags => 'At most 10 tags';

  @override
  String get v_live_validation_otherNotAllowed => 'This question does not offer \"Other\"';

  @override
  String get v_live_validation_otherText => 'Write your \"Other\" answer (up to 200 characters)';

  @override
  String get v_qimport_validation_typeInvalid => 'Type must be single, multi or text';

  @override
  String get v_qimport_validation_promptRequired => 'The prompt is empty';

  @override
  String get v_qimport_validation_promptTooLong => 'At most 5000 characters in the prompt';

  @override
  String get v_qimport_validation_needTwoOptions => 'A choice question needs at least 2 options';

  @override
  String get v_qimport_validation_tooManyOptions => 'At most 20 options';

  @override
  String get v_qimport_validation_optionTooLong => 'At most 500 characters per option';

  @override
  String get v_qimport_validation_textHasOptions => 'Text questions take no options';

  @override
  String get v_qimport_validation_textHasCorrect => 'Text questions take no correct answer';

  @override
  String get v_qimport_validation_correctInvalid => 'The correct answer must be an existing option number, letter or text';

  @override
  String get v_qimport_validation_correctAmbiguous =>
      'The number in the correct answer is also the text of another option, so the position is unclear; use a letter (A, B…) or the option text instead';

  @override
  String get v_qimport_validation_singleOneCorrect => 'A single-choice question has at most one correct answer';

  @override
  String get v_qimport_validation_otherInvalid => 'Allow other must be yes or no';

  @override
  String get v_qimport_validation_otherSingleOnly => 'Only single-choice questions can offer \"Other\"';

  @override
  String get v_qimport_validation_folderTooLong => 'At most 50 characters in the chapter name';

  @override
  String get v_qimport_validation_tooManyTags => 'At most 10 tags';

  @override
  String get v_qimport_validation_tagTooLong => 'At most 30 characters per tag';

  @override
  String get v_qimport_validation_fileEmpty => 'Choose a file';

  @override
  String get v_qimport_validation_status => 'Import as a draft or ready to open';

  @override
  String get v_qimport_validation_fileUnreadable => 'This file cannot be read. Use .xlsx or a UTF-8 .csv.';

  @override
  String get v_qimport_validation_fileNotRecognized => 'This does not look like a question file.';

  @override
  String get v_qimport_validation_fileNoQuestions => 'There are no questions in this file.';

  @override
  String get v_qimport_validation_fileTooLarge => 'The file is larger than 1 MB.';

  @override
  String liveItemOf(int n, int total) {
    return 'Item $n of $total';
  }

  @override
  String get liveItemPrev => 'Previous item';

  @override
  String get liveItemNext => 'Next item';

  @override
  String get liveItemAll => 'All';

  @override
  String liveItemAnswered(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n answers', one: '1 answer');
    return '$_temp0 to this item';
  }

  @override
  String get examMonitorTitle => 'Exam monitoring';

  @override
  String examMonitorRecordOnly(int seconds) {
    return 'Leaving the paper for more than $seconds s is marked suspicious. It never takes off points or hands in.';
  }

  @override
  String examMonitorAwayNow(int n) {
    return '$n away now';
  }

  @override
  String examMonitorSuspiciousTotal(int n) {
    return '$n suspicious';
  }

  @override
  String examMonitorLeft(String duration) {
    return 'Left the paper for $duration';
  }

  @override
  String examMonitorMultiDevice(int n) {
    return 'Opened the paper on device $n';
  }

  @override
  String get examMonitorSuspicious => 'Suspicious';

  @override
  String get examMonitorEmpty => 'No records of leaving the exam screen or opening it on another device';

  @override
  String get examMonitorSetting => 'Proctoring (anti-cheating)';

  @override
  String get examMonitorSettingHint =>
      'Off by default. When on, students see a notice before they start. Turning it on also turns on “Hide questions when the window is not in use” and “Watermark”; both can be changed under Exam environment security. It never takes off points or hands in. Recorded everywhere: leaving the paper, opening it on more than one device, the device type (platform and browser family only), roughly how long is spent on each question and how often it is changed, and whether monitoring data is missing. The Web adds paste, copy and cut (never what), the window losing focus, printing, dropped text and the use of several screens; the Android and iOS apps add split screen, and screenshots and screen recording where the system reports them; the Windows and macOS apps add the window losing focus. Using UniCou\'s own camera, photo or file picker for an answer is recorded with its count and time and is not leaving. Screenshots cannot be detected on the Web or in the desktop apps.';

  @override
  String get examMonitorSettingLocked =>
      'The exam has been opened, so proctoring cannot be changed; it can be changed after the exam is reset for a new round.';

  @override
  String get examMonitorGateTitle => 'This exam is proctored';

  @override
  String get examMonitorGateIntro => 'Once you start, your teacher will see:';

  @override
  String get examMonitorGateLeave => 'When and how often you leave the paper (switching apps, tabs or windows)';

  @override
  String get examMonitorGateDevices => 'Whether the paper is opened on more than one device';

  @override
  String get examMonitorGateDeviceType =>
      'Your device type: platform and browser family only (such as \"Web · Windows · Chrome\" or \"iOS App\"), never the device model or full browser details';

  @override
  String get examMonitorGateNoAction => 'This is for your teacher\'s reference only. Nothing is submitted or deducted automatically.';

  @override
  String get examMonitorGateAccept => 'I understand, start';

  @override
  String get examMonitorGateClipboard =>
      'Web: how often you paste, copy or cut on the paper (never what); pasting text you copied on this paper is marked as such and not suspicious';

  @override
  String get examMonitorGateBlur => 'Web: how often and how long the browser window loses focus (not suspicious)';

  @override
  String get examMonitorGateFullscreen =>
      'Web: this exam asks for full screen. While you are not in it the questions are covered and the time runs; leaving it and the time outside it are recorded';

  @override
  String get examMonitorGateDesktop => 'Desktop app: how often and how long the window loses focus (not suspicious)';

  @override
  String get examMonitorGatePicker =>
      'How often and how long you use UniCou\'s own camera, photo or file picker for an answer: not leaving and not suspicious; over 2 minutes at a time it is recorded as leaving or as the window losing focus';

  @override
  String get examMonitorFullscreenSetting => 'Full screen on the Web';

  @override
  String get examMonitorFullscreenSettingHint =>
      'Off by default; Web only. While a student is not in full screen the questions are covered; the time runs and answers are kept. Leaving full screen and the time outside it are recorded. If the browser has no full screen (such as Safari on iPhone) or does not enter it twice, the questions show as usual and this is recorded. Does not apply to the apps, Safe Exam Browser or Take a Test.';

  @override
  String get sebMonitorTitle => 'Proctoring';

  @override
  String get sebMonitorHelp => 'Same switch as the exam\'s Proctoring setting. It never takes off points or hands in.';

  @override
  String get sebMonitorLocked =>
      'The exam has been opened, so proctoring, full screen and the watermark cannot be changed; the other settings still save.';

  @override
  String get examFullscreenEnter => 'Enter full screen';

  @override
  String get examMonitorSignalPaste => 'Paste';

  @override
  String get examMonitorSignalCopy => 'Copy';

  @override
  String get examMonitorSignalCut => 'Cut';

  @override
  String get examMonitorSignalFullscreenExit => 'Left full screen';

  @override
  String get examMonitorSignalBlur => 'Window lost focus';

  @override
  String get examMonitorSignalMultiWindow => 'Split screen';

  @override
  String get examMonitorSignalScreenshot => 'Screenshot';

  @override
  String get examMonitorSignalRecording => 'Screen recording or mirroring';

  @override
  String examMonitorSignalCount(String label, int count) {
    return '$label ×$count';
  }

  @override
  String get examMonitorPickerLeave => 'began in the camera or file picker';

  @override
  String get examMonitorNotEnabled => 'Proctoring is not on for this exam';

  @override
  String get examMonitorStatRoster => 'Students';

  @override
  String get examMonitorStatNotEntered => 'Not started';

  @override
  String get examMonitorStatEntered => 'Opened';

  @override
  String get examMonitorStatSuspicious => 'Suspicious';

  @override
  String get examMonitorStatSubmitted => 'Submitted';

  @override
  String get examMonitorStateNotEntered => 'Not started';

  @override
  String get examMonitorStateInProgress => 'Answering';

  @override
  String get examMonitorStateSubmitted => 'Submitted';

  @override
  String get examMonitorAwayMarker => 'Left the paper';

  @override
  String get examMonitorClassTitle => 'Class';

  @override
  String get examMonitorAlerts => 'Alerts';

  @override
  String get examMonitorOnlySuspicious => 'Suspicious only';

  @override
  String get examMonitorColState => 'Status';

  @override
  String get examMonitorColDevice => 'Device type';

  @override
  String get examMonitorDeviceWeb => 'Web';

  @override
  String get examMonitorDeviceIosApp => 'iOS App';

  @override
  String get examMonitorDeviceAndroidApp => 'Android App';

  @override
  String get examMonitorDeviceMacosApp => 'macOS App';

  @override
  String get examMonitorDeviceWindowsApp => 'Windows App';

  @override
  String get examMonitorDeviceUnknown => 'Unknown device';

  @override
  String get examMonitorDeviceListJoin => ', ';

  @override
  String get examMonitorDeviceOsWindows => 'Windows';

  @override
  String get examMonitorDeviceOsMacos => 'macOS';

  @override
  String get examMonitorDeviceOsLinux => 'Linux';

  @override
  String get examMonitorDeviceOsChromeos => 'ChromeOS';

  @override
  String get examMonitorDeviceOsIos => 'iOS';

  @override
  String get examMonitorDeviceOsAndroid => 'Android';

  @override
  String get examMonitorDeviceBrowserChrome => 'Chrome';

  @override
  String get examMonitorDeviceBrowserEdge => 'Edge';

  @override
  String get examMonitorDeviceBrowserFirefox => 'Firefox';

  @override
  String get examMonitorDeviceBrowserSafari => 'Safari';

  @override
  String get examMonitorDeviceBrowserOpera => 'Opera';

  @override
  String get examMonitorDeviceBrowserSamsung => 'Samsung Internet';

  @override
  String get examMonitorRemoved => 'No longer in the course';

  @override
  String get examMonitorNoStudents => 'No students match';

  @override
  String get examMonitorColLeaves => 'Leaves';

  @override
  String get examMonitorColSuspicious => 'Suspicious';

  @override
  String get examMonitorColAway => 'Time away';

  @override
  String examMonitorDeviceTime(String time) {
    return 'device time $time';
  }

  @override
  String examMonitorLatest(String text) {
    return 'Latest: $text';
  }

  @override
  String examMonitorTruncated(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n events', one: '1 event');
    return 'Showing the latest $_temp0';
  }

  @override
  String examMonitorSeconds(int n) {
    return '$n s';
  }

  @override
  String examMonitorMinutes(int m, int s) {
    return '$m min $s s';
  }

  @override
  String get err_exam_errMonitorClosed => 'The exam has ended; leaving the paper is no longer recorded';

  @override
  String get err_exam_errMonitorOff => 'Proctoring is not on for this exam; nothing is recorded';

  @override
  String get err_exam_errAlreadySubmitted =>
      'This student has submitted, and answers cannot be revised for this exam. Extra time cannot be granted.';

  @override
  String get err_exam_errEverRevealed => 'This run has been revealed; individual windows can only be shortened or removed';

  @override
  String get err_exam_errItemNotAssigned => 'The paper contains a question that is not yours; refresh and submit again';

  @override
  String get err_exam_errMakeupOpen => 'A make-up is in progress; this is not possible right now';

  @override
  String get err_exam_errMonitorSubmitted => 'Submitted; leaving the paper is no longer recorded';

  @override
  String get err_exam_errNotStudent => 'This person is not a student of the course';

  @override
  String get err_exam_errWindowExpired => 'The exam has ended and time cannot be extended. Set a make-up period instead.';

  @override
  String get err_exam_errWindowsPending =>
      'Some students still have extra time or a make-up to come; wait until it ends to reveal or reset';

  @override
  String get v_exam_validation_drawGroups =>
      'Invalid draw groups (keys: lowercase letters, digits, - or _, up to 16, unique; at most 20 groups)';

  @override
  String get v_exam_validation_drawPick => 'Questions per student must be between 1 and the group\'s size';

  @override
  String get v_exam_validation_drawPoints => 'All questions of a draw group must carry the same points';

  @override
  String get v_exam_validation_drawGroupUnknown => 'The question\'s draw group does not exist';

  @override
  String get v_exam_validation_windowExtra => 'Invalid extra time (minutes or a multiplier of 110%–300%, not both)';

  @override
  String get v_exam_validation_windowMultiplier => 'An untimed exam cannot use a multiplier';

  @override
  String get v_exam_validation_windowRange => 'Invalid make-up period (end after start, at most 3 hours, within 60 days)';

  @override
  String get v_exam_validation_windowEmpty => 'Set extra time or a make-up period';

  @override
  String get v_exam_validation_windowReason => 'Choose a reason';

  @override
  String get v_exam_validation_windowNote => 'The note is at most 200 characters';

  @override
  String get v_exam_validation_windowUsers => 'Choose 1–200 different students';

  @override
  String get v_monitor_validation_events => 'Invalid exam monitoring record; update the app and try again';

  @override
  String get reminderTitle => 'Class reminders';

  @override
  String get reminderSwitch => 'Remind me before class';

  @override
  String get reminderHelp => 'Includes manually added classes. Stored only on this device and applies only to the signed-in account.';

  @override
  String reminderLead(int minutes) {
    return '$minutes min';
  }

  @override
  String reminderBody(int minutes, String time) {
    return 'Class in $minutes min ($time)';
  }

  @override
  String reminderBodyAt(int minutes, String time, String location) {
    return 'Class in $minutes min ($time, $location)';
  }

  @override
  String get reminderChannelName => 'Class reminders';

  @override
  String get reminderChannelDescription => 'Reminders before each class starts';

  @override
  String get reminderPermissionDenied => 'Notifications are not allowed; allow UniCou to send notifications in the system settings';

  @override
  String get reminderUnsupported =>
      'Class reminders are scheduled by the phone app on the device; the web version does not support them. Turn them on in the UniCou app for iOS or Android.';

  @override
  String get pushChannelName => 'Course notifications';

  @override
  String get pushChannelDescription => 'Announcements, questions opening, and other course news';

  @override
  String get notifyPermissionOff =>
      'UniCou notifications are turned off in system settings. You will not receive notifications even if these switches are on.';

  @override
  String get notifyOpenSettings => 'Open system settings';

  @override
  String get webPushTitle => 'Browser notifications';

  @override
  String get webPushHelp =>
      'Announcements, question openings, and other notifications are sent to this browser, including an installed web app. Enable notifications separately in each browser.';

  @override
  String get webPushEnable => 'Turn on notifications';

  @override
  String get webPushOn => 'Notifications are on in this browser.';

  @override
  String get webPushBlocked =>
      'The browser blocks notifications from UniCou. Allow them in the site settings next to the address bar, then reload the page.';

  @override
  String get webPushFailed => 'Notifications were not turned on. Try again later.';

  @override
  String get calendarFeedTitle => 'Calendar subscription';

  @override
  String get calendarFeedHelp =>
      'Get a personal subscription link. Subscribe to it in Google Calendar, Apple Calendar or Outlook and your timetable (hand-added classes too) appears as weekly events that keep up to date.';

  @override
  String get calendarFeedEnable => 'Create subscription link';

  @override
  String get calendarFeedUrl => 'Subscription link';

  @override
  String get calendarFeedCopy => 'Copy link';

  @override
  String get calendarFeedSubscribe => 'Add to calendar';

  @override
  String get calendarFeedPrivacy => 'Anyone with this link can see your timetable. Do not share it publicly; reset it if it leaks.';

  @override
  String calendarFeedLastFetched(String time) {
    return 'Last read by a calendar: $time';
  }

  @override
  String get calendarFeedAssignments => 'Include assignment due dates';

  @override
  String get calendarFeedUrlHidden =>
      'For security, the subscription link is shown only once, when it is created or reset; existing calendar subscriptions continue to work. To get a link again, select \"Reset link\"; resetting invalidates the old link and requires resubscribing.';

  @override
  String get calendarFeedReset => 'Reset link';

  @override
  String get calendarFeedResetConfirm => 'The old link stops working at once; calendars subscribed to it need the new link.';

  @override
  String get calendarFeedDisable => 'Turn off';

  @override
  String get calendarFeedDisableConfirm => 'The link stops working and calendars get no more updates. You can create a new link later.';

  @override
  String get calendarFeedOpenFailed => 'No calendar app could open it; copy the link and subscribe in your calendar by hand';

  @override
  String get err_calendar_errFeedNotFound => 'This calendar subscription link is invalid or disabled. Create a new subscription link.';

  @override
  String get gradingSourceAuto => 'Auto';

  @override
  String get gradingSourceManual => 'Manual';

  @override
  String get examKeyLabel => 'Answer key (optional)';

  @override
  String get examKeyHint =>
      'One accepted answer per line; case-insensitive, leading and trailing spaces ignored, spaces inside must match exactly. Leave blank to grade by hand.';

  @override
  String get examKeyEdit => 'Set answer key';

  @override
  String get examKeyNone => 'No answer key: graded by hand';

  @override
  String examKeyShown(String answers) {
    return 'Answer: $answers';
  }

  @override
  String get examKeyRegradeNote => 'Saving rescores every automatically scored answer of this run; scores given by hand are kept.';

  @override
  String examKeySaved(int regraded, int kept) {
    return 'Rescored $regraded; kept $kept graded by hand';
  }

  @override
  String get err_exam_errKeyWhileOpen =>
      'The answer key cannot change while the exam is open; change it after it ends (scores are recomputed)';

  @override
  String get v_exam_validation_keyText => 'Invalid answer key';

  @override
  String get v_exam_validation_keyTooLong => 'The answer key is too long. Shorten it and try again.';

  @override
  String get v_exam_validation_keyTextOnly => 'Only text-answer items can have an answer key';

  @override
  String get v_exam_validation_keyTooManyAnswers => 'At most 20 accepted answers';

  @override
  String get v_exam_validation_keyExamOnly => 'Only scored exams can have text answer keys';

  @override
  String get v_exam_validation_titleRequired => 'Enter a title for the exam';

  @override
  String get pickTitle => 'Add from another course';

  @override
  String get pickSourceHint => 'Only same-school courses where you are a teacher or TA are listed, including archived courses';

  @override
  String get pickSourceArchived => 'Archived';

  @override
  String get pickNoSources => 'No course to pick from: you need another course of the same school where you teach or assist';

  @override
  String get pickAllFolders => 'All chapters';

  @override
  String get pickSearch => 'Search title or tag';

  @override
  String pickItemCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n items', one: '1 item');
    return '$_temp0';
  }

  @override
  String get pickHasPictures => 'Has pictures (copied into this course)';

  @override
  String pickAdd(int n) {
    return 'Add $n';
  }

  @override
  String get err_courses_errCrossSchool => 'Questions can only be copied between courses of the same school';

  @override
  String get v_courses_validation_pickItemNotFound => 'Some questions no longer exist; pick again';

  @override
  String get v_courses_validation_pickSameCourse => 'Pick another course';

  @override
  String get v_courses_validation_copyTooManyFiles => 'Too many pictures and explanation files at once (at most 100); add fewer';

  @override
  String get v_courses_validation_copyFilesTooLarge => 'Pictures and explanation files too large at once (at most 200 MB); add fewer';

  @override
  String get notifyExamMakeup => 'My exam make-up begins';

  @override
  String appUpdateMinVersion(String version) {
    return 'Minimum version: $version';
  }

  @override
  String get appUpdateLater => 'Later';

  @override
  String get appUpdateReload => 'Reload';

  @override
  String get updateNow => 'Update';

  @override
  String get updateNeededTitle => 'Please update UniCou';

  @override
  String get updateNeededMessage => 'This version cannot show this page yet. Please update UniCou.';

  @override
  String get updateNeededWebMessage => 'This version cannot show this page yet. Please reload.';

  @override
  String get updateNeededHint => 'If you still see this after updating, the link may be wrong.';

  @override
  String get updateGoHome => 'Go to Home';

  @override
  String get updateRequiredMessage => 'This version is no longer supported. Please update UniCou.';

  @override
  String get updateRequiredWebMessage => 'This version is no longer supported. Please reload.';

  @override
  String get updateContinue => 'Continue for now';

  @override
  String get updateReady => 'A new version is ready';

  @override
  String updateAvailable(String version) {
    return 'Version $version is available';
  }

  @override
  String get updateRestart => 'Restart';

  @override
  String get actKindNeedsUpdate => 'This is a new kind of activity. Update the app (or reload the web page) to open it.';

  @override
  String get examMakeupTag => 'Make-up';

  @override
  String examExtraIncluded(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(minutes, locale: localeName, other: '$minutes extra minutes', one: '1 extra minute');
    return 'Includes $_temp0';
  }

  @override
  String examExtraAfterEnd(int minutes) {
    String _temp0 = intl.Intl.pluralLogic(minutes, locale: localeName, other: '$minutes more minutes', one: '1 more minute');
    return 'You will have $_temp0 after the teacher ends the exam';
  }

  @override
  String get examMakeupTitle => 'Make-up';

  @override
  String examMakeupStartsAt(String time) {
    return 'Your make-up begins at $time';
  }

  @override
  String get examMakeupHint => 'The paper opens by itself at that time; come back to this exam then.';

  @override
  String get examTimeUpTitle => 'Your time is up';

  @override
  String get examTimeUpNotHandedIn => 'You did not submit before time expired. Results will be available here after they are revealed.';

  @override
  String get examWindowsTitle => 'Individual time';

  @override
  String get examMonitorOnlyMakeup => 'Make-up only';

  @override
  String get examMonitorStatWindowsActive => 'Extra time / make-up now';

  @override
  String get examMonitorStatWindowsPending => 'Make-up to come';

  @override
  String get examMonitorCapped => 'Record limit reached; later leaves are not stored';

  @override
  String get examWindowStateExtended => 'On extra time';

  @override
  String get examWindowStateMakeup => 'In make-up';

  @override
  String get examWindowStatePending => 'Make-up to come';

  @override
  String get examDrawGroups => 'Draw groups';

  @override
  String get examDrawGroupsHint =>
      'Each student gets a random few items of a group (different items, the same total). Items in a group must carry the same points; fixed once the exam opens.';

  @override
  String get examDrawGroupTitle => 'Name (staff only)';

  @override
  String examDrawGroupDefaultName(int n) {
    return 'Draw group $n';
  }

  @override
  String get examDrawGroupRemove => 'Remove draw group';

  @override
  String get examDrawGroupPick => 'Each student draws';

  @override
  String get examDrawGroupFewer => 'One fewer';

  @override
  String get examDrawGroupMore => 'One more';

  @override
  String examDrawGroupSummary(int pick, int count, String points) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$pick of $_temp0 · $points points each';
  }

  @override
  String examDrawGroupSummaryNoPoints(int pick, int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$pick of $_temp0';
  }

  @override
  String get examDrawGroupEmpty => 'No items yet: put items in this group from their cards';

  @override
  String get examDrawGroupWhole => 'Every item of the group is drawn: everyone gets them all';

  @override
  String get examDrawGroupMixed => 'Item types differ in this group: papers may differ in difficulty';

  @override
  String get examDrawGroupAdd => 'Add draw group';

  @override
  String get examItemDrawGroup => 'Draw group';

  @override
  String get examItemFixed => 'Fixed (everyone)';

  @override
  String examPerStudent(int count, String points) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$_temp0 and $points points per student';
  }

  @override
  String get examWindowsHint =>
      'Give individual students extra time or a make-up period. Applies to this run only; set again after a reset.';

  @override
  String get examWindowsEmpty => 'No individual time yet';

  @override
  String get examWindowsAdd => 'Add individual time';

  @override
  String get examWindowEdit => 'Edit individual time';

  @override
  String get examWindowDelete => 'Remove individual time';

  @override
  String examWindowDeleteConfirm(String name) {
    return 'Remove the individual time of $name?';
  }

  @override
  String get examWindowSaved => 'Individual time saved';

  @override
  String get examWindowDeleted => 'Individual time removed';

  @override
  String get examWindowStudents => 'Students';

  @override
  String get examWindowSearch => 'Search name, student ID, or email';

  @override
  String examWindowSelected(int count) {
    return '$count selected';
  }

  @override
  String get examWindowNoStudents => 'Pick at least one student';

  @override
  String get examWindowBulkOverwrite => 'Setting several students at once replaces their current individual time.';

  @override
  String get examWindowHasOne => 'Has individual time';

  @override
  String get examWindowExtra => 'Extra time';

  @override
  String get examWindowExtraNone => 'None';

  @override
  String get examWindowExtraMinutes => 'Minutes';

  @override
  String get examWindowExtraMultiplier => 'Multiplier';

  @override
  String get examWindowMinutes => 'Extra minutes (1–180)';

  @override
  String get examWindowMultiplierLabel => 'Time multiplier % (110–300, steps of 5)';

  @override
  String get examWindowMinutesInvalid => 'Enter a whole number from 1 to 180';

  @override
  String get examWindowMultiplierInvalid => 'Enter a multiple of 5 from 110 to 300';

  @override
  String get examWindowMakeup => 'Make-up period';

  @override
  String get examWindowMakeupLength => 'Length (minutes, at most 180)';

  @override
  String get examWindowReason => 'Reason';

  @override
  String get examWindowReasonAccommodation => 'Accommodation';

  @override
  String get examWindowReasonLeave => 'Leave';

  @override
  String get examWindowReasonOther => 'Other';

  @override
  String get examWindowNote => 'Note (staff only, at most 200 characters)';

  @override
  String get examWindowEmptyInput => 'Set extra time or a make-up period';

  @override
  String get examWindowMakeupOpenHint =>
      'A make-up is running: extra time added now does not apply this time; make-up students only get their make-up period.';

  @override
  String examWindowExtraText(int minutes) {
    return '+$minutes min';
  }

  @override
  String examWindowMultiplierText(int pct) {
    return 'Time ×$pct%';
  }

  @override
  String examWindowMakeupText(String range) {
    return 'Make-up $range';
  }

  @override
  String examWindowEndsAt(String time) {
    return 'until $time';
  }

  @override
  String get examWindowInactive => 'No longer in the course';

  @override
  String get examWindowStateClass => 'Class period';

  @override
  String get examWindowStateEnded => 'Ended';

  @override
  String get examWindowsNamesTitle => 'Could not finish';

  @override
  String examWindowsLatestEnd(String time) {
    return 'The last one ends at $time.';
  }

  @override
  String get examStopTitle => 'End the exam';

  @override
  String get examStopConfirm => 'Everyone stops writing at once, and the answers on their screens are handed in.';

  @override
  String get formCheckFields => 'Not saved. Check the marked fields';

  @override
  String get attMinutesRequired => 'Enter the minutes';

  @override
  String get examStopExtended => 'These students have extra time and keep writing until their own end after the class period ends:';

  @override
  String get examStopClassPeriod => 'End class period';

  @override
  String get examStopEveryone => 'End for everyone';

  @override
  String get examStopEveryoneConfirm =>
      'Students on extra time will also stop immediately, and unsubmitted exams will be submitted as they are. End answering for all students?';

  @override
  String get examStopForceOnly =>
      'The class period has ended, and some students are still answering on extra time. End answering for all students now?';

  @override
  String get examResetWindowsTitle => 'Individual time still to come';

  @override
  String get examResetWindows => 'These students still have extra time or a make-up to come. Reset anyway?';

  @override
  String get examRevealPendingTitle => 'Cannot reveal yet';

  @override
  String get examRevealPending => 'These students still have extra time or a make-up to come; reveal once they finish:';

  @override
  String examConsoleExtended(int count) {
    return 'On extra time $count';
  }

  @override
  String examConsoleMakeup(int count) {
    return 'In make-up $count';
  }

  @override
  String examConsolePending(int count) {
    return 'Time to come $count';
  }

  @override
  String get examProjectorPending => 'Some students are still writing; results are hidden for now';

  @override
  String examStatsDrawn(int answered, int drawn) {
    String _temp0 = intl.Intl.pluralLogic(answered, locale: localeName, other: '$answered answers', one: '1 answer');
    return '$_temp0 / drawn by $drawn';
  }

  @override
  String examStatsPendingWindows(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count students still have extra time or a make-up to come',
      one: '1 student still has extra time or a make-up to come',
    );
    return '$_temp0';
  }

  @override
  String get teacherApplyTitle => 'Become a teacher';

  @override
  String get teacherApplyHint => 'Teacher access lets you create and manage courses';

  @override
  String get teacherApplySchool => 'School';

  @override
  String get teacherApplySchoolNotListed => 'Not in the list';

  @override
  String get teacherApplySchoolNotListedHint => 'If your school is not in the list, the platform administrators review it';

  @override
  String get teacherApplySchoolRequired => 'Pick a school, or \"Not in the list\"';

  @override
  String get teacherApplySubmit => 'Submit application';

  @override
  String get teacherApplySubmitted => 'Application sent; it is waiting for review';

  @override
  String get teacherApplyApproved => 'Teacher access is now enabled. You can create courses.';

  @override
  String get teacherApplyPendingTitle => 'Teacher application under review';

  @override
  String get teacherApplyPendingBody => 'Once it is approved you can create courses; the result comes as a notification';

  @override
  String get teacherApplyRejectedTitle => 'Teacher application not approved';

  @override
  String get teacherApplyRejectedBody => 'You can edit it and apply again';

  @override
  String get teacherApplyReapply => 'Edit and apply again';

  @override
  String get teacherApplyWithdraw => 'Withdraw application';

  @override
  String get teacherApplyWithdrawConfirm => 'You can apply again later. Withdraw this teacher application?';

  @override
  String get teacherApplyWithdrawn => 'Application withdrawn';

  @override
  String get teacherApplyView => 'View';

  @override
  String get teacherApplyNoSchool => 'No school (reviewed by the platform)';

  @override
  String get welcomeTitle => 'Welcome to UniCou';

  @override
  String get welcomeBody => 'Check-in, questions and coursework for your classes, in one place.';

  @override
  String get welcomeIAmTeacher => 'I\'m a teacher';

  @override
  String get welcomeContinue => 'Get started';

  @override
  String get welcomeNext => 'Next';

  @override
  String welcomeProgress(int step, int total) {
    return 'Step $step of $total';
  }

  @override
  String get welcomeDemoCheckedIn => 'Checked in';

  @override
  String get welcomeDemoCourseA => 'Statistics';

  @override
  String get welcomeDemoCourseB => 'Academic Writing';

  @override
  String get welcomeDemoCourseC => 'General Physics';

  @override
  String get welcomeDemoWork => 'Problem set 3-2';

  @override
  String get welcomeDemoDue => 'Due tomorrow 23:59';

  @override
  String welcomeDemoNext(String course) {
    return 'Next: $course';
  }

  @override
  String get welcomeDemoRoom => 'Science Hall 201';

  @override
  String welcomeDemoAnswered(int count) {
    return '$count answered';
  }

  @override
  String get welcomeDemoNow => 'now';

  @override
  String get welcomeDemoHourAgo => '1 h ago';

  @override
  String get welcomeDemoAnnouncement => 'New: next week\'s class is online';

  @override
  String get welcomeDemoGrades => 'Midterm grades are out';

  @override
  String get welcomeNotifyTitle => 'Course notifications';

  @override
  String get welcomeNotifyBody => 'Get told about announcements, questions opening, assignments due soon and published grades.';

  @override
  String get welcomeNotifyEnable => 'Turn on notifications';

  @override
  String get welcomeNotifyLater => 'Not now';

  @override
  String get welcomeNotifyLaterWeb => 'You can turn them on later under Account › Notifications.';

  @override
  String get welcomeNotifyLaterSystem => 'You can turn them on later in the system settings.';

  @override
  String get welcomeNotifyBlocked => 'Notifications from UniCou are turned off. You can turn them on in the system settings.';

  @override
  String get welcomeRoleTitle => 'Are you a student or a teacher?';

  @override
  String get welcomeStudentTitle => 'I\'m a student';

  @override
  String get welcomeStudentBody => 'Join courses, check in, answer questions and submit work';

  @override
  String get welcomeTeacherBody => 'Create courses, take attendance, ask questions and grade';

  @override
  String teacherConsequences(int days, int notice) {
    return 'You can create and manage courses, and others see you as a teacher. If you create no course within $days days, your account goes back to student. You are told $notice days before.';
  }

  @override
  String get teacherConfirmTick => 'I really am a teacher';

  @override
  String get notifyTeacherApplication => 'Teacher application result';

  @override
  String teacherApplySentAt(String date) {
    return 'Sent $date';
  }

  @override
  String teacherApplyReviewedAt(String date) {
    return 'Reviewed $date';
  }

  @override
  String teacherApplyReason(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get sebTitle => 'Exam environment security';

  @override
  String get sebManage => 'Exam security';

  @override
  String get sebIntro =>
      'Choose the security mechanism used for this exam. These mechanisms make cheating harder and leave a record to check afterwards, but they cannot guarantee that nobody cheated; important exams still need proctoring on site. The setting applies to this exam only.';

  @override
  String get secLevelLabel => 'Security level';

  @override
  String get secLevelOff => 'Off';

  @override
  String get secLevelStandard => 'Standard';

  @override
  String get secLevelFull => 'Full';

  @override
  String get secLevelStrict => 'Strict';

  @override
  String get secLevelOffHelp => 'The browser and device students use to answer are not restricted.';

  @override
  String get secLevelStandardHelp =>
      'UniCou\'s own proctoring on the Web and in the apps; nothing to install. It records leaving the paper, more than one device, roughly how long is spent on each question and how often it is changed, and whether monitoring data is missing. The Web adds clipboard use, the window losing focus, printing, dropped text and the use of several screens, the Android and iOS apps split screen, screenshots and recording (where the system reports them), the desktop apps the window losing focus. It never takes off points or hands in. It cannot stop a second device or a photo of the screen.';

  @override
  String get secLevelFullHelp =>
      'Students must use Safe Exam Browser or Windows Take a Test. Requests without a matching key are blocked and recorded, but a technically able student may still forge one, so this makes cheating harder rather than impossible. Proctoring stays on, and aids such as spell check and text suggestions are disabled.';

  @override
  String get secLevelStrictHelp =>
      'In addition to Full, quitting, back and forward, and reload are disabled, cookies are cleared at each launch, and full screen is required. Available with Safe Exam Browser only.';

  @override
  String get secPresetNote => 'The selected level applies a matching preset. Individual options can still be adjusted below.';

  @override
  String get secTitle => 'Security mechanism';

  @override
  String get secMethodSeb => 'Safe Exam Browser';

  @override
  String get secMethodTat => 'Windows Take a Test';

  @override
  String get secSebHelp =>
      'Students must open the exam in Safe Exam Browser (SEB). The system checks the configuration key sent with each request; requests without it, or with a key that does not match, are blocked and recorded. The key is a fixed value the student\'s computer computes, so a capable student can forge it in an ordinary browser: SEB makes cheating harder, it does not guarantee that the student is in SEB. Students install SEB beforehand; opening the exam with \"Open in SEB\" in UniCou signs them in, so they do not sign in again inside SEB.';

  @override
  String get secTatHelp =>
      'Students must open the exam in Take a Test, the lockdown app built into Windows; it is available on Windows only. The server cannot verify the lockdown state and relies on what the page reports, so this setting serves as a reminder and a record and is not enforced. Select Safe Exam Browser when server-side verification is required.';

  @override
  String get sebVerifyLabel => 'Verification';

  @override
  String get sebVerifyConfigKey => 'Config Key';

  @override
  String get sebVerifyBek => 'Browser Exam Key';

  @override
  String get sebVerifyEither => 'Either matches';

  @override
  String get sebVerifyBoth => 'Both must match (high-stakes exams)';

  @override
  String get sebVerifyBothHelp =>
      'For high-stakes exams. The settings file cannot sign students in, so they type an exam sign-in code in SEB (from another signed-in device, or taken from the exam page before opening SEB). For most exams, use Config Key.';

  @override
  String get sebConfigKeyLabel => 'Config Key (generated from the settings below)';

  @override
  String get sebBekLabel => 'Browser Exam Keys';

  @override
  String get sebBekHelp => 'Copy them from the SEB Config Tool, one per line. Each operating system and version has its own key.';

  @override
  String get sebBekInvalid => 'Each key must be 64 hexadecimal characters. Correct it and try again.';

  @override
  String get sebBekNeeded => 'This verification needs at least one Browser Exam Key';

  @override
  String get sebFeaturesTitle => 'SEB features';

  @override
  String get sebFeatureDefault => 'Default';

  @override
  String get sebFeatureOn => 'On';

  @override
  String get sebFeatureOff => 'Off';

  @override
  String get sebOptAllowQuit => 'Let students quit SEB';

  @override
  String get sebOptSpellcheck => 'Spell check';

  @override
  String get sebOptBackForward => 'Back and forward';

  @override
  String get sebOptReload => 'Reload';

  @override
  String get sebOptTaskbar => 'Show the task bar';

  @override
  String get sebOptAudio => 'Volume control';

  @override
  String get sebOptClearCookies => 'Clear cookies on every start';

  @override
  String get sebHostsLabel => 'Other sites students may open';

  @override
  String get sebHostsHelp => 'One domain per line, for example accounts.google.com for single sign-on. This site is allowed already.';

  @override
  String get sebProgramsTitle => 'Application restrictions';

  @override
  String get sebProgramsHelp =>
      'Restricts the programs students may run during the exam; Safe Exam Browser only. The lists are added to those already in the template, not substituted for them.';

  @override
  String get sebProhibitedLabel => 'Prohibited programs (blacklist)';

  @override
  String get sebProhibitedHelp =>
      'One per line. On Windows enter the executable name, for example TeamViewer.exe; on macOS enter the bundle identifier (such as com.example.App) or the process name. SEB asks for a detected program to be closed.';

  @override
  String get sebPermittedLabel => 'Programs allowed alongside (whitelist)';

  @override
  String get sebPermittedHelp =>
      'One per line, in the same format, for example calc.exe. Intended for programs the exam needs, such as a calculator.';

  @override
  String get sebQuitPasswordLabel => 'Quit password';

  @override
  String get sebQuitPasswordSet => 'Set. Leave empty to keep it.';

  @override
  String get sebQuitPasswordClear => 'Remove the quit password';

  @override
  String get sebTemplateTitle => 'Settings template';

  @override
  String get sebTemplateHelp => 'Upload a .seb exported from the SEB Config Tool as the base. Anything not set here follows the template.';

  @override
  String get sebTemplateUpload => 'Upload .seb';

  @override
  String get sebTemplateRemove => 'Remove the template';

  @override
  String get sebTemplatePresent => 'Template in use';

  @override
  String get sebTemplateAsIs => 'Use the template as it is, without the options above';

  @override
  String get sebTemplatePasswordTitle => 'This settings file has a password';

  @override
  String get sebTemplatePasswordLabel => 'Settings file password';

  @override
  String get sebTemplateBad => 'This is not a valid SEB settings file';

  @override
  String get sebTemplateWrongPassword => 'The password is not right';

  @override
  String get sebTemplateUnsupported => 'Settings files encrypted with a certificate are not supported';

  @override
  String get sebSave => 'Save';

  @override
  String get sebSaved => 'Saved';

  @override
  String get sebDownload => 'Download the .seb file';

  @override
  String get sebDownloadHint =>
      'The class-wide file is for staff to try the exam only; students who open it are refused. Students open their own file from the button on the exam page.';

  @override
  String get sebEventsTitle => 'Blocked attempts';

  @override
  String get sebEventsEmpty => 'Nothing recorded yet';

  @override
  String get sebEventRequired => 'Not using SEB';

  @override
  String get sebEventInvalid => 'SEB settings do not match';

  @override
  String get sebEventEnforced => 'Blocked';

  @override
  String get sebEventRecorded => 'Recorded only';

  @override
  String get sebEventNetwork => 'Outside the classroom network';

  @override
  String get sebEventNonce => 'Short-lived value missing or expired (possibly a copied or replayed request)';

  @override
  String get sebEventUserAgent =>
      'Right key, but the browser does not say it is SEB (the key may have been copied into an ordinary browser)';

  @override
  String get sebPassConfigKey => 'First got in with the Config Key';

  @override
  String get sebPassBek => 'First got in with the Browser Exam Key';

  @override
  String get sebPassBoth => 'First got in with the Config Key and the Browser Exam Key';

  @override
  String get sebPassTat => 'First got in with Take a Test (reported by the page)';

  @override
  String get sebLiveSyncFailed =>
      'Saved, but the running exam\'s live channel did not get it. Until it does, students\' live page shows no questions. Please save again.';

  @override
  String get secExtraTitle => 'Extra restrictions (optional)';

  @override
  String get secIpAllowLabel => 'Only these networks (CIDR)';

  @override
  String get secIpAllowHelp =>
      'One per line, for example 10.0.0.0/8 or 2001:db8::/32. Leave empty for no restriction. Only students\' requests that need the secure environment are checked; IP addresses are not recorded.';

  @override
  String get secIpAllowInvalid => 'A line is not a valid network range (for example 10.0.0.0/8)';

  @override
  String get sebStrictNonce => 'A short-lived value on every request';

  @override
  String get sebStrictNonceHelp =>
      'Stops fixed or long-replayed SEB headers (for example faked by a browser extension). The value is good for about a minute and can still be replayed within it. Not yet fully tested with a real SEB: try the exam in SEB yourself first.';

  @override
  String get sebStrictNonceTatOff =>
      'Not available while Take a Test also counts: Take a Test only reports what the page says, with no hash to carry the value.';

  @override
  String sebTemplateStartWarn(String url) {
    return 'This template\'s start URL is not this exam\'s page ($url). Students will have to find the exam in their course themselves; set the template\'s start URL to the exam page, or untick \"use the template as it is\".';
  }

  @override
  String get sebGateOutsideNetwork =>
      'You are not connected to the exam-room network. Connect to the classroom network, then select \"Check again\".';

  @override
  String get sebExemptTitle => 'Exempt students';

  @override
  String get sebExemptHelp =>
      'Students on this list do not have to use SEB or Take a Test, for example for a makeup exam or when they cannot install the required software.';

  @override
  String get sebExemptLimits =>
      'Full screen, hidden questions and the watermark still apply; to lift them, add the student to \"Students without limits\".';

  @override
  String get sebExemptAdd => 'Add an exemption';

  @override
  String get sebExemptNone => 'No students to add';

  @override
  String get sebGateTitle => 'This exam needs Safe Exam Browser';

  @override
  String get sebGateBody => 'Install SEB first, then open the exam with the button below.';

  @override
  String get sebOpenInSeb => 'Open in SEB';

  @override
  String get sebGetSeb => 'Get SEB';

  @override
  String get sebGateDownload => 'Download the settings file';

  @override
  String get sebGateRecheck => 'Check again';

  @override
  String get sebLaunchFailed => 'Could not open SEB. Make sure it is installed, or download the settings file and open it with SEB.';

  @override
  String get examSessionEndedTitle => 'The exam is over';

  @override
  String get examSessionEndedBody =>
      'This exam\'s sign-in has ended. Please quit SEB (Safe Exam Browser). In Take a Test, follow the on-screen steps to leave.';

  @override
  String get examSessionQuit => 'Quit SEB';

  @override
  String get examSessionNoPending => 'No submission is pending on this device.';

  @override
  String get examSessionToLogin => 'Back to sign-in';

  @override
  String get examCodeTitle => 'Enter the exam sign-in code';

  @override
  String get examCodeBody =>
      'On your phone or another device where you are signed in to UniCou, open this exam and select \"Get an exam sign-in code\", then enter the 8-character code here within 5 minutes.';

  @override
  String get examCodeLabel => 'Exam sign-in code';

  @override
  String get examCodeWrong => 'The code is wrong or has expired. Please get a new one.';

  @override
  String get examCodeSubmit => 'Sign in to the exam';

  @override
  String get examCodeUseAccount => 'Sign in with my account instead';

  @override
  String get examShortCodeGet => 'Get an exam sign-in code';

  @override
  String get examShortCodeTitle => 'Exam sign-in code';

  @override
  String examShortCodeHelp(int minutes) {
    return 'Enter this code on the exam screen in SEB or Take a Test to sign in. It works once, for $minutes minutes, and only for this exam.';
  }

  @override
  String get examShortCodeDone => 'Done';

  @override
  String get tatTitle => 'Take a Test options';

  @override
  String get tatTextSuggestions => 'Text suggestions';

  @override
  String get tatPrinting => 'Allow printing';

  @override
  String get tatScreenCapture => 'Allow screen capture';

  @override
  String get tatLink => 'Link (to try it yourself)';

  @override
  String get tatOpen => 'Open in Take a Test';

  @override
  String get tatGateBody => 'Open the exam in Take a Test with the button below.';

  @override
  String get tatLaunchFailed => 'Could not open Take a Test. It only works on Windows.';

  @override
  String get tatEventRequired => 'Not using Take a Test';

  @override
  String get tatEventInsecure => 'Take a Test reports the PC is not locked down';

  @override
  String get tatGateTitle => 'This exam needs Take a Test';

  @override
  String get secGateTitle => 'This exam needs a computer';

  @override
  String get secGateNeedComputer => 'This exam cannot be opened on this device. Use a Windows or Mac computer instead.';

  @override
  String get deferredLoadingSecurity => 'Loading exam protection…';

  @override
  String get secMethodEither => 'SEB or Take a Test (student\'s choice)';

  @override
  String get secEitherHelp =>
      'Students may use either Safe Exam Browser or Windows Take a Test; passing either one is enough. This is only as strong as Take a Test, which relies on a single header the page reports: an ordinary browser that adds that header can open the exam. The extra restrictions of the strict level apply to SEB only.';

  @override
  String get tatGateNeedWindows => 'This exam cannot be opened on this device. Use a Windows computer instead.';

  @override
  String get secGateNeedWindowsTitle => 'This exam needs a Windows computer';

  @override
  String examProtectionLabel(String level) {
    return 'Exam protection: $level';
  }

  @override
  String get examProtectionHelp => 'About exam protection';

  @override
  String get examProtectionFull => 'This exam must be taken in a locked exam environment.';

  @override
  String get examProtectionRecords => 'While you answer, your teacher sees a record of:';

  @override
  String get examProtectionOk => 'Got it';

  @override
  String get sebQuitPasswordWarn =>
      'The settings file stores only an unsalted SHA-256 hash of this password (SEB format), which anyone obtaining the file can attempt to guess offline. Do not reuse a password used elsewhere.';

  @override
  String get sebTemplateEncryptionNotKept =>
      'If the uploaded template is password-encrypted, the files students get do not keep that encryption. To encrypt them, set a proctor password under \"Extra restrictions (optional)\".';

  @override
  String get sebOptOpenBook => 'Open book: course announcements can be opened inside SEB';

  @override
  String get sebOptOpenBookHelp =>
      'By default students stay on the exam page inside SEB. With this on, they can also open this course\'s announcements and their attachments (the course materials) inside SEB.';

  @override
  String get sebOptNarrowFilter => 'Allow only the addresses the exam needs';

  @override
  String get sebOptNarrowFilterHelp =>
      'By default every address on this site is allowed. With this on, only the exam page, sign-in, this site\'s API and the app\'s own files (plus the course announcements for an open-book exam) are allowed, along with the other sites listed above. This option has not been verified on a real SEB yet; take the exam yourself in SEB on Windows and macOS before relying on it.';

  @override
  String get sebProctorPasswordLabel => 'Proctor password (encrypts the settings file)';

  @override
  String get sebProctorPasswordHelp =>
      'When set, every .seb settings file handed out is encrypted with this password, and a proctor types it in when students open the file in the exam room; without it the file does not open. Use English letters, digits and common symbols only, at least 4 characters.';

  @override
  String get sebProctorPasswordSet => 'Set. Leave empty to keep it.';

  @override
  String get sebProctorPasswordClear => 'Remove the proctor password';

  @override
  String get sebProctorPasswordInvalid => 'Use at least 4 English letters, digits or common symbols';

  @override
  String get sebLeaveTitle => 'Leave Safe Exam Browser?';

  @override
  String get sebLeaveBody =>
      'Inside SEB only this exam can be used. Leaving closes SEB; to answer again, open the exam in SEB from the exam page.';

  @override
  String get sebLeaveConfirm => 'Leave SEB';

  @override
  String get sebLeavePageTitle => 'Quit Safe Exam Browser';

  @override
  String get sebLeavePageBody => 'Close Safe Exam Browser now. If SEB asks for a quit password, ask your proctor.';

  @override
  String get sebLeaveBackToExam => 'Back to the exam';

  @override
  String get sebOpenBookMaterials => 'Course materials';

  @override
  String get examPageTitle => 'Exam';

  @override
  String get liveExamInProgress => 'Exam in progress';

  @override
  String get liveExamOpen => 'Open exam';

  @override
  String get liveReconnecting => 'Live connection lost, reconnecting…';

  @override
  String get liveRetry => 'Retry';

  @override
  String get examsToday => 'Today\'s exams';

  @override
  String get examsView => 'View';

  @override
  String get examsTitle => 'Exams';

  @override
  String get examsEmpty => 'No exams scheduled';

  @override
  String get errorGoSignIn => 'Sign in';

  @override
  String get drawCountDecrease => 'Draw fewer';

  @override
  String get drawCountIncrease => 'Draw more';

  @override
  String get projectorReconnecting => 'Reconnecting…';

  @override
  String get projectorDisconnected => 'Connection lost';

  @override
  String get projectorRefreshFailed => 'Update failed, retrying';

  @override
  String projectorLastUpdated(String time) {
    return 'Last updated $time';
  }

  @override
  String get peerProjectorResultsLater => 'Rating in progress — the ranking appears after it ends';

  @override
  String peerProjectorMember(int n) {
    return 'Member $n';
  }

  @override
  String get liveProjectorWaiting => 'Waiting for answers…';

  @override
  String get liveProjectorWaitingHint => 'Open UniCou on your phone or laptop, go to this course and answer';

  @override
  String get actUnsavedTitle => 'Unsaved changes';

  @override
  String get actUnsavedMessage => 'What you changed in this question and have not saved will be lost.';

  @override
  String get unsavedChangesMessage => 'Unsaved changes will be lost if you leave. Leave anyway?';

  @override
  String get actDiscard => 'Discard';

  @override
  String get feedbackResetConfirm => 'Restarting will clear all current student feedback and cannot be undone.';

  @override
  String get liveStopConfirmTitle => 'End answering?';

  @override
  String get liveStopConfirmMessage => 'Students can no longer answer once it ends.';

  @override
  String get liveStopDone => 'Answering has ended';

  @override
  String get liveStopUndo => 'Undo (reopen)';

  @override
  String get liveAttendanceRunning => 'Attendance is open';

  @override
  String get liveGoAttendance => 'View';

  @override
  String get projectorTimeUp => 'Time\'s up';

  @override
  String get projectorFullscreen => 'Full screen';

  @override
  String get projectorHintStep => 'Space / → / PageDown: next; ← / PageUp: back';

  @override
  String get projectorHintScroll => 'Space / → / PageDown: scroll down; ← / PageUp: scroll up';

  @override
  String get projectorHintFullscreen => 'F full screen';

  @override
  String get projectorHintExit => 'Esc exit';

  @override
  String get projectorHintLandscape => 'Rotate to landscape for more room';

  @override
  String get projectorScanToJoin => 'Scan to join; the code is filled in for you';

  @override
  String get projectorScanToCheckIn => 'Scan the QR code to check in';

  @override
  String get projectorQrCheckInLabel => 'QR code for the check-in page';

  @override
  String projectorQrJoinLabel(String code) {
    return 'QR code for the join page, join code $code';
  }

  @override
  String get courseCopyTitle => 'Copy course to a new term';

  @override
  String get courseCopyHint => 'Create a new course using this course\'s questions and assignments. This course will not be affected.';

  @override
  String get courseCopyOpen => 'Copy course';

  @override
  String get courseCopyView => 'View copy status';

  @override
  String get courseCopyNewTitle => 'New course name';

  @override
  String get courseCopyStart => 'Start copying';

  @override
  String get courseCopyIncludesTitle => 'Copied to the new course';

  @override
  String get courseCopyIncludesContent => 'Chapters, all questions and exams (with pictures and files)';

  @override
  String get courseCopyIncludesAssignments => 'Assignments: all become drafts with no due date';

  @override
  String get courseCopyIncludesSettings => 'Description and settings, period table, grade weights, learning alert rules';

  @override
  String get courseCopyExcludesTitle => 'Not copied';

  @override
  String get courseCopyExcludesPeople => 'Students, TAs, co-teachers and groups (the join code is new)';

  @override
  String get courseCopyExcludesRecords => 'Answers, grades, attendance, announcements and discussions';

  @override
  String get courseCopyExcludesSchedule => 'Weekly class times, attendance schedules, auto-dated chapters';

  @override
  String get courseCopyExcludesSeb => 'Exam security settings (Safe Exam Browser and so on): set them up again';

  @override
  String get courseCopyCrossSchool => 'This course belongs to another school, so it cannot be copied into yours.';

  @override
  String get courseCopyRunning => 'Copying the course…';

  @override
  String get courseCopyRunningHint => 'Copying will continue if you close this window. Do not quit or reload UniCou until it completes.';

  @override
  String courseCopyFiles(int done, int total) {
    return 'Copying files: $done / $total';
  }

  @override
  String get courseCopyInterrupted => 'The copy was interrupted before it finished.';

  @override
  String get courseCopyResumeHint => 'Continuing will resume from the previous progress and will not create a second course.';

  @override
  String get courseCopyResume => 'Continue';

  @override
  String get courseCopyAbandon => 'Discard this copy';

  @override
  String courseCopyDone(String title) {
    return 'Created the new course \"$title\"';
  }

  @override
  String courseCopyCounts(int folders, int activities, int assignments, int files) {
    return 'Chapters: $folders, questions: $activities, assignments: $assignments, files: $files';
  }

  @override
  String get courseCopyNext => 'Next, invite students, set class times, and give assignments a due date before publishing them.';

  @override
  String courseCopySebWarning(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: 'Exam security settings were not copied for $n exams. Set them up again in the new course before the exam.',
      one: 'Exam security settings were not copied for 1 exam. Set them up again in the new course before the exam.',
    );
    return '$_temp0';
  }

  @override
  String courseCopyFilesMissing(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n files could not be found and were not copied.',
      one: '1 file could not be found and was not copied.',
    );
    return '$_temp0 Check question pictures and assignment files in the new course.';
  }

  @override
  String get courseCopyGo => 'Open the new course';

  @override
  String get itemAnalysisTitle => 'Item quality check';

  @override
  String get itemAnalysisStillOpen => 'This question is still open. End answering to see the question check-up.';

  @override
  String get itemAnalysisSettling => 'The results are being finalized. Reload in a moment.';

  @override
  String get itemAnalysisNotClosed =>
      'This question has no finished round yet. Results appear here after it has been opened and answering has ended.';

  @override
  String get itemAnalysisNoItems => 'This question has no items.';

  @override
  String itemAnalysisToCheck(int n, int total) {
    return 'Questions to check: $n of $total';
  }

  @override
  String get itemAnalysisAllFine => 'No questions need checking';

  @override
  String get itemAnalysisCannotJudge => 'No question can be judged yet';

  @override
  String itemAnalysisBasis(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n respondents', one: '1 respondent');
    return 'Checked automatically from the answers of $_temp0. Use your own judgment.';
  }

  @override
  String itemAnalysisTooFewItems(int n) {
    return 'Questions with too few answers: $n.';
  }

  @override
  String itemAnalysisFilterFlagged(int n) {
    return 'To check ($n)';
  }

  @override
  String itemCorrectRate(String rate, int total, int correct) {
    return '$rate correct ($correct of $total)';
  }

  @override
  String get itemFlagMiskey => 'The answer key may be wrong';

  @override
  String get itemFlagMiskeyWhy => 'Students who did well overall mostly chose a different option. Check the key.';

  @override
  String get itemFlagNegative => 'Stronger students got it wrong more often';

  @override
  String get itemFlagNegativeWhy =>
      'Those who did well on the other questions did worse here than those who did poorly. The wording may mislead, or the key may be off.';

  @override
  String get itemFlagTooHard => 'High difficulty: fewer than 30% answered correctly';

  @override
  String get itemFlagTooHardWhy =>
      'The content may not have been covered sufficiently, or the wording may be unclear. Consider reviewing it in class.';

  @override
  String get itemFlagLow => 'Does not distinguish levels of understanding';

  @override
  String get itemFlagLowWhy => 'Students who did well and poorly on the other questions answered this one about equally well.';

  @override
  String get itemFlagUnused => 'A wrong option is almost never chosen';

  @override
  String get itemFlagUnusedWhy => 'Under 5% picked it, so it does nothing. Replace it with a more tempting wrong answer.';

  @override
  String get itemFlagTooEasy => 'Too easy: over 90% got it right';

  @override
  String get itemFlagTooEasyWhy => 'Fine for confirming a basic idea; make it harder if you want to see who really understands.';

  @override
  String get itemNoProblem => 'No problems found';

  @override
  String itemInsufficient(int min, int n) {
    return 'Too few answers to judge: $min are needed and this question has $n.';
  }

  @override
  String get itemNotScored => 'This question has no correct answer set, so it is not judged.';

  @override
  String itemDistributionHidden(int min, int n) {
    return 'The answer breakdown is hidden below $min respondents (now $n).';
  }

  @override
  String itemNoCompareRespondents(int min, int n) {
    return 'Strong and weak students cannot be compared yet: $min respondents are needed, there are $n.';
  }

  @override
  String itemNoCompareItems(int min) {
    return 'Strong and weak students cannot be compared: grouping uses the other questions, so each person needs at least $min questions with a correct answer.';
  }

  @override
  String get itemNoCompareSpread => 'Strong and weak students cannot be compared: everyone scored the same on the other questions.';

  @override
  String get itemShowDetail => 'View response details';

  @override
  String get itemHideDetail => 'Hide response details';

  @override
  String itemGroupsExplained(int n) {
    return 'Strong and weak groups: the $n who did best and the $n who did worst on the other questions.';
  }

  @override
  String itemGroupsUpperHigher(int points) {
    return 'The strong group was $points percentage points more often correct than the weak group.';
  }

  @override
  String itemGroupsUpperLower(int points) {
    return 'The strong group was $points percentage points less often correct than the weak group.';
  }

  @override
  String get itemGroupsSame => 'The strong and weak groups were equally often correct.';

  @override
  String get itemMultiShares => 'Several options can be chosen, so the shares can add up to more than 100%.';

  @override
  String itemOptionNumber(int n) {
    return 'Option $n';
  }

  @override
  String get itemCorrectOption => 'Correct answer';

  @override
  String itemOptionShare(String rate, int n) {
    return 'Chosen by $rate ($n)';
  }

  @override
  String itemOptionGroups(String upper, String lower) {
    return 'Strong group $upper, weak group $lower';
  }

  @override
  String get itemOptionMiskey => 'The strong group chose this over the correct answer';

  @override
  String get itemOptionAttractsStrong => 'This wrong option draws the strong group more than the weak group';

  @override
  String get itemOptionUnused => 'Very rarely selected';

  @override
  String itemBlank(int n) {
    return 'Left blank: $n';
  }

  @override
  String itemOther(int n) {
    return 'Chose \"Other\": $n';
  }

  @override
  String inviteExpiresOn(String date) {
    return 'Invitation valid until $date';
  }

  @override
  String inviteExpiringOn(String date) {
    return 'Expiring soon: invitation ends $date';
  }

  @override
  String inviteExpiredOn(String date) {
    return 'Invitation expired on $date';
  }

  @override
  String get inviteRenew => 'Renew invitation';

  @override
  String get inviteRenewAll => 'Renew all invitations';

  @override
  String inviteExpiringSummary(int n, int days) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n invitations expire', one: '1 invitation expires');
    return '$_temp0 within $days days. Members who have not claimed theirs by then are removed from the roster.';
  }

  @override
  String inviteRenewed(int n, String date) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n invitations renewed', one: '1 invitation renewed');
    return '$_temp0, valid until $date.';
  }

  @override
  String inviteRenewActivated(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n people have already signed in',
      one: '1 person has already signed in',
    );
    return '$_temp0; nothing to renew.';
  }

  @override
  String inviteRenewFailed(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n invitations', one: '1 invitation');
    return '$_temp0 could not be renewed: the account service no longer has them. Import them again after they lapse.';
  }

  @override
  String get inviteRenewNone => 'No invitations are waiting to be claimed.';

  @override
  String get studentNoStateClaimed => 'Self-entered ID, not confirmed';

  @override
  String get studentNoStateConflict => 'ID conflict';

  @override
  String studentNoConflictsSummary(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n students have conflicting student IDs. Check whose they are.',
      one: '1 student has a conflicting student ID. Check whose it is.',
      zero: 'All student ID conflicts are settled.',
    );
    return '$_temp0';
  }

  @override
  String get studentNoConflictsOnly => 'Show ID conflicts only';

  @override
  String get rosterFilterAll => 'Show all';

  @override
  String get studentNoConfirm => 'Confirm this ID';

  @override
  String get studentNoChange => 'Change ID';

  @override
  String get studentNoSet => 'Set student ID';

  @override
  String get studentNoClear => 'Clear ID';

  @override
  String studentNoTakenAtJoin(String no) {
    return 'Joined with $no, an ID already in use';
  }

  @override
  String get studentNoTakenDismiss => 'Dismiss the conflict';

  @override
  String studentNoTakenDismissMessage(String name, String no) {
    return 'Leave \"$name\" without a student ID and stop showing that $no was already in use? You can still set an ID later.';
  }

  @override
  String studentNoConfirmMessage(String name, String no) {
    return 'Confirm that student ID $no belongs to \"$name\"? Anyone else with the same self-entered or conflicting ID loses it.';
  }

  @override
  String studentNoClearMessage(String name) {
    return 'Clear the student ID of \"$name\"? You can enter another one later.';
  }

  @override
  String get studentNoSaved => 'Student ID updated';

  @override
  String importStudentNoConflicts(int n) {
    return 'ID conflicts $n';
  }

  @override
  String get importConflictsNote =>
      'Rows with an ID conflict are still imported. Both sides are marked \"ID conflict\" on the roster, where you can settle whose ID it is.';

  @override
  String importClaimConflict(String name) {
    return 'Same student ID that \"$name\" entered';
  }

  @override
  String importConflictsDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students\' IDs match', one: '1 student\'s ID matches');
    return '$_temp0 one a student entered. Check them on the roster.';
  }

  @override
  String get dupTag => 'Possible duplicate: details';

  @override
  String get dupTitle => 'Possible duplicate accounts';

  @override
  String dupIntro(String name, String email) {
    return 'These accounts may belong to the same person as \"$name\" ($email). This is only a guess; UniCou changes nothing by itself.';
  }

  @override
  String get dupReasonStudentNo => 'Same student ID';

  @override
  String get dupReasonName => 'Same name, and at least one has no student ID (they may simply be two people with one name)';

  @override
  String get dupActivated => 'Signed in';

  @override
  String dupAdviceRemoveSelfJoined(String email) {
    return 'This one joined with the join code; $email is a roster invitation nobody has claimed yet. After confirming with the student that both are theirs, ask them to sign in with $email to claim it, then merge the two accounts themselves. You can also just remove this self-joined account, but without a merge its records in this course do not move over.';
  }

  @override
  String dupAdviceTwinActivated(String email) {
    return 'This invitation is unclaimed while $email is already in use. If that account joined with the join code, open the details on its row.';
  }

  @override
  String get dupAdviceBothActivated =>
      'Both accounts have signed in. After confirming with the student that both are theirs, ask them to merge the two accounts. Removing one does not move its records to the other.';

  @override
  String get dupAdviceCheck =>
      'Ask the student which address they use. If both are theirs, they can merge them once the invitation is claimed; removing an account does not move its records to the other.';

  @override
  String get dupRemoveSelfJoined => 'Remove this self-joined account';

  @override
  String get dupAccountCenter =>
      'The student merges the accounts themselves in the account center. Attendance and grades are combined; where both have the same record, the school-email account\'s is kept and the other is deleted for good. Accounts that are staff and student in the same course cannot be merged.';

  @override
  String get dupCopyAccountCenter => 'Copy account center link';

  @override
  String mergeRefused(String date, String reason) {
    return 'Account merge did not go through ($date): $reason';
  }

  @override
  String get mergeRefusedRole => 'In one course, one account is a teacher or TA and the other a student, so they cannot be merged.';

  @override
  String get mergeRefusedBusy =>
      'A course had attendance or a question running, or an exam window was still to come. The student can try again afterwards.';

  @override
  String get mergeRefusedSuspended =>
      'These two accounts cannot be merged at the moment. The student should contact a UniCou administrator.';

  @override
  String get mergeRefusedOther => 'The merge was not accepted. The student can start it again.';

  @override
  String get joinStudentNo => 'Student ID';

  @override
  String get joinStudentNoHelp => 'The teacher matches the roster by student ID. Enter the student ID issued by your school.';

  @override
  String get claimTitle => 'Check your student ID first';

  @override
  String claimCheck(String no) {
    return 'The class list already has an unclaimed invitation for student ID \"$no\". A typo can match someone else\'s invitation, so first make sure this ID is yours.';
  }

  @override
  String get claimCheckNoNumber =>
      'The class list already has an unclaimed invitation for your student ID. First make sure the ID on your account is right.';

  @override
  String claimSignIn(String domain) {
    return 'If the ID is right: sign out, then sign in with your school address ending in @$domain. You get into the course without a join code.';
  }

  @override
  String get claimSignInNoDomain =>
      'If the ID is right: sign out, then sign in with your school address. You get into the course without a join code.';

  @override
  String get claimAskTeacher =>
      'If you do not have access to this email address, or the course still does not appear after sign-in, contact the teacher.';

  @override
  String get claimEdit => 'Back to check the ID';

  @override
  String get claimSignOut => 'Sign out and use my school address';

  @override
  String get actMisconceptionToggle => 'Tag the misconception behind wrong options (optional)';

  @override
  String get actMisconceptionHint =>
      'Note what a student choosing this answer has probably misunderstood; the question check-up counts it. Only teachers and TAs see this.';

  @override
  String get actTeacherNote => 'Marking reference (students never see it)';

  @override
  String actMisconceptionLabel(String letter) {
    return 'Misconception behind option $letter';
  }

  @override
  String qimpMisconceptions(String list) {
    return 'Misconceptions: $list';
  }

  @override
  String get qimpFieldMisconception => 'Misconception';

  @override
  String get misconTitle => 'Most common misconceptions';

  @override
  String misconShare(int n, String rate, int total) {
    return '$n of $total ($rate) chose an answer showing it';
  }

  @override
  String misconWhere(String list) {
    return 'Seen in $list';
  }

  @override
  String misconTooFew(int min) {
    return 'Misconceptions are tagged, but fewer than $min people answered, so they are not counted yet.';
  }

  @override
  String get misconNobody => 'Nobody chose an answer tagged with a misconception.';

  @override
  String itemOptionMisconception(String label) {
    return 'Misconception: $label';
  }

  @override
  String get v_activities_validation_misconceptionTooLong => 'A misconception can be at most 60 characters';

  @override
  String get v_activities_validation_teacherNoteTooLong => 'A marking reference can be at most 2000 characters';

  @override
  String get v_activities_validation_teacherNoteInvalid => 'The marking reference has characters that cannot be saved';

  @override
  String get v_activities_validation_sectionTooLong => 'A part heading can be at most 100 characters';

  @override
  String get v_activities_validation_sectionInvalid => 'A part heading is one line, without line breaks or control characters';

  @override
  String get v_activities_validation_sectionKind => 'Only exams and question sets can have parts';

  @override
  String get v_activities_validation_misconceptionInvalid => 'A misconception cannot contain line breaks or control characters';

  @override
  String get v_qimport_validation_misconceptionTooLong => 'A misconception can be at most 60 characters';

  @override
  String get v_qimport_validation_misconceptionInvalid => 'A misconception cannot contain line breaks or control characters';

  @override
  String get v_qimport_validation_misconceptionNoOption => 'A misconception is filled in but its option is blank';

  @override
  String get wrongConcentrated => 'Wrong in the same way: worth teaching again';

  @override
  String wrongConcentratedWhy(String rate, String option) {
    return '$rate of those who got it wrong chose the same answer, \"$option\". They probably share one misunderstanding.';
  }

  @override
  String get wrongScattered => 'Wrong in different ways: review the basics first';

  @override
  String get wrongScatteredWhy =>
      'Those who got it wrong are spread across the answers, so the groundwork this question needs may not be solid yet.';

  @override
  String qualityLongestKey(String letter) {
    return 'The correct answer ($letter) is much longer than the others, so students may guess it from its length.';
  }

  @override
  String qualitySimilar(String a, String b) {
    return 'Options $a and $b are practically the same.';
  }

  @override
  String get qualityIgnorable => 'This is a notice only and does not affect saving or use.';

  @override
  String qimpWarned(int n) {
    return '$n with notices';
  }

  @override
  String get memberAuditing => 'Auditing';

  @override
  String get memberAddAuditing => 'Add as an auditor (can take part, not graded)';

  @override
  String get gradeAuditing => 'You are auditing this course, so there is no course grade.';

  @override
  String get importFrozen => 'The official roster is frozen, so no students can be imported. Ask the course teacher to unfreeze it first.';

  @override
  String importPromotes(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count auditors are in this file and will become enrolled students.',
      one: '1 auditor is in this file and will become an enrolled student.',
    );
    return '$_temp0';
  }

  @override
  String importPromoted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count auditors became enrolled students',
      one: '1 auditor became an enrolled student',
    );
    return '$_temp0';
  }

  @override
  String importMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count current students are not in this file',
      one: '1 current student is not in this file',
    );
    return '$_temp0';
  }

  @override
  String get importMissingNote => 'Importing removes nobody. Remove the ones who dropped the course yourself.';

  @override
  String get enrolTitle => 'Add/drop reconciliation';

  @override
  String get enrolRoster => 'Official roster';

  @override
  String get enrolFreeze => 'Freeze the roster';

  @override
  String get enrolUnfreeze => 'Unfreeze';

  @override
  String enrolFreezeConfirm(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count students count', one: '1 student counts');
    return '$_temp0 toward grades now. While frozen, enrolled students cannot be added or removed and auditing cannot be switched; people joining with the course code become auditors. A course teacher can unfreeze it.';
  }

  @override
  String get enrolUnfreezeConfirm => 'The roster and the grade denominator can change again. Unfreezing is recorded.';

  @override
  String enrolNotFrozen(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count students count', one: '1 student counts');
    return 'Not frozen. $_temp0 toward grades.';
  }

  @override
  String enrolFrozen(String time, String name, int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count students', one: '1 student');
    return 'Frozen $time by $name with $_temp0.';
  }

  @override
  String enrolFreezeHistory(String frozenAt, String frozenBy, String unfrozenAt, String unfrozenBy) {
    return 'History: frozen $frozenAt by $frozenBy, unfrozen $unfrozenAt by $unfrozenBy.';
  }

  @override
  String get enrolDiffs => 'Roster difference reports';

  @override
  String get enrolNoDiffs => 'Changes from roster imports and school syncs appear here.';

  @override
  String get enrolSourceImport => 'Import';

  @override
  String get enrolSourceSync => 'School sync';

  @override
  String get enrolNotApplied => 'Not applied (roster frozen)';

  @override
  String enrolDiffCounts(int added, int removed, int missing) {
    return 'Added $added · Dropped $removed · Not listed $missing';
  }

  @override
  String get enrolAdded => 'Added';

  @override
  String get enrolRemoved => 'Dropped';

  @override
  String get enrolMissing => 'Not listed (not removed)';

  @override
  String get enrolAuditors => 'Auditors';

  @override
  String get enrolAuditorsNote =>
      'Switched-on students are auditors: they can answer, check in and submit, but are not graded or counted in any score statistic.';

  @override
  String enrolWithdrawn(int count) {
    return 'Withdrawn ($count)';
  }

  @override
  String get enrolNoWithdrawn => 'Nobody has withdrawn. Their records are kept when they do.';

  @override
  String get gbTitle => 'Fill the school gradebook';

  @override
  String get gbIntro =>
      'Upload the Excel gradebook (.xlsx) from your school, then choose the student ID column and the columns to fill. Scores are matched by student ID and everything else stays as it is. Read the check report before downloading.';

  @override
  String get gbPick => 'Choose an .xlsx file';

  @override
  String get gbSheet => 'Sheet';

  @override
  String get gbHeaderRow => 'Header row';

  @override
  String get gbNoHeader => 'No header row';

  @override
  String gbRowOption(int row, String preview) {
    return 'Row $row: $preview';
  }

  @override
  String get gbIdColumn => 'Student ID column';

  @override
  String get gbFills => 'Scores to fill in';

  @override
  String get gbScore => 'Score';

  @override
  String get gbIntoColumn => 'Into column';

  @override
  String get gbAddFill => 'Add a column';

  @override
  String get gbRemoveFill => 'Remove';

  @override
  String get gbCheck => 'Check before filling';

  @override
  String get gbReport => 'Check report';

  @override
  String gbSummary(int students, int changes, int issues) {
    String _temp0 = intl.Intl.pluralLogic(students, locale: localeName, other: '$students students', one: '1 student');
    String _temp1 = intl.Intl.pluralLogic(changes, locale: localeName, other: '$changes cells', one: '1 cell');
    String _temp2 = intl.Intl.pluralLogic(issues, locale: localeName, other: '$issues things', one: '1 thing');
    return '$_temp0 in the file, $_temp1 to fill, $_temp2 to look at.';
  }

  @override
  String get gbMissingScore => 'Missing score (left as is)';

  @override
  String get gbDuplicate => 'Duplicate student ID';

  @override
  String get gbWithdrawn => 'Withdrawn';

  @override
  String get gbOutOfRange => 'Outside 0–100';

  @override
  String get gbNotSubmitted => 'Some items have not been submitted';

  @override
  String get gbFormula => 'Cell holds a formula (not overwritten)';

  @override
  String get gbUnknown => 'Student ID not in this course';

  @override
  String get gbAuditor => 'Auditor (not filled)';

  @override
  String get gbNotInFile => 'Course student not in the file';

  @override
  String get gbConflictHelp =>
      'Two or more students in the course use this student ID, so there is no telling whose score it is and the row is not filled. Settle the ID conflict in the roster, then run the check again.';

  @override
  String get gbOtherIssue => 'Other items';

  @override
  String gbSourceComponent(String title) {
    return 'Grade component: $title';
  }

  @override
  String gbSourceExam(String title) {
    return 'Exam: $title';
  }

  @override
  String gbSourceHomework(String title) {
    return 'Assignment: $title';
  }

  @override
  String gbCellAt(String cell) {
    return 'At $cell';
  }

  @override
  String gbRow(int row) {
    return 'row $row';
  }

  @override
  String gbChanges(int count) {
    return 'Cells to be filled ($count)';
  }

  @override
  String get gbEmptyCell => 'empty';

  @override
  String get gbDownload => 'Download the filled file';

  @override
  String get layoutTitle => 'School export format';

  @override
  String get layoutSaved => 'Export format saved';

  @override
  String get layoutTextColumn => 'Fixed text column';

  @override
  String get layoutGoneColumn => 'Column that no longer exists (exported empty)';

  @override
  String get layoutHeading => 'Column heading';

  @override
  String get layoutTextValue => 'Text on every row';

  @override
  String get layoutRemoveColumn => 'Remove column';

  @override
  String get layoutAddColumn => 'Add a column';

  @override
  String get layoutEncoding => 'CSV encoding';

  @override
  String get layoutEncodingNote => 'CSV only; xlsx is always Unicode.';

  @override
  String get layoutUtf8Bom => 'UTF-8 with BOM (opens in Excel)';

  @override
  String get layoutUtf8 => 'UTF-8 without BOM';

  @override
  String get layoutBig5 => 'Big5 (older school systems)';

  @override
  String get layoutHeaderRow => 'Include the header row';

  @override
  String get layoutScope => 'Save for';

  @override
  String get layoutScopeMine => 'Only me';

  @override
  String get layoutScopeCourse => 'The whole course staff';

  @override
  String get layoutSave => 'Save format';

  @override
  String get layoutExport => 'Export with this format';

  @override
  String layoutUnencodable(String chars) {
    return 'Big5 cannot hold these characters; the file has \"?\" instead: $chars';
  }

  @override
  String get err_roster_errFrozen => 'The official roster is frozen. A course teacher has to unfreeze it before it can change.';

  @override
  String get err_grades_errGradebookUnreadable =>
      'This gradebook cannot be read. Use an .xlsx file without macros and of a reasonable size.';

  @override
  String get err_grades_errReportStale => 'Scores or the roster changed after the check. Run the check again.';

  @override
  String get v_roster_validation_auditing => 'The roster is frozen: you can only add an auditor';

  @override
  String get v_exports_validation_column => 'Unknown column';

  @override
  String get v_exports_validation_columnTitle => 'The column heading is too long';

  @override
  String get v_exports_validation_columnValue => 'The fixed text is too long';

  @override
  String get v_exports_validation_noColumns => 'Keep at least one column';

  @override
  String get v_exports_validation_tooManyColumns => 'Too many columns';

  @override
  String get v_exports_validation_encoding => 'Unsupported encoding';

  @override
  String get v_exports_validation_scope => 'Choose who the format is for';

  @override
  String get v_exports_validation_layoutUnsupported => 'This export has no custom format';

  @override
  String get v_gradebook_validation_column => 'Not a valid column';

  @override
  String get v_gradebook_validation_source => 'Unknown score';

  @override
  String get v_gradebook_validation_noFills => 'Fill at least one column';

  @override
  String get v_gradebook_validation_tooManyFills => 'At most 20 columns at a time';

  @override
  String get v_gradebook_validation_columnTwice => 'A column can only be filled once';

  @override
  String get v_gradebook_validation_idColumn => 'Scores cannot go into the student ID column';

  @override
  String get v_gradebook_validation_file => 'Choose an .xlsx file';

  @override
  String get v_gradebook_validation_digest => 'Run the check again';

  @override
  String get v_gradebook_validation_sheet => 'No such sheet';

  @override
  String get v_gradebook_validation_sourceGone => 'That score no longer exists';

  @override
  String get onboardingTitle => 'Your first course in three steps';

  @override
  String get onboardingStepRoster => 'Import your roster';

  @override
  String get onboardingStepRosterHint => 'In the course\'s Students & grades, open Student roster and import a file or paste the list.';

  @override
  String get onboardingStepClass => 'Run your first class';

  @override
  String get onboardingStepClassHint => 'Take attendance or ask a quick question in In class, or prepare questions first in Assessment.';

  @override
  String get onboardingStepExport => 'Export grades';

  @override
  String get onboardingStepExportHint => 'In Students & grades, open Exports and download CSV or Excel.';

  @override
  String get onboardingGo => 'Open';

  @override
  String get onboardingHide => 'Hide this guide';

  @override
  String get onboardingShow => 'Getting started guide';

  @override
  String get sampleCreate => 'Create a sample course';

  @override
  String get sampleCreateHint => 'The sample course contains no student data and can be deleted after viewing.';

  @override
  String get sampleBanner => 'This is a sample course. Nobody is enrolled.';

  @override
  String get sampleDelete => 'Delete sample';

  @override
  String get sampleDeleteConfirmTitle => 'Delete the sample course?';

  @override
  String get sampleDeleteConfirm => 'Its sample roll call, questions and exam go with it. You can create it again later.';

  @override
  String get sampleDeleted => 'Sample course deleted';

  @override
  String get faqTitle => 'Frequently asked questions for teachers';

  @override
  String get faqJoinQ => 'How do students join my course?';

  @override
  String get faqJoinA =>
      'Select \"Invite students\" in the course and provide the join code, or import the roster under \"Students & grades\", \"Student roster\". Importing does not send email, so students must sign in with the address on the roster. An invitation is valid for 90 days and is extended while the course is being taught.';

  @override
  String get faqZuvioQ => 'Can I import my Zuvio data?';

  @override
  String get faqZuvioA =>
      'Questions, yes. Download each question\'s data from its More menu in Zuvio, then open the Question bank under Assessment and select all the files at once in the import. Single choice, multiple choice and open-answer questions are supported; check the correct answers before importing. Rosters can be imported on the web from Excel, CSV or Zuvio\'s attendance file, or pasted. Past answers and attendance cannot be imported, so download them before Zuvio closes.';

  @override
  String get faqAppQ => 'Do students have to install an app?';

  @override
  String get faqAppA => 'No. They can check in and answer in their phone\'s browser.';

  @override
  String get faqProxyQ => 'How do I make it harder to check in for a friend?';

  @override
  String get faqProxyA =>
      'A quick roll call can require a code that changes every 10 seconds, or use a GPS roll call limited to the classroom. Both make it harder; neither prevents it completely.';

  @override
  String get faqGpsQ => 'How long are students\' locations kept?';

  @override
  String get faqGpsA => 'The coordinates of a roll call are cleared 30 days after it ends. The attendance results stay.';

  @override
  String get faqExportQ => 'How do I export grades?';

  @override
  String get faqExportA =>
      'Open Exports from the course\'s Students & grades: attendance, grade summary, answers and course grades. Exam scores are exported from that exam\'s statistics page. Files are CSV or Excel and are kept for 7 days.';

  @override
  String get faqDeleteQ => 'Is the data gone when I delete a course?';

  @override
  String get faqDeleteA =>
      'The primary teacher can delete a course in its Settings, and it cannot be undone. The course disappears from the screen, but students\' answers, grades, attendance and uploaded files remain in the system. UniCou currently has no function that erases them permanently.';

  @override
  String get faqContactTitle => 'Contact support';

  @override
  String get faqContactNone => 'No support email has been provided for this service. Contact your school or organization administrator.';

  @override
  String get dataBadge => 'No third-party AI models';

  @override
  String get dataDialogTitle => 'How student data is handled';

  @override
  String get dataDialogNoAi =>
      'UniCou\'s software does not send answers, rosters or grades to any AI model service. Data goes to an AI app only when a user connects that app themselves; if a teacher connects one and ticks it, that can include students\' names, student numbers, answers and grades.';

  @override
  String get dataDialogHosting =>
      'Text data such as accounts, rosters, answers and grades is stored in a database hosted by Neon, in a data center outside Taiwan. Uploaded files and classes in progress are stored on Cloudflare, which may be inside or outside Taiwan. The CycleUni Account handles sign-in; sign-in, push notifications and error reporting may use third-party services such as Google, Apple and Sentry.';

  @override
  String dataDialogAnalytics(String names) {
    return 'UniCou also uses analytics ($names). It receives usage records, handled under that service\'s own terms.';
  }

  @override
  String get dataDialogPack => 'For the full list of services and retention periods, ask your school\'s administrator for the review pack.';

  @override
  String get dataDialogClose => 'Close';

  @override
  String get err_courses_errNotSample => 'This is not a sample course';

  @override
  String get err_courses_errSampleHasMembers => 'Others have joined this sample course; use Delete course in its settings instead';

  @override
  String legalHelp(String email) {
    return 'If a document cannot be opened, email $email.';
  }

  @override
  String get legalHelpNoContact => 'Cannot open a document? Tell the school or organization that runs this site.';

  @override
  String get legalUnavailable => 'This document cannot be opened at this time. Try again later or contact the administrator.';

  @override
  String get outboxExamWaiting =>
      'Waiting to send: your answers are saved on this device and will be submitted when you are back online. If they arrive after the exam time, they may not count.';

  @override
  String get outboxAnswerWaiting =>
      'Waiting to send: your answer is saved on this device and will be sent when you are back online. If it arrives after the time is up, it may not count.';

  @override
  String get outboxCheckInWaiting =>
      'Waiting to send: you are not checked in yet. It will be sent again when you are back online, and counts from when the server receives it, so it may show as late or absent.';

  @override
  String get outboxSending => 'Sending…';

  @override
  String get outboxExamDelivered => 'Exam submitted';

  @override
  String get outboxAnswerDelivered => 'Answer submitted';

  @override
  String get outboxCheckInDelivered => 'Check-in complete';

  @override
  String outboxExamRefused(String reason) {
    return 'Exam submission failed: $reason. The server has not received this exam. Contact your teacher.';
  }

  @override
  String outboxAnswerRefused(String reason) {
    return 'Answer submission failed: $reason. Contact your teacher to confirm.';
  }

  @override
  String outboxCheckInRefused(String reason) {
    return 'Check-in failed: $reason. Contact your teacher if needed.';
  }

  @override
  String outboxUnverified(String reason) {
    return 'Could not confirm it arrived: $reason. Check with your teacher.';
  }

  @override
  String get outboxExamReopened =>
      'Your exam time was reopened, so the submission that was waiting was not sent. Check your answers and submit again.';

  @override
  String get outboxReset => 'The teacher reset this question; the answer that was waiting will not be sent.';

  @override
  String get outboxCodeExpiredReason => 'the code expired before it could be sent';

  @override
  String get outboxPeerWaiting =>
      'Waiting to submit: the rating is saved on this device and will be submitted when the connection is restored. Ratings received after answering ends may not count.';

  @override
  String get outboxPeerDelivered => 'Your rating was sent';

  @override
  String outboxPeerRefused(String reason) {
    return 'Rating submission failed: $reason. Contact your teacher.';
  }

  @override
  String get outboxRetryNow => 'Send now';

  @override
  String get outboxDismiss => 'Close';

  @override
  String get learnSure => 'Sure';

  @override
  String get learnUnsure => 'Not sure';

  @override
  String get learnGuess => 'Guessing';

  @override
  String get learnConfidenceAsk => 'How sure are you?';

  @override
  String get learnDiscussTitle => 'Discuss with someone next to you';

  @override
  String get learnDiscussHint => 'Explain why you chose it. You can vote again when the countdown ends.';

  @override
  String get learnRevoteHint => 'Second vote: change your answer or keep it, then send it again';

  @override
  String get learnSubmitSecond => 'Send second vote';

  @override
  String get learnRevoteOpen => 'Second vote is open';

  @override
  String learnYouSaid(String level) {
    return 'You said: $level';
  }

  @override
  String get learnNoteSureRight => 'You were sure, and you were right.';

  @override
  String get learnNoteSureWrong =>
      'You were sure but wrong. These are the ones that stick once corrected: compare the answer with what you thought, and look again tomorrow.';

  @override
  String get learnNoteUnsureRight => 'Right, though you weren\'t sure. Another look in a few days will settle it.';

  @override
  String get learnNoteUnsureWrong => 'Not there yet. Have a look at the answer.';

  @override
  String get learnMine => 'My confidence record';

  @override
  String get learnClassTitle => 'Class calibration';

  @override
  String get learnHistoryOff => 'This course does not let students look back at past answers.';

  @override
  String get learnNoData => 'No answers with a confidence level yet.';

  @override
  String get learnTooFew => 'Too few answers to show a pattern yet.';

  @override
  String learnLevelRight(String level, int percent, int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count answers', one: '1 answer');
    return '\"$level\": right $percent% of the time ($_temp0)';
  }

  @override
  String get learnOverconfidentTitle => 'Concepts answered wrongly with confidence';

  @override
  String get learnOverconfidentNone => 'No question stands out so far.';

  @override
  String learnSureWrongShare(int percent) {
    return '$percent% sure but wrong';
  }

  @override
  String get learnReviewTitle => 'Recommended for review';

  @override
  String get learnReviewSureWrong => 'Sure but wrong';

  @override
  String get learnReviewUnsureRight => 'Right but unsure';

  @override
  String learnReviewDue(String date) {
    return 'Review from $date';
  }

  @override
  String get learnPanelTitle => 'Peer instruction';

  @override
  String get learnCollect => 'Ask how sure';

  @override
  String get learnTransferLink => 'Link a follow-up question';

  @override
  String learnTransferLinked(String title) {
    return 'Follow-up: $title';
  }

  @override
  String get learnTransferRemove => 'Unlink';

  @override
  String get learnTransferPick => 'Pick a question on the same idea';

  @override
  String get learnTransferNone => 'No question is available. Create a choice question that is ready to open in the question bank first.';

  @override
  String get learnTransferMixed => 'The two questions differ in anonymity, so they are not compared.';

  @override
  String get learnStartDiscussion => 'Start discussion, then hold a second vote';

  @override
  String learnMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String get learnDiscussing => 'Discussing';

  @override
  String get learnEndDiscussion => 'Open the second vote now';

  @override
  String learnRevoted(int count) {
    return 'Second vote: $count voted again';
  }

  @override
  String get learnPushAndEnd => 'End this question without revealing the correct answer and open the follow-up';

  @override
  String get learnPush => 'Open the follow-up question';

  @override
  String get learnSuppressed => 'Too few anonymous answers to show a breakdown.';

  @override
  String get learnVerdictUnderstood => 'Most of the class understands. You can move to the next question';

  @override
  String get learnVerdictDiscuss => 'Under 70% right: discuss and vote again';

  @override
  String get learnVerdictAfter => 'Understood after discussion';

  @override
  String get learnVerdictNot => 'Still not understood after discussion: re-teaching is recommended';

  @override
  String get learnVerdictFew => 'Too few answers to tell';

  @override
  String get learnRoundsHeader => 'First → second';

  @override
  String learnTransitions(int gained, int lost, int kept, int stuck) {
    return 'Wrong→right $gained, right→wrong $lost, stayed right $kept, stayed wrong $stuck';
  }

  @override
  String learnQuadrants(int sureWrong, int sureRight, int unsureRight, int unsureWrong) {
    return 'Sure but wrong $sureWrong (teach first) · sure and right $sureRight · unsure but right $unsureRight · unsure and wrong $unsureWrong';
  }

  @override
  String learnTransferMatched(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'Same $count students', one: 'Same 1 student');
    return '$_temp0';
  }

  @override
  String learnStageFirst(int percent) {
    return 'first vote $percent% right';
  }

  @override
  String learnStageSecond(int percent) {
    return 'second vote $percent%';
  }

  @override
  String learnStageTransfer(int percent) {
    return 'follow-up $percent%';
  }

  @override
  String learnConformity(int wrong, int base) {
    return 'Copying risk: $wrong of the $base who were right the second time missed the follow-up';
  }

  @override
  String get err_live_errDiscussing => 'Discussion time: wait for the second vote';

  @override
  String get err_learning_errNotSupported => 'Only a single choice question answered individually can use this';

  @override
  String get err_learning_errRevealed => 'The answer is already shown, so there cannot be a second vote';

  @override
  String get err_learning_errNoDiscussion => 'The discussion hasn\'t started';

  @override
  String get err_learning_errNoTransfer => 'No follow-up question is linked';

  @override
  String get err_learning_errTransferNotReady => 'The follow-up has already been opened: clear its records or link another question';

  @override
  String get v_learning_validation_confidence => 'Choose how sure you are';

  @override
  String get v_learning_validation_confidenceFlag => 'Invalid confidence setting';

  @override
  String get v_learning_validation_action => 'Invalid action';

  @override
  String get v_learning_validation_discussionSec => 'Discussion time must be between 10 seconds and 15 minutes';

  @override
  String get v_learning_validation_transferNotUsable => 'Pick another individual choice question of this course';

  @override
  String get v_learning_validation_transferNeedsKey => 'Both questions need a correct answer';

  @override
  String get v_learning_validation_transferAnonymity => 'Both questions must have the same anonymity setting';

  @override
  String get remoteTitle => 'Projector remote';

  @override
  String get remoteEntry => 'Remote';

  @override
  String get remoteScreenOn => 'Projector connected';

  @override
  String get remoteScreenOff => 'No projector found. Open the projector on the classroom computer with this same account.';

  @override
  String get remoteOpen => 'Open';

  @override
  String get remoteReopen => 'Reopen';

  @override
  String get remoteReveal => 'Reveal';

  @override
  String get remoteRevealed => 'Revealed';

  @override
  String get remoteNext => 'Next';

  @override
  String get remoteUpNext => 'Prepared questions (select to display on the projector; answering does not open yet)';

  @override
  String get remoteNothing =>
      'No prepared questions yet. Add one in the Question bank under Assessment, or ask a quick question from the Live class page.';

  @override
  String get remoteConsoleOnly => 'Manage exams and peer review from the answer screen.';

  @override
  String get remoteHeldTitle => 'The next question is ready';

  @override
  String get remoteHeldHint => 'It appears here when the teacher opens it';

  @override
  String get qrCodeExpired => 'The code in that QR has expired. Scan again, or type the code on the screen now.';

  @override
  String get slidesEntry => 'Slide questions';

  @override
  String get slidesTitle => 'Slide questions';

  @override
  String get slidesIntro => 'Upload your handout as a PDF, then ask a question on whichever page is on the screen.';

  @override
  String get slidesRights => 'I confirm I have the right to use this material in class';

  @override
  String get slidesUpload => 'Upload PDF';

  @override
  String get slidesLimits =>
      'PDF only, up to 20 MB and 50 pages. Your browser turns the pages into images; the PDF itself is not uploaded.';

  @override
  String get slidesWebOnly => 'To upload a PDF, open the web version in a computer browser. Uploaded slides can be presented here.';

  @override
  String slidesConverting(int done, int total) {
    return 'Converting pages $done of $total';
  }

  @override
  String slidesUploading(int done, int total) {
    return 'Uploading $done of $total';
  }

  @override
  String get slidesTooLarge => 'The PDF is larger than 20 MB';

  @override
  String get slidesTooManyPages => 'The PDF has more than 50 pages';

  @override
  String get slidesPageTooLarge => 'A page is too detailed to fit within the size limit';

  @override
  String get slidesBadPdf => 'This PDF cannot be read (it may be encrypted or damaged). Check the file and upload it again.';

  @override
  String get slidesEmpty => 'This course has no slides yet';

  @override
  String slidesDeckInfo(int pages, String size) {
    String _temp0 = intl.Intl.pluralLogic(pages, locale: localeName, other: '$pages pages', one: '1 page');
    return '$_temp0 · $size MB';
  }

  @override
  String get slidesIncomplete => 'Upload not finished. Delete it and upload again';

  @override
  String get slidesPresent => 'Present';

  @override
  String get slidesDelete => 'Delete';

  @override
  String slidesDeleteTitle(String title) {
    return 'Delete \"$title\"?';
  }

  @override
  String get slidesDeleteMessage =>
      'The page images are deleted at once. Questions already asked, and their answers, stay in the question bank.';

  @override
  String slidesUsage(String used, String quota) {
    return 'This course uses $used MB of $quota MB';
  }

  @override
  String get slidesRetention => 'Delete slides you no longer need when the term ends.';

  @override
  String slidesPageOf(int page, int total) {
    return 'Page $page of $total';
  }

  @override
  String get slidesPrev => 'Previous';

  @override
  String get slidesNext => 'Next';

  @override
  String get slidesAskSingle => 'Single choice';

  @override
  String get slidesAskMulti => 'Multiple choice';

  @override
  String get slidesAskText => 'Open answer';

  @override
  String get slidesResults => 'View results';

  @override
  String get slidesBadPage => 'This page cannot be shown';

  @override
  String get err_slides_errQuota => 'This course has no room for more slides. Delete old ones first';

  @override
  String get v_slides_validation_titleRequired => 'Enter a title';

  @override
  String get v_slides_validation_titleTooLong => 'The title is too long';

  @override
  String get v_slides_validation_rightsRequired => 'Confirm you have the right to use this material';

  @override
  String get v_slides_validation_pageType => 'Unsupported page image format';

  @override
  String get v_slides_validation_pageTooLarge => 'A page image is too large';

  @override
  String get v_slides_validation_noPages => 'The PDF has no pages';

  @override
  String get v_slides_validation_tooManyPages => 'More than 50 pages';

  @override
  String get joinLinkCopy => 'Copy invite link';

  @override
  String get joinLinkCopied => 'Invite link copied. Students can open the link to join the course.';

  @override
  String get studyTitle => 'Review';

  @override
  String studyFolded(int count) {
    return 'Review ($count)';
  }

  @override
  String get studyEmpty => 'Nothing to review yet. Questions you missed or were unsure about show up here once the answer is revealed.';

  @override
  String studyDueCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count questions to review today',
      one: '1 question to review today',
    );
    return '$_temp0';
  }

  @override
  String studyCounts(int scheduled, int learned) {
    return 'Scheduled later: $scheduled · Learned: $learned';
  }

  @override
  String get studyTodayTitle => 'Today\'s review';

  @override
  String get studyDueNone => 'Nothing to review today';

  @override
  String get studyReminderSection => 'Reminders';

  @override
  String get studyStart => 'Start reviewing';

  @override
  String get studyPickAll => 'Pick every answer that applies';

  @override
  String get studyCheck => 'Check answer';

  @override
  String get studyNext => 'Next';

  @override
  String get studyRight => 'Correct';

  @override
  String get studyWrong => 'Incorrect';

  @override
  String get studyLearned => 'Learned: it will not come back';

  @override
  String studyNextOn(String date) {
    return 'Next review: $date';
  }

  @override
  String get studyCorrectOption => 'Correct answer';

  @override
  String get studyMyAnswer => 'Your answer then';

  @override
  String get studyBook => 'Missed questions';

  @override
  String get studyReminder => 'Daily review reminder';

  @override
  String get studyReminderHint => 'One notification when questions are due, at most one a day.';

  @override
  String get studyReminderHour => 'Reminder time (Taiwan time)';

  @override
  String get studyHotspots => 'Most missed';

  @override
  String get studyHotspotsNone => 'Not enough answers yet';

  @override
  String studyWrongShare(int percent, int answered) {
    return '$percent% wrong ($answered answered)';
  }

  @override
  String get err_review_errNotDue => 'This question is not due for review yet';

  @override
  String get v_review_validation_options => 'Choose an answer';

  @override
  String get v_review_validation_hour => 'Invalid reminder time';

  @override
  String get v_review_validation_enabled => 'Invalid reminder switch';

  @override
  String get studyCountdown => 'Exam countdown';

  @override
  String get studyCountdownEmpty =>
      'Add an exam date to get review sessions over the two weeks before it. Assignment due dates are listed automatically.';

  @override
  String get studyToday => 'today';

  @override
  String studyDaysLeft(int days) {
    String _temp0 = intl.Intl.pluralLogic(days, locale: localeName, other: 'in $days days', one: 'in 1 day');
    return '$_temp0';
  }

  @override
  String get studySessions => 'Suggested review sessions (around your classes)';

  @override
  String get studyAddExam => 'Add an exam date';

  @override
  String get studyRemoveExam => 'Remove this exam date';

  @override
  String get studyExamName => 'Exam name';

  @override
  String get studyExamDate => 'Choose a date';

  @override
  String get studyAddToCalendar => 'Add to calendar (.ics)';

  @override
  String get err_review_errTooManyExams => 'The exam date limit has been reached. Delete some entries first.';

  @override
  String get err_qset_errTooMany => 'You have reached the question set limit. Delete a set you no longer need first.';

  @override
  String get err_qset_errShareNotFound => 'This share link is not valid, or the set is no longer shared.';

  @override
  String get err_qset_errStorageFull =>
      'Your question sets have used all their storage. Delete sets or questions you no longer need first.';

  @override
  String get v_qset_validation_duplicateItem => 'A question appears twice. Refresh and try again';

  @override
  String get v_qset_validation_itemIds => 'Choose questions from this set';

  @override
  String get v_qset_validation_items => 'Invalid questions';

  @override
  String get v_qset_validation_optionId => 'Invalid option data. Refresh and try again';

  @override
  String get v_qset_validation_progress => 'Invalid practice results';

  @override
  String get v_qset_validation_title => 'The name must be 1 to 100 characters';

  @override
  String get v_qset_validation_tooManyItems => 'Too many questions for one set';

  @override
  String get v_review_validation_examTitle => 'Enter an exam name (up to 100 characters)';

  @override
  String get v_review_validation_examAt => 'Invalid exam time';

  @override
  String get reportTitle => 'Class report';

  @override
  String get reportEmpty => 'No class to report yet. A report appears once questions run in class have ended.';

  @override
  String get reportSession => 'Class session';

  @override
  String reportActivities(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count questions', one: '1 question');
    return '$_temp0';
  }

  @override
  String reportSummary(String participation, String correct, int students) {
    String _temp0 = intl.Intl.pluralLogic(students, locale: localeName, other: '$students students', one: '1 student');
    return 'Participation $participation · Correct $correct · $_temp0';
  }

  @override
  String get reportTimeline => 'Timeline';

  @override
  String reportMinute(int minute) {
    return 'Minute $minute';
  }

  @override
  String reportAnswered(int count) {
    return '$count answered';
  }

  @override
  String get reportSuppressed => 'Too few anonymous answers to show the correct rate';

  @override
  String get reportMisconceptions => 'Top misconceptions';

  @override
  String reportPicks(int count) {
    return 'picked $count×';
  }

  @override
  String get reportGainTitle => 'Pre-test and post-test';

  @override
  String get reportPre => 'Pre-test';

  @override
  String get reportPost => 'Post-test';

  @override
  String reportGain(String pre, String post, int matched) {
    return 'Correct $pre → $post ($matched students answered both)';
  }

  @override
  String reportGainNormalised(int percent) {
    return 'Normalized learning gain $percent%';
  }

  @override
  String get reportNotComparable => 'These two cannot be compared student by student (different anonymity, or group answers)';

  @override
  String get reportGainTooFew => 'Fewer than 5 students answered both';

  @override
  String get patternsTitle => 'Suggested for review';

  @override
  String get patternsNotice =>
      'For review only. These are hints worked out from how questions were answered. They are not evidence of cheating and change no score. The reason may well be simple: running out of time, giving up, or having revised only part of the material. Students cannot see this page.';

  @override
  String patternsTooFew(int min) {
    return 'Fewer than $min papers were submitted, so there is not enough to compare with.';
  }

  @override
  String patternsNone(int total) {
    return 'Nothing stands out in the $total papers.';
  }

  @override
  String patternsCount(int count, int total) {
    return '$count of $total papers may be worth a look';
  }

  @override
  String get patternsOpenPaper => 'Open paper';

  @override
  String get patternFast => 'Very little time taken';

  @override
  String patternFastWhy(String seconds, String median, int scored, int correct) {
    return '$seconds s per question on average; the class median is $median s. $correct right out of $scored automatically scored questions.';
  }

  @override
  String get patternSamePosition => 'Same position many times in a row';

  @override
  String patternSamePositionWhy(int run, int position, int correct) {
    return 'Picked option number $position as shown on screen for $run single-choice questions in a row; $correct of them were right.';
  }

  @override
  String get patternReversed => 'Easier questions missed, harder ones right';

  @override
  String patternReversedWhy(int easy, int easyCorrect, int hard, int hardCorrect) {
    return '$easyCorrect right out of the $easy questions the class found easier, but $hardCorrect right out of the $hard it found harder.';
  }

  @override
  String get v_activities_validation_hotspotRegion => 'A hotspot region is not valid';

  @override
  String get v_activities_validation_hotspotTolerance => 'The tolerance must be between 0% and 10%';

  @override
  String get v_activities_validation_hotspotTooManyRegions => 'At most 10 correct regions';

  @override
  String get v_activities_validation_hotspotType => 'Only hotspot questions have regions';

  @override
  String get v_activities_validation_hotspotImageRequired => 'A hotspot question needs a picture';

  @override
  String get v_exam_validation_hotspotKeyRequired => 'In an exam, a hotspot question needs at least one correct region';

  @override
  String get v_qimport_validation_typeNeedsEditor => 'This question type cannot be imported. Create it in the editor';

  @override
  String get actTypeHotspot => 'Hotspot';

  @override
  String get actTypeUnknown => 'New type';

  @override
  String get hotspotImageLabel => 'Hotspot question picture';

  @override
  String get hotspotNeedsImage => 'Upload the picture first, then mark the correct places on it';

  @override
  String get hotspotEditorHint => 'Tap the picture to add a correct region. A tap inside any of them is right; an exam needs at least one.';

  @override
  String get hotspotCircle => 'Circle';

  @override
  String get hotspotRect => 'Rectangle';

  @override
  String get hotspotSmall => 'Small';

  @override
  String get hotspotMedium => 'Medium';

  @override
  String get hotspotLarge => 'Large';

  @override
  String hotspotRegionCount(int count) {
    return 'Correct regions: $count';
  }

  @override
  String get hotspotRemoveLast => 'Remove the last one';

  @override
  String get hotspotTolerance => 'Tolerance (how far outside still counts, as a share of the width)';

  @override
  String get hotspotTapHint => 'Tap the place on the picture';

  @override
  String get itemTypeNeedsUpdate => 'This is a new kind of question. Update the app (or reload the web page) to answer it.';

  @override
  String get actTypeNumeric => 'Numeric';

  @override
  String get numericYourAnswer => 'Your answer (a number)';

  @override
  String get numericNotNumber => 'Enter a number';

  @override
  String numericExpected(String value) {
    return 'Correct answer: $value';
  }

  @override
  String numericEditorHint(String example) {
    return 'Write $example in the question to insert a variable. Each student gets different values.';
  }

  @override
  String get numericName => 'Name';

  @override
  String get numericMin => 'Min';

  @override
  String get numericMax => 'Max';

  @override
  String get numericStep => 'Step';

  @override
  String get numericDecimals => 'Decimals';

  @override
  String get numericAddVariable => 'Add variable';

  @override
  String get numericRemoveVariable => 'Remove variable';

  @override
  String get numericFormula => 'Answer formula';

  @override
  String numericFormulaHint(String functions) {
    return 'You can use: $functions';
  }

  @override
  String get numericTolerance => 'Tolerance';

  @override
  String get numericAbsolute => 'Absolute';

  @override
  String get numericPercent => 'Percent';

  @override
  String get numericPreview => 'Preview three versions';

  @override
  String get v_activities_validation_numericVariable =>
      'Check the variables: unique names starting with a letter, and a sensible range and step';

  @override
  String get v_activities_validation_numericTooManyVariables => 'At most 8 variables';

  @override
  String get v_activities_validation_numericFormula => 'The formula cannot be read: check brackets, functions and variable names';

  @override
  String get v_activities_validation_numericTolerance => 'Tolerance must be a number, 0 or more';

  @override
  String get v_activities_validation_numericNotFinite => 'Some values give no result (such as dividing by zero)';

  @override
  String get v_activities_validation_numericType => 'Only numeric questions take a formula';

  @override
  String get v_activities_validation_numericPlaceholder => 'The question uses a variable that is not defined';

  @override
  String get v_activities_validation_numericRequired => 'Set the answer formula';

  @override
  String get v_activities_validation_numericNotAnonymous => 'Numeric questions cannot be anonymous: the values would identify the student';

  @override
  String get clusterTitle => 'Grouped answers';

  @override
  String get clusterOpen => 'Group answers';

  @override
  String clusterCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n answers', one: '$n answer');
    return '$_temp0';
  }

  @override
  String clusterSummary(int total, int groups, int pool, int percent) {
    String _temp0 = intl.Intl.pluralLogic(total, locale: localeName, other: '$total answers', one: '1 answer');
    String _temp1 = intl.Intl.pluralLogic(groups, locale: localeName, other: '$groups groups', one: '1 group');
    return '$_temp0 · $_temp1 · $pool unclustered ($percent%)';
  }

  @override
  String get clusterRuleNote =>
      'Grouped by shared wording, not meaning: a paraphrase may end up apart, and similar words that say different things may end up together. Please check.';

  @override
  String clusterSkipped(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n more answers are over the limit and were left out',
      one: '1 more answer is over the limit and was left out',
    );
    return '$_temp0';
  }

  @override
  String get clusterRefresh => 'Reload answers';

  @override
  String get clusterRegroup => 'Group again';

  @override
  String get clusterRegroupConfirm => 'This discards what you merged or moved by hand. Group again?';

  @override
  String get clusterWall => 'Show pinned groups';

  @override
  String get clusterPoll => 'Make a follow-up poll';

  @override
  String get clusterPollAfterClose =>
      'You can make a follow-up poll once answering has stopped, so nobody sees other answers before giving their own.';

  @override
  String get clusterPollWarning =>
      'These texts come from students\' answers and the whole class will read them. Remove anything that identifies someone. The question is created but not opened.';

  @override
  String get clusterPollPrompt => 'Which do you agree with most?';

  @override
  String get clusterPollQuestion => 'Question';

  @override
  String clusterPollOption(int n) {
    return 'Option $n';
  }

  @override
  String get clusterPollCreate => 'Create question';

  @override
  String get clusterPollCreated => 'Poll created. Open it for responses from the question list';

  @override
  String get clusterKeywordLabel => 'Your keyword (answers containing it become one group)';

  @override
  String get clusterKeywordAdd => 'Add keyword';

  @override
  String clusterKeywordGroup(String word) {
    return 'Keyword \"$word\"';
  }

  @override
  String get clusterMixed => 'This group mixes answers that differ in negation, numbers or direction. Read each one';

  @override
  String get clusterPin => 'Pin';

  @override
  String get clusterUnpin => 'Unpin';

  @override
  String get clusterMerge => 'Merge groups';

  @override
  String clusterMergeInto(String name) {
    return 'Merge into \"$name\"';
  }

  @override
  String get clusterMove => 'Move this answer';

  @override
  String clusterMoveTo(String name) {
    return 'Move to \"$name\"';
  }

  @override
  String get clusterMoveNew => 'Split into a new group';

  @override
  String get clusterMovePool => 'Move to unclustered';

  @override
  String get clusterShowAnswers => 'Show all answers';

  @override
  String get clusterHideAnswers => 'Hide';

  @override
  String clusterPool(int n, int percent) {
    return '$n unclustered ($percent%)';
  }

  @override
  String get clusterAssign => 'Assign all to the closest group';

  @override
  String clusterAssigned(int n) {
    return 'Assigned $n; the rest share no wording with any group';
  }

  @override
  String get clusterEmpty => 'No text answers to group yet';

  @override
  String get clusterGradeToggle => 'Grade similar answers together';

  @override
  String get clusterGradeNote =>
      'A group score is only filled into each student\'s score field as a draft; nothing changes until you press Save. Fields graded by hand, scored by the answer key or edited by you just now are not overwritten. Expand and read the answers before saving.';

  @override
  String clusterGroupNo(int n) {
    return 'Group $n';
  }

  @override
  String get clusterGradeScore => 'Group score';

  @override
  String get clusterGradeFill => 'Fill this group (draft)';

  @override
  String clusterGradeFilled(int n, int kept) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n drafts', one: '1 draft');
    String _temp1 = intl.Intl.pluralLogic(kept, locale: localeName, other: '$kept existing scores', one: '1 existing score');
    return 'Filled $_temp0, kept $_temp1';
  }

  @override
  String get clusterGradeMixedConfirm =>
      'This group mixes answers that differ in negation, numbers or direction. Give them all the same score?';

  @override
  String get clusterGradeUndo => 'Undo last fill';

  @override
  String get reasonLabel => 'Why? (optional)';

  @override
  String get reasonHelper => 'Your teacher sees reasons without names. Do not write anything that identifies you.';

  @override
  String get reasonAsk => 'Ask for a one-line reason';

  @override
  String reasonOpen(int n) {
    return 'Grouped reasons ($n)';
  }

  @override
  String reasonTooFew(int n, int min) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n reasons', one: '1 reason');
    return 'Only $_temp0; fewer than $min stay hidden so nobody can be picked out';
  }

  @override
  String get reasonAfterClose => 'Reasons appear after answering stops';

  @override
  String get reasonTitle => 'Grouped reasons';

  @override
  String reasonChose(String options) {
    return 'Chose $options';
  }

  @override
  String get reasonEmpty => 'No reasons to show';

  @override
  String get v_explain_validation_reason => 'A reason is at most 30 characters';

  @override
  String get v_explain_validation_enabled => 'Invalid setting';

  @override
  String get notifyScoreChange => 'Exam score corrections';

  @override
  String get corrTitle => 'Correct scores';

  @override
  String get corrIntro => 'Correct one question after the exam. Preview who changes first; nothing is saved until you apply.';

  @override
  String get corrQuestion => 'Question';

  @override
  String get corrOpSetKey => 'Change the key';

  @override
  String get corrOpAdd => 'Accept more';

  @override
  String get corrOpFullCredit => 'Full credit';

  @override
  String get corrFullCreditHint =>
      'Everyone who submitted and had this question gets full points, blank answers included. Right / wrong marks stay as they were.';

  @override
  String get corrCorrectOptions => 'Correct options';

  @override
  String get corrAlsoAccept => 'Also accept';

  @override
  String get corrAlreadyCorrect => 'Originally the correct answer';

  @override
  String get corrAcceptedAnswers => 'Accepted answers';

  @override
  String get corrOnePerLine => 'One answer per line';

  @override
  String get corrFormula => 'Formula';

  @override
  String get corrToleranceAbs => 'Absolute';

  @override
  String get corrToleranceRel => 'Relative';

  @override
  String get corrTolerance => 'Tolerance';

  @override
  String get corrNeedKey => 'Enter the corrected answer first';

  @override
  String get corrPreview => 'Preview';

  @override
  String corrSummary(int papers, int changed, int up, int down) {
    String _temp0 = intl.Intl.pluralLogic(papers, locale: localeName, other: '$papers papers change', one: '1 paper changes');
    return '$changed of $_temp0 ($up up, $down down)';
  }

  @override
  String corrBlank(int count) {
    return 'This question is blank on $count of them';
  }

  @override
  String get corrNoChange => 'Nothing would change';

  @override
  String corrPendingWindows(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count students still have a make-up ahead; they will be scored with the corrected answer but are not part of this record',
      one: '1 student still has a make-up ahead; they will be scored with the corrected answer but are not part of this record',
    );
    return '$_temp0';
  }

  @override
  String get corrWillNotify => 'Students whose score changes are notified and can see their own before and after.';

  @override
  String get corrNotRevealed => 'Scores are not revealed yet, so nobody is notified; students see their own changes once you reveal.';

  @override
  String get corrExportsStale => 'Score files downloaded earlier are not updated; export again if you need them.';

  @override
  String get corrManualTitle => 'Hand-graded answers';

  @override
  String get corrManualHint => 'Hand grades are kept; tick the ones to replace with the corrected score.';

  @override
  String corrManualRow(String manual, String corrected) {
    return 'Hand grade $manual, corrected $corrected';
  }

  @override
  String corrStudentRow(String name, String before, String after) {
    return '$name: total $before → $after';
  }

  @override
  String get corrFrozen =>
      'The course roster is frozen, so grades may already have been submitted. Check whether the school needs a grade change request.';

  @override
  String get corrFrozenAck => 'I understand, correct anyway';

  @override
  String get corrReason => 'Reason';

  @override
  String get corrReasonHint => 'Students whose score changes can read this';

  @override
  String get corrApply => 'Apply correction';

  @override
  String get corrConfirmTitle => 'Apply this correction?';

  @override
  String corrConfirmBody(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count students\' scores will change.',
      one: '1 student\'s score will change.',
    );
    return '$_temp0 The change is recorded.';
  }

  @override
  String get corrApplied => 'Correction applied';

  @override
  String get corrHistory => 'Earlier corrections';

  @override
  String get corrHistoryEmpty => 'None yet';

  @override
  String corrChangedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count scores changed', one: '1 score changed');
    return '$_temp0';
  }

  @override
  String get corrWhileFrozen => 'while the roster was frozen';

  @override
  String corrReplacedManual(String score) {
    return 'replaced hand grade $score';
  }

  @override
  String corrReasonShown(String reason) {
    return 'Reason: $reason';
  }

  @override
  String get corrMineTitle => 'Score corrections';

  @override
  String corrMineLine(int number, String before, String after, String totalBefore, String totalAfter) {
    return 'Question $number: $before → $after, total $totalBefore → $totalAfter';
  }

  @override
  String get err_exam_errCorrectionUnsupported => 'This question can\'t take that correction; change the key or give full credit instead';

  @override
  String get err_exam_errCorrectionNoChange => 'Nothing would change';

  @override
  String get err_exam_errCorrectionStale => 'Answers or grades changed since the preview; preview again';

  @override
  String get err_exam_errCorrectionRosterFrozen => 'The roster is frozen; confirm before applying';

  @override
  String get v_exam_validation_correctionKey => 'Invalid correction';

  @override
  String get v_exam_validation_correctionReason => 'Enter a reason (up to 200 characters)';

  @override
  String get v_exam_validation_correctionOverride => 'A selected hand grade no longer applies; preview again';

  @override
  String get qimpQtiHint =>
      'QTI 3.0, 2.x and 1.2 question banks can also be imported (a .zip package or a single .xml file, with pictures), up to 200 questions and 20 MB. Question banks in the Wisdom Master QTI 1.2 shape can also be imported, and their categories are mapped to chapters and tags. Single choice, multiple choice, true/false, fill-in-the-blank and short answer are supported; other question types are listed in the preview.';

  @override
  String qimpItem(int n) {
    return 'Item $n';
  }

  @override
  String get qimpHasImage => 'Has pictures';

  @override
  String qimpSkipNote(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0 cannot be imported (see why below) and will be skipped.';
  }

  @override
  String qimpConfirmSkip(int n, int skipped) {
    return 'Import $n (skip $skipped)';
  }

  @override
  String qimpDoneSkipped(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0 skipped';
  }

  @override
  String qimpNoteImage(String file) {
    return 'A picture cannot be used and is left out: $file';
  }

  @override
  String qimpNoteExtraImage(String file) {
    return 'Only one picture per question or option; left out: $file';
  }

  @override
  String qimpNoteOptionLabel(String label) {
    return 'A picture-only option was given the text \"$label\"';
  }

  @override
  String qimpNoteDropped(String detail) {
    return 'Not imported:\n$detail';
  }

  @override
  String qimpNoteCut(int max) {
    return 'The marking reference holds up to $max characters; the rest is not imported';
  }

  @override
  String get qimpNoteFeedback => 'Feedback and scoring notes are not imported';

  @override
  String get qimpNoteMedia => 'Audio, video and embedded content are not imported';

  @override
  String get qimpNoteTitle => 'No question text; the title is used instead';

  @override
  String get qimpNoteOther => 'Some content is not imported';

  @override
  String get qimpNoteGroup => 'The original question was set for group answering. The group setting is not imported.';

  @override
  String get qimpNoteAnonymous => 'The original question was set for anonymous answering. The anonymous setting is not imported.';

  @override
  String qimpNoteCorrectUnmapped(String detail) {
    return 'The correct answer \"$detail\" does not match any option, so no correct answer is set. Confirm and set the correct answer after importing.';
  }

  @override
  String qimpNoteMatching(String detail) {
    return 'The pairs of this matching question are unclear, so no correct answer is set. Answers in the file: $detail';
  }

  @override
  String qimpNoteAnswers(String detail) {
    return 'Student answer records are not imported ($detail in total).';
  }

  @override
  String get qexpQti => 'Export question bank (QTI)';

  @override
  String qexpDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0 exported';
  }

  @override
  String qexpDoneSkipped(int n, int skipped) {
    return '$n exported; $skipped of types QTI export does not cover are listed in export-report.txt in the zip';
  }

  @override
  String get err_qimport_errTooLarge => 'The package is too big once unpacked (or holds too many files or pictures); split it';

  @override
  String get err_qimport_errExportTooLarge => 'The question bank is too big for one file; pick a chapter and export it';

  @override
  String get err_qimport_errNothingToExport => 'There are no questions to export. Create or select questions first.';

  @override
  String get v_qimport_validation_skipInvalid => 'Invalid skip setting';

  @override
  String get v_qimport_validation_qtiUnreadableItem => 'This item file cannot be read';

  @override
  String get v_qimport_validation_qtiMissingFile => 'The item file is missing from the package';

  @override
  String get v_qimport_validation_qtiNoInteraction => 'The item has nothing to answer';

  @override
  String get v_qimport_validation_qtiMultipleInteractions => 'Items with several answer fields (e.g. several blanks) are not supported';

  @override
  String get v_qimport_validation_qtiUnsupportedType => 'Unsupported question type';

  @override
  String get v_qimport_validation_qtiEmptyOption => 'An option has no text or picture that can be imported';

  @override
  String get v_qimport_validation_qtiFormula => 'A formula has no LaTeX source, so importing it would change the question';

  @override
  String get qimpAttendanceFile =>
      'This is an attendance record, not a question file. To import the students, use \"Import roster\" in the course instead.';

  @override
  String get v_qimport_validation_notQuestionFile =>
      'This file contains answer or attendance records, not questions, so it cannot be imported as questions. Choose a question file instead.';

  @override
  String get qchkNotice =>
      'This check only looks for duplicates, contradictory answers and formatting leftovers. UniCou does not verify that questions written by AI (or anyone) are correct: review each one before importing.';

  @override
  String qchkDuplicateInFile(String label) {
    return 'Duplicate of $label';
  }

  @override
  String qchkDuplicateInFileKey(String label) {
    return 'Same as $label, but with a different answer';
  }

  @override
  String qchkDuplicateInBank(String title) {
    return 'Already in this course: $title';
  }

  @override
  String qchkDuplicateInBankKey(String title) {
    return 'Already in this course with a different answer: $title';
  }

  @override
  String get qchkNoKey => 'No correct answer is marked (fine for a poll)';

  @override
  String get qchkAllCorrect => 'Every option of this multiple-choice question is correct';

  @override
  String qchkConflictingOptions(String letters) {
    return 'Options $letters are the same, yet one is right and one is wrong';
  }

  @override
  String get qchkAnswerInText => 'The question or an option seems to give the answer away';

  @override
  String get qchkOptionPrefix => 'The options carry their own numbering (A., 1.), which will show twice';

  @override
  String get qchkMarkdown => 'Contains Markdown marks (**, ```, #), which will show as typed';

  @override
  String get qchkOther => 'Check this question';

  @override
  String get err_earlyWarning_errNotListed => 'This student has nothing to confirm right now; refresh the list';

  @override
  String get err_earlyWarning_errNothingConfirmed => 'There is no confirmed student to hand over yet';

  @override
  String get v_earlyWarning_validation_noteTooLong => 'The note can be at most 500 characters';

  @override
  String get ewTitle => 'Week-4 warning draft';

  @override
  String get ewIntro =>
      'A draft from attendance, answers, correct answers and submissions. Nobody is notified and no grade changes; only the students you confirm go on the sheet for their tutor.';

  @override
  String ewWeek(int week) {
    return 'Week $week, counted from the first record of this course.';
  }

  @override
  String ewWeekEarly(int week) {
    return 'Week $week since the first record. There is little to go on yet; look again from week 4.';
  }

  @override
  String get ewNoData => 'This course has no records to judge yet.';

  @override
  String ewTabPending(int n) {
    return 'To review $n';
  }

  @override
  String ewTabConfirmed(int n) {
    return 'Confirmed $n';
  }

  @override
  String ewTabExcluded(int n) {
    return 'Excluded $n';
  }

  @override
  String get ewEmptyPending => 'Nobody is waiting for review';

  @override
  String get ewEmptyConfirmed => 'Nobody is confirmed yet';

  @override
  String get ewEmptyExcluded => 'Nobody is excluded';

  @override
  String get ewConfirm => 'Confirm';

  @override
  String get ewExclude => 'Exclude';

  @override
  String get ewUndo => 'Back to review';

  @override
  String get ewConfirmWithNote => 'Confirm with a note';

  @override
  String get ewEditNote => 'Edit note';

  @override
  String get ewNote => 'Note for the tutor';

  @override
  String get ewNoteHelper => 'Printed on the sheet as written. Put only what the tutor needs to know.';

  @override
  String get ewRuleCorrectRate => 'Low correct rate';

  @override
  String ewValueCorrectRate(String value, String threshold) {
    return 'Recent correct rate $value% (threshold $threshold%)';
  }

  @override
  String ewRecords(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n records', one: '1 record');
    return 'Based on $_temp0';
  }

  @override
  String ewMoreRecords(int n) {
    return '$n earlier records not shown';
  }

  @override
  String get ewRecordAttendance => 'Attendance';

  @override
  String get ewRecordActivity => 'Question';

  @override
  String get ewRecordAssignment => 'Assignment';

  @override
  String ewDecidedBy(String name, String date) {
    return 'Decided by $name on $date';
  }

  @override
  String ewNewRules(String rules) {
    return 'New since you decided: $rules';
  }

  @override
  String get ewExport => 'Download the tutor sheet (CSV)';

  @override
  String get ewExportHint =>
      'Confirmed students only: student number, name, reasons, your note, and who confirmed it when. Downloads are logged; give it only to the students\' tutor.';

  @override
  String get ewExported => 'Sheet downloaded';

  @override
  String get actTypeOrdering => 'Ordering';

  @override
  String get orderingEditorHint =>
      'Type 4–6 steps in the correct order; students get them shuffled. For finding misunderstandings only: it is never scored.';

  @override
  String orderingStep(int n) {
    return 'Step $n';
  }

  @override
  String orderingStepUp(int n) {
    return 'Move step $n up';
  }

  @override
  String orderingStepDown(int n) {
    return 'Move step $n down';
  }

  @override
  String orderingRemoveStep(int n) {
    return 'Remove step $n';
  }

  @override
  String get orderingAddStep => 'Add a step';

  @override
  String get orderingInterchangeable => 'Interchangeable';

  @override
  String get orderingInterchangeableHint => 'Mark steps that may come in either order as interchangeable: one group, of neighboring steps.';

  @override
  String get orderingAnswerHint =>
      'Drag the cards or use the arrows. You can send once you have moved one, and mark the step you are least sure about.';

  @override
  String orderingDrag(String step) {
    return 'Drag \"$step\"';
  }

  @override
  String orderingMoveUp(String step) {
    return 'Move \"$step\" up';
  }

  @override
  String orderingMoveDown(String step) {
    return 'Move \"$step\" down';
  }

  @override
  String get orderingUnsure => 'Least sure';

  @override
  String get orderingCorrectOrder => 'Correct order';

  @override
  String get orderingAfterClose => 'The diagnosis appears once answering stops.';

  @override
  String get orderingAfterReveal => 'The diagnosis appears after the reveal.';

  @override
  String get orderingReversedTitle => 'Neighboring steps most often swapped';

  @override
  String orderingReversedPair(String first, String second) {
    return '\"$first\" belongs before \"$second\"';
  }

  @override
  String get orderingNoReversed => 'Nobody swapped neighboring steps.';

  @override
  String get orderingStepRateTitle => 'Each step in its right place';

  @override
  String get orderingDistanceTitle => 'How far from the correct order';

  @override
  String get orderingDistanceZero => 'Exactly right';

  @override
  String get orderingDistanceNear => '1–2 pairs the wrong way round';

  @override
  String get orderingDistanceFar => '3 or more pairs the wrong way round';

  @override
  String orderingPeople(int n, int percent) {
    return '$n ($percent%)';
  }

  @override
  String orderingUnsureCount(int n) {
    return '$n least sure';
  }

  @override
  String orderingPartialPreview(int percent) {
    return 'Partial-credit preview: class average $percent% (for reference only, not a score)';
  }

  @override
  String get orderingRerun => 'Sort again';

  @override
  String get v_activities_validation_orderingDisabled => 'Ordering questions are not available at the moment';

  @override
  String get v_activities_validation_orderingDuplicate => 'Two steps cannot be the same';

  @override
  String get v_activities_validation_orderingInterchangeable =>
      'Interchangeable steps must be one run of neighboring steps (at least two, not all of them)';

  @override
  String get v_activities_validation_orderingRequired => 'Add the steps to sort';

  @override
  String get v_activities_validation_orderingStep => 'Fill in every step, up to 200 characters';

  @override
  String get v_activities_validation_orderingStepCount => 'An ordering question needs 4 to 6 steps';

  @override
  String get v_activities_validation_orderingType => 'Only ordering questions have steps';

  @override
  String get v_exam_validation_orderingNotInExam => 'Ordering questions are never scored, so an exam cannot include one';

  @override
  String get safetyReportReply => 'Report this reply';

  @override
  String get safetyReportQuestion => 'Report this question';

  @override
  String get safetyReportUser => 'Report this person';

  @override
  String get safetyReportHint => 'The teacher and the UniCou team will see this report. The other person will not know who reported it.';

  @override
  String get safetyReportUserHint => 'The UniCou team will see this report. The other person will not know who reported it.';

  @override
  String get safetyReasonSpam => 'Spam or ads';

  @override
  String get safetyReasonHarassment => 'Harassment or bullying';

  @override
  String get safetyReasonInappropriate => 'Inappropriate content';

  @override
  String get safetyReasonOther => 'Other';

  @override
  String get safetyReportNote => 'Details (optional)';

  @override
  String get safetyReportSend => 'Send report';

  @override
  String get safetyReportSent => 'Report submitted.';

  @override
  String get safetyBlock => 'Block';

  @override
  String safetyBlockConfirm(String name) {
    return 'After you block $name, they cannot add you as a friend or see your profile, and you will not see their replies in course discussions. They will not be told.';
  }

  @override
  String safetyBlocked(String name) {
    return 'Blocked $name';
  }

  @override
  String get safetyUnblock => 'Unblock';

  @override
  String safetyUnblocked(String name) {
    return 'Unblocked $name';
  }

  @override
  String get safetyYouBlocked => 'You blocked this person';

  @override
  String get safetyBlockedListTitle => 'Blocked people';

  @override
  String get safetyBlockedListHint => 'People you blocked cannot add you as a friend or see your profile';

  @override
  String get safetyBlockedEmpty => 'You haven\'t blocked anyone';

  @override
  String get safetyCourseReports => 'Reports';

  @override
  String get safetyCourseReportsTitle => 'Reports from students';

  @override
  String get safetyCourseReportsEmpty => 'No reports to handle';

  @override
  String get safetyResolve => 'Mark handled';

  @override
  String get safetyReportOfReply => 'Discussion reply';

  @override
  String get safetyReportOfQuestion => 'A class Q&A question. Open the Q&A wall to see and hide it.';

  @override
  String get safetyReportOfUser => 'A person';

  @override
  String get safetyReplyRemoved => 'This reply was deleted';

  @override
  String get safetyOpenTopic => 'Open discussion';

  @override
  String get passkeysTitle => 'Passkeys';

  @override
  String get passkeysIntro =>
      'Your passkeys are kept in your CycleUni account. Rename or remove them here; add new ones in the account center.';

  @override
  String get passkeysEmpty => 'No passkeys yet';

  @override
  String passkeyCreated(String date) {
    return 'Created $date';
  }

  @override
  String passkeyLastUsed(String date) {
    return 'Last used $date';
  }

  @override
  String get passkeyNeverUsed => 'Never used';

  @override
  String get passkeyRenameTitle => 'Rename passkey';

  @override
  String get passkeyRemoveTitle => 'Remove passkey';

  @override
  String passkeyRemoveConfirm(String name) {
    return 'After removing \"$name\", you can no longer sign in with it.';
  }

  @override
  String get passkeyRemove => 'Remove';

  @override
  String get passkeyRenamed => 'Passkey renamed';

  @override
  String get passkeyRemoved => 'Passkey removed';

  @override
  String get passkeyAddInCenter => 'Add a passkey';

  @override
  String liveShowAllResponses(int n) {
    return 'Show all ($n)';
  }

  @override
  String liveWallLatest(int n, int total) {
    return 'Showing the latest $n of $total';
  }

  @override
  String get actNavGrade => 'Review & grading';

  @override
  String get actNavMonitor => 'Monitoring';

  @override
  String get actNavStats => 'Statistics';

  @override
  String get actNavLabel => 'Question pages';

  @override
  String courseNewAnnouncements(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count new announcements', one: '1 new announcement');
    return '$_temp0';
  }

  @override
  String courseNewMessages(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count new messages', one: '1 new message');
    return '$_temp0';
  }

  @override
  String courseNewDiscussions(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count new discussion posts', one: '1 new discussion post');
    return '$_temp0';
  }

  @override
  String courseNewAssignments(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count assignments to submit', one: '1 assignment to submit');
    return '$_temp0';
  }

  @override
  String get courseNewSeparator => ', ';

  @override
  String get actDraftPlayHint =>
      'This question is still a draft and cannot be opened yet. Save it first; it can then be opened for responses.';

  @override
  String get actKindAll => 'All types';

  @override
  String get actSearchEmpty => 'No questions match the search or filters';

  @override
  String studentNoMineClaimed(String no) {
    return 'Student ID $no was entered manually and has not been confirmed by the teacher. Contact the teacher to confirm it so grades are matched to your account.';
  }

  @override
  String studentNoMineConflict(String no) {
    return 'Student ID $no conflicts with another roster record. Contact the teacher so grades are not recorded under another account.';
  }

  @override
  String get faqStudentTitle => 'Frequently asked questions for students';

  @override
  String get faqStudentJoinQ => 'How do I join a course?';

  @override
  String get faqStudentJoinA =>
      'Ask the teacher for the join code, then select \"Join course\" on the home page or under Courses and enter the code. Enter the student ID issued by your school; the teacher uses it to match the roster.';

  @override
  String get faqStudentNoQ => 'What if my student ID shows as pending or conflicting?';

  @override
  String get faqStudentNoA =>
      'Only the teacher can confirm or correct student IDs. Contact the teacher. Until it is confirmed, grades may not be matched to your account.';

  @override
  String get faqStudentSebQ => 'Why does an exam ask me to install Safe Exam Browser (SEB)?';

  @override
  String get faqStudentSebA =>
      'The teacher has enabled exam protection for this exam. SEB limits switching to other apps and websites while you answer. Install it and test opening it before the exam; if you cannot install it, contact the teacher in advance rather than waiting until the exam starts.';

  @override
  String get faqStudentMissingQ => 'What if I cannot find a course or exam?';

  @override
  String get faqStudentMissingA =>
      'First confirm that you joined the correct course with the join code, then check \"Live\" and \"Exams\" in the course. If it still does not appear, contact the teacher to confirm the course and opening time.';

  @override
  String get sebGateWhy =>
      'The teacher has enabled exam protection for this exam. SEB limits switching to other apps and websites while you answer. Install it and test opening it before the exam; if you cannot install it, contact the teacher in advance rather than waiting until the exam starts.';

  @override
  String get emptyClearFilters => 'Clear search and filters';

  @override
  String get emptyStudentExamHint => 'Before an exam starts, confirm that you have joined the correct course.';

  @override
  String get emptyNoPermissionHint => 'Contact the course teacher if you need access to this page.';

  @override
  String get emptyHiddenHint => 'This content can be viewed once it is made public.';

  @override
  String get emptyGoRoster => 'Go to roster';

  @override
  String get emptyRosterHint => 'Go to Students & grades, then Student roster, to import a roster or add students.';

  @override
  String get emptyEndedHint => 'This session has ended. Results can be viewed in the course once they are released.';

  @override
  String get emptyNotFoundHint => 'Check that the link is correct, or go back to the previous page.';

  @override
  String get emptyTimetableStudentHint => 'Class times will appear here after you join a course.';

  @override
  String get teacherApplyConfirmMessage =>
      'Become a teacher? If review is required, teacher access starts once your application is approved.';

  @override
  String get gradeNotReleased => 'The teacher has not released the course grade yet. It will appear here once released.';

  @override
  String get gradeLoadFailed => 'The course grade could not be loaded. Check your connection and try again.';

  @override
  String get onboardingStepCreateHint => 'After you create a course, you can import the roster and let students join.';

  @override
  String get onboardingStepDone => 'Done';

  @override
  String get courseRemovedTitle => 'This course no longer exists';

  @override
  String get courseRemovedHint => 'This course may have been deleted. Return to the course list and choose another course.';

  @override
  String get courseForbiddenTitle => 'You no longer have access to this course';

  @override
  String get courseForbiddenHint =>
      'Your access to this course may have been removed. Contact the course teacher if you need access restored.';

  @override
  String get sebApplyPrevious => 'Apply the previous exam\'s settings';

  @override
  String get sebApplyPreviousHint => 'Review the settings after applying them, then save. Passwords and keys are not applied.';

  @override
  String get sebPreviousApplied => 'The previous exam\'s settings have been applied. Review them, then save.';

  @override
  String get sebAdvanced => 'Advanced settings';

  @override
  String get sebAdvancedHint => 'Verification, Safe Exam Browser features, and other options.';

  @override
  String get statsEmptyGoActivities => 'Go to Questions';

  @override
  String get disabledReasonBusy => 'Processing. Please wait.';

  @override
  String get actSaveDisabledDrawGroups => 'The question-group settings are incomplete. Fix them to save.';

  @override
  String get formRequired => 'This field is required.';

  @override
  String get appearanceTitle => 'Appearance';

  @override
  String get appearanceLight => 'Light';

  @override
  String get appearanceDark => 'Dark';

  @override
  String get appearanceHint => 'This setting is saved on this device only.';

  @override
  String get annDraftSaved => 'The draft has been saved on this device.';

  @override
  String get annDraftRestored => 'The draft saved on this device has been loaded.';

  @override
  String get annDiscardDraft => 'Discard draft';

  @override
  String get annDraftHint => 'The draft saves the title and body on this device only. Attachments are not included.';

  @override
  String get hwGradeSaveNext => 'Save and grade next';

  @override
  String get drawTapToReveal => 'Tap to show the result now.';

  @override
  String errorRequestId(String id) {
    return 'Request ID: $id';
  }

  @override
  String get notificationsTitle => 'Notifications';

  @override
  String get notificationsUnreadLabel => 'Notifications, with unread notifications';

  @override
  String get notificationsMarkAllRead => 'Mark all read';

  @override
  String get notificationsAllRead => 'All notifications have been marked as read.';

  @override
  String get notificationsFilterAll => 'All';

  @override
  String get notificationsFilterUnread => 'Unread';

  @override
  String get notificationsFilterRead => 'Read';

  @override
  String get notificationsAllCourses => 'All courses';

  @override
  String get notificationsEmpty => 'There are no notifications.';

  @override
  String get notificationsEmptyUnread => 'There are no unread notifications.';

  @override
  String get notificationsEmptyRead => 'There are no read notifications.';

  @override
  String get notifyPushEnabled => 'Push notifications';

  @override
  String get notifyPushEnabledHint =>
      'When this is off, this account will no longer receive push notifications. Notifications will still be kept in the notification center.';

  @override
  String get autoUpdateStopped => 'Automatic updates have stopped.';

  @override
  String get courseTermsLoadFailed => 'Could not load the term choices.';

  @override
  String get navQuestions => 'Practice';

  @override
  String get questionsReview => 'Review missed';

  @override
  String get questionsMine => 'My questions';

  @override
  String get qsetEmpty => 'No question sets yet';

  @override
  String get qsetEmptyHint =>
      'Write your own questions or import an Excel, CSV or QTI file to practice here. Only you can see your sets unless you share them.';

  @override
  String get qsetEmptyHintTeacher =>
      'Write your own questions or import an Excel, CSV or QTI file, then add questions to a course whenever you like. Only you can see your sets unless you share them.';

  @override
  String get qsetImport => 'Import questions';

  @override
  String get qsetNew => 'New empty set';

  @override
  String get qsetName => 'Set name';

  @override
  String get qsetNameRequired => 'Enter a name';

  @override
  String get qsetRename => 'Rename the set';

  @override
  String qsetMenu(String title) {
    return 'More actions for “$title”';
  }

  @override
  String qsetCount(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0';
  }

  @override
  String qsetUpdated(String date) {
    return 'Updated $date';
  }

  @override
  String get qsetDeleteTitle => 'Delete the set';

  @override
  String qsetDeleteMessage(String title) {
    return '“$title” and its practice results will be deleted. This cannot be undone. Questions already added to a course stay there.';
  }

  @override
  String get qsetDeleted => 'Set deleted';

  @override
  String qsetImportLimits(int rows, int max) {
    return 'Up to $rows questions a file and $max a set. Spreadsheets up to 1 MB (save CSV as UTF-8), QTI or .zip up to 20 MB.';
  }

  @override
  String get qsetImportQtiHint =>
      'QTI 3.0, 2.x and 1.2 question banks can also be imported (a .zip package or a single .xml file): single choice, multiple choice, true/false, fill-in-the-blank and short answer. Pictures are imported too.';

  @override
  String get qsetOpen => 'Open the set';

  @override
  String get qsetEmptyItems => 'This set has no questions';

  @override
  String get qsetAddQuestion => 'Add a question';

  @override
  String get qsetEditQuestion => 'Edit the question';

  @override
  String qsetEditQuestionAt(int n) {
    return 'Edit question $n';
  }

  @override
  String get qsetDeleteQuestion => 'Delete the question';

  @override
  String get qsetDeleteQuestionMessage => 'This question and its practice result will be deleted from the set. This cannot be undone.';

  @override
  String qsetPictureLimit(int max) {
    return 'Too many pictures for question sets (limit: $max)';
  }

  @override
  String get qsetPicturesFull => 'No room left for question set pictures. Remove some you no longer use first.';

  @override
  String get qsetPicturesBusy => 'Too many unfinished uploads. Try again later.';

  @override
  String get qsetPicturePending => 'You can save once the pictures are uploaded. Retry or remove any that failed.';

  @override
  String get qsetPart => 'Part or chapter';

  @override
  String get qsetPartNone => 'No part';

  @override
  String qsetPartHeading(String name, int n) {
    return '$name ($n)';
  }

  @override
  String get qsetPartJump => 'Jump to a part';

  @override
  String get qsetPartRename => 'Rename this part';

  @override
  String get qsetPartsAll => 'All';

  @override
  String qsetPracticeParts(int n) {
    return 'Practice chosen parts ($n)';
  }

  @override
  String qsetClearNotice(String date) {
    return 'Not opened for over a year: it will be removed on $date. Open it to keep it.';
  }

  @override
  String qsetAddPictures(int n) {
    return 'Pictures copied along: $n';
  }

  @override
  String qsetAddMax(int n) {
    return 'Add at most $n questions at a time';
  }

  @override
  String qsetFull(int max) {
    return 'A set holds at most $max questions';
  }

  @override
  String get qsetConflict => 'This set was changed somewhere else. The latest version is now loaded; check your change and save again.';

  @override
  String get qsetPractice => 'Practice';

  @override
  String qsetPracticeAll(int n) {
    return 'All ($n)';
  }

  @override
  String qsetPracticeWrong(int n) {
    return 'Missed ($n)';
  }

  @override
  String get qsetShuffle => 'Shuffle the order';

  @override
  String get qsetLastRight => 'Right last time';

  @override
  String get qsetLastWrong => 'Wrong last time';

  @override
  String get qsetNoKey => 'No answer key';

  @override
  String qsetAccepted(String answers) {
    return 'Accepted answers: $answers';
  }

  @override
  String get qsetYourAnswer => 'Your answer';

  @override
  String get qsetUnscored => 'This question has no answer key and is not scored.';

  @override
  String get qsetSelfAssess => 'This question has no answer key. Decide whether you got it right.';

  @override
  String get qsetIWasRight => 'I got it right';

  @override
  String get qsetIWasWrong => 'I got it wrong';

  @override
  String get qsetSkip => 'Skip';

  @override
  String get qsetFinish => 'Finish';

  @override
  String get qsetEndPractice => 'End practice';

  @override
  String qsetProgress(int i, int n) {
    return 'Question $i of $n';
  }

  @override
  String get qsetResultTitle => 'Practice finished';

  @override
  String qsetResult(int right, int scored) {
    return '$right right out of $scored scored';
  }

  @override
  String get qsetResultNone => 'No question was scored this time';

  @override
  String get qsetSaving => 'Saving your results';

  @override
  String get qsetSaved => 'Results saved';

  @override
  String get qsetSaveFailed => 'Your results could not be saved';

  @override
  String get qsetPracticeWrongAgain => 'Practice the missed ones';

  @override
  String get qsetBackToSet => 'Back to the set';

  @override
  String get qsetCorrectAnswers => 'Accepted answers';

  @override
  String get qsetCorrectAnswersHint =>
      'One answer per line, upper or lower case alike. Leave it empty to judge your own answer while practicing.';

  @override
  String qsetCorrectOption(String letter) {
    return 'Option $letter is correct';
  }

  @override
  String qsetRemoveOption(String letter) {
    return 'Remove option $letter';
  }

  @override
  String qsetTooManyAnswers(int max) {
    return 'At most $max accepted answers';
  }

  @override
  String get qsetShare => 'Share';

  @override
  String get qsetShared => 'Shared';

  @override
  String get qsetShareTitle => 'Share set';

  @override
  String get qsetShareIntro =>
      'Anyone who has the link or QR code and signs in can see your name and every question, and save a copy that includes the answers.';

  @override
  String get qsetShareCopies =>
      'Each copy is independent. Later edits do not reach copies, and saved copies remain after you stop sharing.';

  @override
  String get qsetShareStart => 'Turn on sharing';

  @override
  String get qsetShareQr => 'QR code of the link to this set';

  @override
  String get qsetShareRenew => 'Get a new link';

  @override
  String get qsetShareRenewConfirm => 'The current link and QR code stop working immediately. Get a new link?';

  @override
  String get qsetShareRenewed => 'New link created';

  @override
  String get qsetShareStop => 'Stop sharing';

  @override
  String get qsetShareStopConfirm =>
      'The link and QR code stop working immediately, and sharing again creates a new link. Saved copies are not affected.';

  @override
  String get qsetShareStopped => 'Sharing is off';

  @override
  String get sharedSetTitle => 'Shared question set';

  @override
  String sharedSetBy(String name) {
    return 'Shared by $name';
  }

  @override
  String get sharedSetHint => 'Save a copy to practice; the answers come with it. The copy is yours, and neither set changes the other.';

  @override
  String get sharedSetSave => 'Save to my sets';

  @override
  String get sharedSetSaved => 'Saved to your sets';

  @override
  String get sharedSetGoneHint => 'Ask the person who shared it for a new link.';

  @override
  String get safetyReportSet => 'Report this question set';

  @override
  String get qsetAddToCourse => 'Add to a course';

  @override
  String get qsetSelectQuestions => 'Select questions';

  @override
  String qsetSelected(int n) {
    return '$n selected';
  }

  @override
  String get qsetSelectAll => 'Select all';

  @override
  String get qsetSelectNone => 'Clear';

  @override
  String get qsetCourse => 'Course';

  @override
  String get qsetChapterNone => 'No chapter';

  @override
  String get qsetChapterLoadFailed => 'The chapters could not be loaded. You can still add the questions without one.';

  @override
  String qsetAdd(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return 'Add $_temp0';
  }

  @override
  String qsetAdded(int n, String course) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n questions', one: '1 question');
    return '$_temp0 added to “$course”';
  }

  @override
  String qsetKeysDropped(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n open questions', one: '1 open question');
    return 'The accepted answers of $_temp0 were not carried over: only exams keep answers for open questions.';
  }

  @override
  String get qsetOpenBank => 'Open the question bank';

  @override
  String get qsetHistory => 'Practice history';

  @override
  String qsetHistoryScore(int right, int scored, int percent) {
    return '$right of $scored right, $percent%';
  }

  @override
  String get qsetHistoryOnlyWrong => 'Missed questions only';

  @override
  String get qsetHistoryViaAi => 'With an AI tool';

  @override
  String qsetHistoryAll(int n) {
    return 'Show all ($n)';
  }

  @override
  String get qsetHistoryLess => 'Show fewer';

  @override
  String get qsetNoneMissed => 'No missed questions';

  @override
  String get err_aiChanges_errAlreadyUndone => 'This change was already undone';

  @override
  String get err_aiChanges_errCannotUndo => 'This change can\'t be undone';

  @override
  String get err_aiChanges_errChangedSince =>
      'This was changed again afterwards, and undoing would overwrite that, so nothing was undone. If the later change was also made through an AI tool, undo the newer one first.';

  @override
  String get err_aiChanges_errUndoFailed => 'The change couldn\'t be undone. Nothing was altered.';

  @override
  String get aiNoticeTitle => 'Changed through an AI tool (MCP)';

  @override
  String aiNoticeMeta(int count, String time) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count changes', one: '1 change');
    return '$_temp0 · last $time';
  }

  @override
  String aiNoticeMetaBy(int count, String name, String time) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count changes', one: '1 change');
    return '$_temp0 · last by $name, $time';
  }

  @override
  String get aiNoticeShow => 'View changes';

  @override
  String get aiNoticeClose => 'Close notice';

  @override
  String get aiActionCreate => 'Added';

  @override
  String get aiActionEdit => 'Edited';

  @override
  String get aiActionDelete => 'Deleted';

  @override
  String get aiUndo => 'Undo';

  @override
  String get aiUndone => 'Undone';

  @override
  String get aiCannotUndo => 'Can\'t be undone';

  @override
  String get aiUndoTitle => 'Undo this change?';

  @override
  String aiUndoCreate(String title) {
    return '\"$title\" was added through an AI tool. Undoing removes it.';
  }

  @override
  String aiUndoEdit(String title) {
    return '\"$title\" goes back to what it was before:';
  }

  @override
  String aiUndoDelete(String title) {
    return '\"$title\" comes back as it was before it was deleted:';
  }

  @override
  String get aiDismissTitle => 'Close this notice?';

  @override
  String aiDismissMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'The $count changes stay as they are',
      one: 'The change stays as it is',
    );
    return '$_temp0; nothing is undone. This notice won\'t show again on any of your devices until an AI tool makes new changes.';
  }

  @override
  String aiMark(String time) {
    return 'Changed through an AI tool (MCP) · $time';
  }

  @override
  String get aiValueEmpty => '(empty)';

  @override
  String aiValueMany(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count items', one: '1 item');
    return '$_temp0';
  }

  @override
  String aiValueMore(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: 'and $count more', one: 'and 1 more');
    return '$_temp0';
  }

  @override
  String get aiValueYes => 'Yes';

  @override
  String get aiValueNo => 'No';

  @override
  String aiFieldChange(String field, String before, String after) {
    return '$field: $before → $after';
  }

  @override
  String aiFieldOnly(String field, String value) {
    return '$field: $value';
  }

  @override
  String get ttHistoryTitle => 'Deleted and edited classes';

  @override
  String get ttHistoryHint =>
      'Classes you added yourself are kept for 30 days after being deleted or edited, and can be restored until then.';

  @override
  String get ttHistoryEmpty => 'No classes were deleted or edited in the last 30 days';

  @override
  String ttHistoryDeletedAt(String time) {
    return 'Deleted $time';
  }

  @override
  String ttHistoryEditedAt(String time) {
    return 'As it was before the edit of $time';
  }

  @override
  String ttHistoryUntil(String date) {
    return 'Can be restored until $date';
  }

  @override
  String get ttHistoryRestore => 'Restore';

  @override
  String ttHistoryRestoreDeleted(String title, String when) {
    return '\"$title\" ($when) goes back on your timetable.';
  }

  @override
  String ttHistoryRestoreEdited(String title, String when) {
    return 'This class goes back to \"$title\" ($when). Its present version is kept in this list.';
  }

  @override
  String ttHistoryRestored(String title) {
    return '\"$title\" was restored';
  }

  @override
  String get ttHistoryGone => 'That version can no longer be restored. The list was refreshed.';

  @override
  String get ttPersonalGone => 'That class is no longer on your timetable, which was refreshed.';

  @override
  String get aiFieldTitle => 'Name';

  @override
  String get aiFieldBody => 'Text';

  @override
  String get aiFieldDescription => 'Description';

  @override
  String get aiFieldWeekday => 'Day';

  @override
  String get aiFieldPeriodFrom => 'First period';

  @override
  String get aiFieldPeriodTo => 'Last period';

  @override
  String get aiFieldLocation => 'Room';

  @override
  String get aiFieldTeacher => 'Teacher';

  @override
  String get aiFieldKind => 'Type';

  @override
  String get aiFieldStatus => 'Status';

  @override
  String get aiFieldDue => 'Due';

  @override
  String get aiFieldOpens => 'Opens';

  @override
  String get aiFieldCloses => 'Closes';

  @override
  String get aiFieldExamAt => 'Exam time';

  @override
  String get aiFieldScore => 'Score';

  @override
  String get aiFieldMaxScore => 'Full marks';

  @override
  String get aiFieldWeight => 'Weight';

  @override
  String get aiFieldComment => 'Comment';

  @override
  String get aiFieldLeaveType => 'Leave type';

  @override
  String get aiFieldFolder => 'Chapter';

  @override
  String get aiFieldGroup => 'Group';

  @override
  String get aiFieldMembers => 'Members';

  @override
  String get aiFieldStudentNo => 'Student ID';

  @override
  String get aiFieldRole => 'Role';

  @override
  String get aiFieldSemester => 'Term';

  @override
  String get aiFieldPeriods => 'Class periods';

  @override
  String get aiFieldMeetings => 'Meeting times';

  @override
  String get aiFieldItems => 'Questions';

  @override
  String get aiFieldTags => 'Tags';

  @override
  String get aiFieldVisible => 'Visible to students';

  @override
  String get aiFieldPinned => 'Pinned';

  @override
  String get aiFieldReleased => 'Grades released';

  @override
  String get aiFieldDuration => 'Duration';

  @override
  String get aiFieldEnabled => 'Enabled';

  @override
  String get aiFieldLanguage => 'Language';

  @override
  String get aiFieldStart => 'Start date';

  @override
  String get aiFieldEnd => 'End date';

  @override
  String get aiFieldOrder => 'Order';

  @override
  String get aiFieldInvites => 'People still to join';

  @override
  String get aiFieldJoinCode => 'Join code';

  @override
  String get aiFieldJoinCodeOn => 'Join code on';

  @override
  String get aiFieldFrozen => 'List frozen';

  @override
  String get aiFieldItemNo => 'Question no.';

  @override
  String get aiFieldReason => 'Reason';

  @override
  String get aiFieldNote => 'Note';

  @override
  String get aiFieldWeights => 'Weights';

  @override
  String get aiFieldRule => 'Alert rule';

  @override
  String get aiFieldShared => 'Shared';

  @override
  String get aiFieldProgress => 'Practice progress';

  @override
  String get aiFieldSchool => 'School';

  @override
  String get aiFieldItemCount => 'Questions';

  @override
  String get aiFieldPush => 'Push notifications';

  @override
  String get aiFieldNotifyPrefs => 'What to notify about';

  @override
  String get aiFieldTimetableVisible => 'Who sees the timetable';

  @override
  String get aiFieldFriendRequests => 'Friend requests';

  @override
  String get aiFieldOpen => 'Open';

  @override
  String get aiFieldReplies => 'Comments open';

  @override
  String get aiFieldHour => 'Reminder hour';

  @override
  String get aiFieldBanned => 'Banned';

  @override
  String get aiFieldArchived => 'Archived';

  @override
  String get aiFieldNotice => 'Notice';

  @override
  String get aiFieldOnTime => 'On time (minutes)';

  @override
  String get aiFieldLate => 'Late (minutes)';

  @override
  String get aiFieldWeekdays => 'Days';

  @override
  String get aiFieldTimeOfDay => 'Time of day';

  @override
  String get aiFieldSettings => 'Settings';

  @override
  String get aiFieldAuditing => 'Auditing';

  @override
  String get aiFieldRevision => 'Revision allowed';

  @override
  String get aiFieldUntil => 'Until';

  @override
  String get aiFieldAutoOpen => 'Opens by itself';

  @override
  String get aiFieldRecordLate => 'Record lateness';

  @override
  String get aiFieldOnHome => 'Shown on students’ home';

  @override
  String get aiFieldRegion => 'Term region';

  @override
  String get aiFieldExtraTime => 'Extra time (seconds)';

  @override
  String get aiFieldTimePercent => 'Time allowed (%)';

  @override
  String get aiFieldMakeupStart => 'Make-up starts';

  @override
  String get aiFieldMakeupEnd => 'Make-up ends';

  @override
  String get aiFieldDecision => 'Early-warning decision';

  @override
  String get aiFieldCareSent => 'Care message sent';

  @override
  String get aiFieldByHand => 'Graded by hand';

  @override
  String get aiFieldKeyBefore => 'Key before';

  @override
  String get aiFieldKeyAfter => 'Key after';

  @override
  String get aiFieldCorrection => 'Correction';

  @override
  String get aiFieldPeer => 'Peer review settings';

  @override
  String get aiFieldExamSettings => 'Exam settings';

  @override
  String get aiFieldRadius => 'Check-in radius (m)';

  @override
  String get aiFieldDrawn => 'Number drawn';

  @override
  String get aiFieldDrawScope => 'Drawn from';

  @override
  String get aiFieldRevealed => 'Answers shown';

  @override
  String get aiFieldShowNames => 'Show names';

  @override
  String get aiFieldAnswerMode => 'Answered by';

  @override
  String get aiFieldRun => 'Run';

  @override
  String get aiFieldImagesUntil => 'Photos kept until';

  @override
  String get aiFieldAnswered => 'Marked answered';

  @override
  String get aiFieldHidden => 'Hidden from students';

  @override
  String get aiFieldReviewStep => 'Review step';

  @override
  String get aiFieldUsername => 'Username';

  @override
  String get aiFieldUser => 'Person';

  @override
  String get aiFieldNumberState => 'Student ID state';

  @override
  String get aiFieldNumberTaken => 'Student ID already in use on joining';

  @override
  String get aiFieldStudents => 'Students';

  @override
  String get aiFieldIndividual => 'Individually';

  @override
  String get aiFieldDid => 'Action';

  @override
  String get aiDidClassEnd => 'Class ended';

  @override
  String get aiDidFeedback => 'Class feedback';

  @override
  String get aiDidFeedbackReset => 'Class feedback cleared';

  @override
  String get aiDidPulse => '30-second understanding check started';

  @override
  String get aiDidPulseEnd => 'Understanding check ended early';

  @override
  String get aiDidQa => 'Q&A wall';

  @override
  String get aiDidQaClear => 'Q&A wall cleared';

  @override
  String get aiDidQaQuestion => 'A question on the Q&A wall';

  @override
  String get aiDidDraw => 'Random draw';

  @override
  String get aiDidDiscuss => 'Peer discussion started';

  @override
  String get aiDidRevote => 'Second vote started';

  @override
  String get aiDidFollowUp => 'Follow-up question opened';

  @override
  String get aiFieldOther => 'Content';

  @override
  String get aiTargetTimetable => 'Timetable';

  @override
  String get aiTargetProfile => 'Settings';

  @override
  String get aiTargetNotifications => 'Notifications';

  @override
  String get aiTargetPeriods => 'Class periods';

  @override
  String get aiTargetFriend => 'Friend';

  @override
  String get aiTargetBlock => 'Blocked person';

  @override
  String get aiTargetCalendar => 'Calendar subscription';

  @override
  String get aiTargetQuestionSet => 'Question set';

  @override
  String get aiTargetReview => 'Review';

  @override
  String get aiTargetStudyPlan => 'Study plan';

  @override
  String get aiTargetSubmission => 'Submission';

  @override
  String get aiTargetMembership => 'Course membership';

  @override
  String get aiTargetAnnouncement => 'Announcement';

  @override
  String get aiTargetDiscussion => 'Discussion';

  @override
  String get aiTargetMessage => 'Message';

  @override
  String get aiTargetCourse => 'Course settings';

  @override
  String get aiTargetFolder => 'Chapter';

  @override
  String get aiTargetActivity => 'Question or exam';

  @override
  String get aiTargetAssignment => 'Assignment';

  @override
  String get aiTargetGroup => 'Group';

  @override
  String get aiTargetMember => 'Student';

  @override
  String get aiTargetStaff => 'Teaching staff';

  @override
  String get aiTargetRoster => 'Roster';

  @override
  String get aiTargetLive => 'In class';

  @override
  String get aiTargetAttendance => 'Attendance';

  @override
  String get aiTargetSchedule => 'Attendance schedule';

  @override
  String get aiTargetGrade => 'Grade';

  @override
  String get aiTargetGradeScheme => 'Grade scheme';

  @override
  String get aiTargetAlert => 'Alert';

  @override
  String get aiTargetAdmin => 'Admin console';

  @override
  String get aiTargetOther => 'Other';

  @override
  String aiFieldChanged(String field) {
    return '$field: changed';
  }

  @override
  String aiFieldPeriodsValue(int n) {
    return 'Period no. $n';
  }

  @override
  String get importReportHint =>
      'Chihlee teachers: export a roll-call sheet from the course system as Excel, Word, RTF or CSV. PDF is not supported, and the seating chart has no students in it. Zuvio\'s attendance file works too. Classes and absences are not imported.';

  @override
  String get importFromChihlee => 'Student IDs and names were read from the school report; classes and absences are not imported.';

  @override
  String get importFromZuvio =>
      'Student IDs and names were read from Zuvio\'s attendance file; school email addresses and attendance records are not imported.';

  @override
  String importNoNames(int n) {
    return '$n students have no name and will be shown by the start of their email. Add the names to the file and import it again.';
  }

  @override
  String importNoName(String name) {
    return 'No name; shown as “$name” for now';
  }

  @override
  String importUnclearNames(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n names have', one: '1 name has');
    return '$_temp0 a character that could not be read, shown as 〓. Correct the name in the file and import it again.';
  }

  @override
  String get importEditName => 'Edit name';

  @override
  String importUnclearNamesHere(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n names have', one: '1 name has');
    return '$_temp0 a character that could not be read, shown as 〓.';
  }

  @override
  String get importNameUnclear => 'The name has a character that could not be read';

  @override
  String get v_roster_validation_fileUnreadable => 'This file could not be read. Download it again and retry';

  @override
  String get v_roster_validation_fileUnsupported => 'This kind of file is not supported. Use Excel, CSV, Word or RTF';

  @override
  String get v_roster_validation_fileNoStudents => 'This file has no student data. Export a roll-call sheet instead';

  @override
  String get importMatchHint =>
      'A list with only student IDs is compared with the IDs students entered after joining; no accounts are created. Have students join with the join code and their own account.';

  @override
  String get matchBanner =>
      'This list has only student IDs, so it is compared with students who already joined; no accounts or invitations are created.';

  @override
  String matchTotalMatched(int n) {
    return 'Confirmed $n';
  }

  @override
  String matchTotalConfirm(int n) {
    return 'ID and name match $n';
  }

  @override
  String matchTotalNameDiffers(int n) {
    return 'Different name $n';
  }

  @override
  String matchTotalNoName(int n) {
    return 'No name to check $n';
  }

  @override
  String matchTotalConflicts(int n) {
    return 'Settle on the roster $n';
  }

  @override
  String matchTotalNotJoined(int n) {
    return 'Not joined $n';
  }

  @override
  String get matchStatusMatched => 'ID already confirmed';

  @override
  String get matchStatusConfirm => 'ID and name match';

  @override
  String matchStatusNameDiffers(String name) {
    return 'Different name: the account shows \"$name\". Select it only if this is the same person.';
  }

  @override
  String get matchStatusNoName => 'No name on the list; please verify';

  @override
  String get matchStatusConflict => 'More than one student may be using this ID or name. Settle it on the roster';

  @override
  String get matchStatusNotJoined => 'Has not joined the course, or has not entered a student ID';

  @override
  String matchSelectDiffers(int n) {
    return 'Select all $n with a different name';
  }

  @override
  String matchSelectNoName(int n) {
    return 'Select all $n without a name';
  }

  @override
  String matchConfirmButton(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: 'Confirm $n IDs', one: 'Confirm 1 ID');
    return '$_temp0';
  }

  @override
  String get matchGroupsButton => 'Apply groups';

  @override
  String get matchMissingNote => 'They may have entered no ID or a wrong one, or may not be on this list. Nobody is removed.';

  @override
  String matchDone(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: 'Confirmed $n students\' IDs', one: 'Confirmed 1 student\'s ID');
    return '$_temp0';
  }

  @override
  String matchChanged(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return '$_temp0 changed after the preview and were not confirmed. Import the file again to see the latest state.';
  }

  @override
  String get v_roster_validation_fileMissingColumns => 'No student ID or email column was found. Check the row of column names';

  @override
  String get importIntroCsv =>
      'Choose a CSV file (UTF-8). The row of column names needs student_no or email, or a single column of student IDs.';

  @override
  String get importWebHint => 'To import Excel, Word or RTF files, or files from Chihlee or Zuvio, open UniCou in a web browser.';

  @override
  String get v_roster_validation_fileNeedsWeb => 'This file is not UTF-8 text. Open UniCou in a web browser to import it';

  @override
  String get savedRosterTitle => 'Saved class list';

  @override
  String savedRosterInfo(int n, String date) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students', one: '1 student');
    return '$_temp0, saved $date';
  }

  @override
  String savedRosterToConfirm(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n students who joined are', one: '1 student who joined is');
    return '$_temp0 on the saved list and can be confirmed';
  }

  @override
  String get savedRosterNone => 'No new student IDs to confirm.';

  @override
  String get savedRosterCompare => 'Compare with the list';

  @override
  String get savedRosterDelete => 'Delete saved list';

  @override
  String get savedRosterDeleteConfirm =>
      'This cannot be undone, but you can import the file again. Confirmed student IDs are not affected.';

  @override
  String get savedRosterKeepNote =>
      'Keep this list to compare students who join later without choosing the file again; you still confirm them. Only student IDs, names and groups are saved, and they are deleted when the term ends, the course is archived, or after 210 days. It replaces a list you saved before.';

  @override
  String get savedRosterKeep => 'Keep list';

  @override
  String get savedRosterKept => 'List saved. After more students join, compare again from the import page.';

  @override
  String get examMonitorGateNoFullscreen =>
      'Web: this exam asks for full screen, but this browser has none. The questions show as usual, and it is recorded that this browser does not support it';

  @override
  String get examMonitorGateAndroid =>
      'Android app: split screen, screenshots (Android 14 and later) and screen recording (Android 15 and later)';

  @override
  String get examMonitorGateIos => 'iOS app: side by side with another app (iPad), screenshots, screen recording or mirroring';

  @override
  String get examMonitorGateBeat =>
      'Whether monitoring keeps running: it reports about once a minute; missing time only shows as missing data, not as suspicious';

  @override
  String get examMonitorNotRecordedWeb =>
      'Not recorded: what you paste, copy or drop, screenshots, screen recording, and what you do in other tabs or programs.';

  @override
  String get examMonitorNotRecordedApp => 'Not recorded: copying and pasting, and what you do in other apps.';

  @override
  String get examMonitorNotRecordedDesktop =>
      'Not recorded: copying and pasting, screenshots, screen recording, and what you do in other programs.';

  @override
  String get examMonitorCaptureAndroid => 'While you answer, the system keeps this page out of screenshots and recordings.';

  @override
  String get examMonitorCaptureWindows =>
      'While you answer, UniCou asks Windows to leave this window out of screenshots, recordings, screen sharing and remote help; whether that works depends on the system.';

  @override
  String get examFullscreenCovered => 'This exam is answered in full screen; the questions show once you enter it';

  @override
  String get examFullscreenRefused =>
      'The browser did not enter full screen, so the questions show as usual; the time outside it is recorded';

  @override
  String get examFocusCovered => 'Return to this window to continue';

  @override
  String get examMonitorSignalPasteInternal => 'Paste of text copied on this paper';

  @override
  String get examMonitorSignalNoFullscreen => 'Not in full screen';

  @override
  String get examMonitorSignalOther => 'Other record';

  @override
  String examMonitorSignalTotal(String duration) {
    return '$duration in all';
  }

  @override
  String examMonitorLeftNoReturn(String duration) {
    return 'Left the paper for $duration; no return was reported';
  }

  @override
  String get examMonitorLeftUnknown => 'Left the paper, for an unknown time';

  @override
  String get examMonitorAfterSubmit => 'after the hand-in';

  @override
  String get examMonitorColData => 'Monitoring data';

  @override
  String examMonitorDataNone(String duration) {
    return 'No monitoring data ($duration)';
  }

  @override
  String examMonitorDataGaps(String duration) {
    return '$duration of data missing';
  }

  @override
  String get examMonitorDataOk => 'Complete';

  @override
  String get examMonitorDataUnknown => 'Not reported by the app';

  @override
  String get examMonitorDataHelp =>
      'No data or missing data does not mean cheating: the network may have been unstable, the device asleep, the browser paused by the system, or the app an older version.';

  @override
  String examMonitorLastSeen(String time) {
    return 'Last report $time';
  }

  @override
  String examMonitorBlurTotal(String duration) {
    return 'Window out of focus for $duration';
  }

  @override
  String examMonitorNoFullscreenTotal(String duration) {
    return 'Not in full screen for $duration';
  }

  @override
  String get examMonitorFullscreenUnsupported => 'Browser has no full screen';

  @override
  String get examMonitorWhyLeave =>
      'The paper was not in front for a while. It can also be a call, a system notice or switching by accident.';

  @override
  String get examMonitorWhyNoReturn =>
      'After leaving, this device never reported a return. It can also be an empty battery, a lost connection, a closed tab or a change of device.';

  @override
  String get examMonitorWhyMultiDevice =>
      'The same paper was opened on another device or in another browser. It can also be a change of device or cleared browser data.';

  @override
  String get examMonitorWhyPaste =>
      'Text that did not come from this paper was pasted or dropped. It can also be the student\'s own draft from elsewhere, or text copied here before the page was reloaded.';

  @override
  String get examMonitorWhyFullscreenExit =>
      'The full screen the exam asks for was left. It can also be the Esc key, a system notice or the browser ending it by itself.';

  @override
  String get examMonitorWhyMultiWindow =>
      'The paper was shown beside another app. It can also be a system gesture by accident, or a device already in split screen.';

  @override
  String get examMonitorWhyScreenshot => 'The system reported a screenshot. It can also be keys pressed together by accident.';

  @override
  String get examMonitorWhyRecording =>
      'The system reported that the screen was being recorded or mirrored. It can also be a device that was already connected to another screen.';

  @override
  String get examPrintBlank => 'Exam pages cannot be printed';

  @override
  String get examMonitorSignalDrop => 'Dropped text';

  @override
  String get examMonitorSignalDropInternal => 'Dropped text of this paper';

  @override
  String get examMonitorSignalPrint => 'Printing';

  @override
  String get examMonitorSignalMultiScreen => 'Several screens';

  @override
  String get examMonitorWhyPrint => 'Printing was opened during the exam. It may also be an accidental Ctrl+P.';

  @override
  String get examMonitorSignalPicker => 'Camera, photo or file picker for an answer';

  @override
  String examMonitorPickerTotal(String duration) {
    return 'Camera or file picker open for $duration';
  }

  @override
  String examMonitorAfterSubmitTotals(String facts) {
    return 'After the hand-in (while still open to changes): $facts';
  }

  @override
  String examMonitorAfterLeaves(int count, String duration) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count times', one: 'once');
    return 'left the paper $_temp0, $duration in all';
  }

  @override
  String examMonitorAfterSignals(int count) {
    String _temp0 = intl.Intl.pluralLogic(count, locale: localeName, other: '$count other records', one: '1 other record');
    return '$_temp0';
  }

  @override
  String get sebAlwaysFullscreen => 'The exam is always in full screen; students cannot minimize it or turn it into a window.';

  @override
  String get tatAlwaysLocked =>
      'Take a Test always locks down the PC in full screen; students cannot minimize it or switch to other programs.';

  @override
  String get outboxExamSavedAll => 'Your time is over. The server has your answers saved, and they will be graded.';

  @override
  String get outboxExamSavedOnly =>
      'This submission did not go through. The answers already saved or submitted on the server will be graded; changes on this device that did not arrive are not included. If in doubt, contact your teacher.';

  @override
  String get appearanceToLight => 'Switch to light';

  @override
  String get appearanceToDark => 'Switch to dark';

  @override
  String get examEntryIntro => 'Before you start, check that this is you and the exam you came for.';

  @override
  String get examEntryName => 'Name';

  @override
  String get examEntryStudentNo => 'Student ID';

  @override
  String get examEntryStudentNoNone => 'Not set';

  @override
  String get examEntryAccount => 'Account';

  @override
  String get examEntryQuestions => 'Questions';

  @override
  String get examEntryEnds => 'Ends at';

  @override
  String get examEntryNoLimit => 'No time limit';

  @override
  String get examEntryClock => 'The time keeps running while you are on this page.';

  @override
  String get examEntryStart => 'Start';

  @override
  String get examEntryLeave => 'Not you? Leave the exam';

  @override
  String get examPageSize => 'Questions per page';

  @override
  String get examPageSizeAll => 'All on one page';

  @override
  String get examPageSizeOwn => 'Another number';

  @override
  String get examPageSizeOwnLabel => 'Questions per page (1 to 50)';

  @override
  String get examSetTiming => 'How time is counted';

  @override
  String get examSetTimingPersonal => 'Each student\'s own';

  @override
  String get examSetTimingClass => 'Class ends together';

  @override
  String get examSetTimingPersonalHint => 'Time starts when each student presses Start, so a late starter still gets the full length.';

  @override
  String get examSetTimingClassHint => 'Time starts when the exam opens and everyone ends together, so a late starter gets less.';

  @override
  String get examSetTimingPersonalNoLimit =>
      'No time limit: there is no countdown. Students can write until the latest end, or until you end the exam.';

  @override
  String get examSetTimingClassNoLimit => 'No time limit: there is no countdown. Students can write until you end the exam.';

  @override
  String get examSetLatestEnd => 'Latest end (optional)';

  @override
  String get examSetLatestEndNone => 'Not set';

  @override
  String get examSetLatestEndHint =>
      'The exam ends at this time, so a late starter gets only the time left. Without it, the exam runs until you end it. Taipei time (UTC+8).';

  @override
  String get examSetLatestEndPast => 'The latest end must be in the future';

  @override
  String get examSetReview => 'What students see after the exam';

  @override
  String get examSetReviewFull => 'Everything, with the key and explanations';

  @override
  String get examSetReviewPaper => 'The questions and their own answers';

  @override
  String get examSetReviewScore => 'The total score only';

  @override
  String get examSetReviewFullHint =>
      'After handing in: the questions and their own answers. Once results are revealed: also scores, the key and explanations.';

  @override
  String get examSetReviewPaperHint =>
      'After handing in: the questions and their own answers. Once results are revealed: also the total and each question\'s score. The key and explanations are never shown.';

  @override
  String get examSetReviewScoreHint =>
      'After handing in, the questions and answers are no longer shown. Once results are revealed: the total score only.';

  @override
  String get examSetScoreOnSubmit => 'Show the score right after handing in';

  @override
  String get examSetScoreOnSubmitHint =>
      'Counts only what is marked automatically and says how many questions wait for you. The key stays hidden until results are revealed.';

  @override
  String get examTeachClassEndTitle => 'The latest end has passed';

  @override
  String get examTeachClassEndBody => 'Set a new latest end, or leave it empty to let the exam run until you end it.';

  @override
  String get examTeachReopenNote => 'Students who already started keep their original start time; their time does not start again.';

  @override
  String get examTeachScheduleWhole => 'Open for (then the exam ends for everyone)';

  @override
  String examTeachScheduleEach(String length) {
    return 'Each student still has $length from their own start.';
  }

  @override
  String get examTeachScheduleEarlier => 'If this differs from the latest end, the earlier one counts.';

  @override
  String get examTeachScheduleEndPast => 'The latest end must be after the opening time';

  @override
  String examTeachMinutes(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n minutes', one: '1 minute');
    return '$_temp0';
  }

  @override
  String examTeachEach(String length) {
    return '$length each';
  }

  @override
  String examTeachLatestEnd(String time) {
    return 'Ends $time at the latest';
  }

  @override
  String get examTeachOwnTimeNote => 'Counted from each student\'s own start, so students end at different times.';

  @override
  String examTeachExtend(int n) {
    return '+$n s for everyone';
  }

  @override
  String get examTeachExtendNote =>
      'Added time lengthens every student\'s time, and the latest end if there is one. Papers already handed in or collected stay closed.';

  @override
  String get examTeachStopConfirm =>
      'Students still writing stop at once, even with time of their own left; the answers on screen are handed in. Students who have not started can no longer start.';

  @override
  String get examTeachStopExtended =>
      'Everyone else stops at once, even with time of their own left. These students have extra time and can go on until:';

  @override
  String get examTeachStopKeepExtra => 'End, keep extra time';

  @override
  String get examTeachRevealRunning =>
      'Some students still have time left, extra time or a make-up. Results can be revealed once it is over.';

  @override
  String get examTeachTimeUp => 'Time up, not handed in';

  @override
  String get examTeachExtraHint => 'Added to the student\'s own time; the latest end, if there is one, moves by the same amount for them.';

  @override
  String get examTeachMakeupHint =>
      'Students get the full length from their own start, but no later than the end of the make-up. To allow a later start, make the period longer than the exam.';

  @override
  String get examTeachMakeupHintNoLimit => 'Students can write until the make-up period ends.';

  @override
  String get examTeachMakeupLength => 'Make-up period in minutes (up to 180)';

  @override
  String get examTeachMakeupOpenHint =>
      'A make-up is running: extra time lengthens the student\'s time, but not past the end of the make-up.';

  @override
  String get examPagePrev => 'Previous';

  @override
  String get examPageNext => 'Next';

  @override
  String examPageOf(int n, int total) {
    return 'Page $n of $total';
  }

  @override
  String get examQuestionList => 'Questions';

  @override
  String get examQuestionListHide => 'Hide the question list';

  @override
  String examQuestionListCount(int answered, int total) {
    return 'Questions $answered/$total';
  }

  @override
  String get examMark => 'Mark';

  @override
  String get examMarked => 'Marked';

  @override
  String get examListAnswered => 'Answered';

  @override
  String get examListUnanswered => 'Not answered';

  @override
  String get examReview => 'Review and submit';

  @override
  String get examReviewTitle => 'Review your answers';

  @override
  String examReviewMarked(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n items marked', one: '1 item marked');
    return '$_temp0';
  }

  @override
  String get examReviewClear => 'Every question is answered and none is marked.';

  @override
  String get examReviewHint => 'Choose a number to go to its question.';

  @override
  String get examReviewBack => 'Back to questions';

  @override
  String get examReceiptResults => 'Your score and explanations appear once the teacher reveals them.';

  @override
  String get examReceiptSubmittedAt => 'Submitted at';

  @override
  String get examReceiptAnswered => 'Answered';

  @override
  String get examReceiptTotalPoints => 'Full marks';

  @override
  String get examReceiptEarlyScore => 'Score so far';

  @override
  String get examReceiptMyAnswers => 'My answers';

  @override
  String get examMyDuration => 'Length';

  @override
  String examMyDurationMinutes(int minutes) {
    return '$minutes min';
  }

  @override
  String examMyDurationSeconds(int minutes, int seconds) {
    return '$minutes min $seconds s';
  }

  @override
  String get examMyLatestEnd => 'Ends at the latest';

  @override
  String get examMyClock => 'Your time starts when you start the exam. Staying on this page does not use any of it.';

  @override
  String examMyShort(int minutes) {
    return 'About $minutes min are left before the exam ends for everyone, so starting now gives you less than the full time.';
  }

  @override
  String get examMyShortLast => 'Less than a minute is left before the exam ends for everyone.';

  @override
  String get examMyResultsScore => 'Your score appears once the teacher reveals it.';

  @override
  String get examMyResultsTotal => 'Your total score appears once the teacher reveals it.';

  @override
  String get examMyNoQuestions => 'This exam does not show its questions or your answers afterwards.';

  @override
  String examMyEarlyPending(int n) {
    String _temp0 = intl.Intl.pluralLogic(n, locale: localeName, other: '$n answers are', one: '1 answer is');
    return '$_temp0 still to be graded, so your score may change.';
  }

  @override
  String examReviewUploading(int n) {
    String _temp0 = intl.Intl.pluralLogic(
      n,
      locale: localeName,
      other: '$n pictures are still uploading and will not be included if you submit now',
      one: '1 picture is still uploading and will not be included if you submit now',
    );
    return '$_temp0';
  }

  @override
  String get examPictureLate =>
      'This picture finished uploading after you submitted, so it was not included. If the submission does not go through, it is added to your answer automatically.';

  @override
  String get examPictureLateAdd => 'Add the picture (you must submit again)';

  @override
  String get examReceiptPictureLeftOut => 'A picture that had not finished uploading when you submitted was not included.';

  @override
  String get examListOnPage => 'On this page';

  @override
  String get examTimeHide => 'Hide time';

  @override
  String get examTimeShow => 'Show time';

  @override
  String get v_exam_validation_pageSize => 'Questions per page must be a whole number from 1 to 50';

  @override
  String get v_exam_validation_review => 'Choose what students see after the exam';

  @override
  String get v_exam_validation_timing => 'Choose how the time is counted';

  @override
  String get v_exam_validation_latestEndAt =>
      'The latest end must be after now and after the opening time, and only applies to exams timed from each student’s start';

  @override
  String get v_exam_validation_scoreOnSubmit => 'The setting for showing the score after hand-in is not valid';

  @override
  String get v_exam_validation_extendNoLimit => 'This exam has no time limit and no latest end, so there is nothing to extend';

  @override
  String get actSaveAndNew => 'Save and add another';

  @override
  String get actSavedNext => 'Saved. You can add the next question';

  @override
  String get hwGradeOpenFile => 'Open file';

  @override
  String get hwGradeNothingToOpen => 'No file or link was handed in';

  @override
  String get liveProjectorNewWindow => 'Project in a new window';

  @override
  String get liveProjectorNewWindowBlocked => 'The browser blocked the new window. Allow pop-ups for this site and try again';

  @override
  String get actNewExam => 'New exam';

  @override
  String get bankQuestions => 'Questions';

  @override
  String get bankExams => 'Exams';

  @override
  String get bankNoExams => 'No exams yet';

  @override
  String get bankPickExam => 'Pick an exam on the left, or add one';

  @override
  String get liveProjectShort => 'Project';

  @override
  String get hubGroupStudents => 'Students';

  @override
  String get hubGroupResults => 'Grades & statistics';

  @override
  String get liveShowKey => 'Show answer key';

  @override
  String get liveHideKey => 'Hide answer key';

  @override
  String get qsetOptionsSingleHint => 'Tick the box to mark the correct answer (optional)';

  @override
  String get tatGateHow =>
      'The screen locks first, then the exam appears above the lock screen. If you only see the lock screen, sign in to the PC again and follow the note in the Take a Test window.';

  @override
  String get tatUnlockedWaiting => 'Waiting for Take a Test to lock the PC…';

  @override
  String get tatUnlockedTitle => 'Take a Test did not lock this PC';

  @override
  String get tatUnlockedBody =>
      'The exam cannot start in this window. Possible causes: the PC is managed in a way that prevents locking, or it is a remote or virtual PC.';

  @override
  String get tatUnlockedRetry => 'Lock again';

  @override
  String get tatUnlockedRetryHint => 'The exam opens by itself once the PC is locked.';

  @override
  String get tatUnlockedRetryFailed => 'Locking failed. Try again.';

  @override
  String get tatUnlockedRetryRefused =>
      'Take a Test reports that the PC is locked, but the exam environment could not be verified. Try again later.';

  @override
  String get tatUnlockedElse => 'If it still does not lock, close this window, use another Windows PC and notify your teacher.';

  @override
  String get tatUnlockedElseSeb =>
      'If it still does not lock, close this window, use another Windows PC or open the exam in Safe Exam Browser, and notify your teacher.';

  @override
  String get tatUnlockedIt => 'For IT staff';

  @override
  String get tatUnlockedItPolicies =>
      'If any step of the lock-down fails, Take a Test does not lock the PC at all. According to Microsoft, these Group Policies must not be configured:';

  @override
  String get tatUnlockedItUac => 'User Account Control: Run all administrators in Admin Approval Mode (must not be disabled)';

  @override
  String get tatUnlockedItLog =>
      'Log (enable it first): Event Viewer > Applications and Services Logs > Microsoft > Windows > Management-SecureAssessment > Operational';

  @override
  String get examCoverSetting => 'Hide questions when the window is not in use';

  @override
  String get examWatermarkSetting => 'Watermark';

  @override
  String get sebUncoverConfirm => 'It cannot be turned on again during this exam.';

  @override
  String get examNoLimitsTitle => 'Students without limits';

  @override
  String get examNoLimitsAdd => 'Add a student';

  @override
  String sebStudentRemove(String name) {
    return 'Remove $name';
  }

  @override
  String get sebUncoverOk => 'Turn off';

  @override
  String get examMonitorNoLimits => 'No limits';

  @override
  String get examMonitorGateCover => 'Questions are hidden while the window is not in use; time and saving go on';

  @override
  String get examMonitorGateWatermark => 'Your student number is shown over the paper, or your name if you have none';

  @override
  String get examMonitorGatePrint => 'Printing and dropped text; prints come out blank';

  @override
  String get examMonitorGateScreens => 'Whether several screens are in use (Chrome and Edge only)';

  @override
  String get examMonitorGateItems => 'Roughly how long you spend on each question and how often you change it';
}
