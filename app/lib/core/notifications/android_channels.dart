import '../../l10n/gen/app_localizations.dart';

/// Android notification channel of server pushes (course notifications, C-FBK-01): the FCM default channel in
/// AndroidManifest.xml, and `android.notification.channel_id` of every push the backend sends
/// (`ANDROID_CHANNEL_ID` in api/src/services/notify/fcm.ts). Keep the three in step.
const courseUpdatesChannelId = 'course_updates';

/// Small icon of every Android notification (res/drawable/ic_stat_notification.xml): the U of the mark, white on
/// transparent, since Android draws only its alpha. FCM's default in AndroidManifest.xml names it too.
const androidNotificationIcon = 'ic_stat_notification';

/// Android notification channel of class reminders (C-FBK-02), scheduled on the device.
const classReminderChannelId = 'class_reminders';

/// One Android notification channel (Android 8+); the name and description are what the system settings show.
class NotificationChannelSpec {
  const NotificationChannelSpec({required this.id, required this.name, required this.description});

  final String id;
  final String name;
  final String description;

  @override
  bool operator ==(Object other) =>
      other is NotificationChannelSpec && other.id == id && other.name == name && other.description == description;

  @override
  int get hashCode => Object.hash(id, name, description);
}

/// The app's channels named in [l10n] (SDD §22.29). Created at start-up and again when the language changes, so
/// a push arriving before the app is next opened already lands in course notifications.
List<NotificationChannelSpec> notificationChannels(AppLocalizations l10n) => [
  NotificationChannelSpec(id: courseUpdatesChannelId, name: l10n.pushChannelName, description: l10n.pushChannelDescription),
  NotificationChannelSpec(id: classReminderChannelId, name: l10n.reminderChannelName, description: l10n.reminderChannelDescription),
];
