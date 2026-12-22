/// The system clock a reminder is set against: AlarmManager on Android,
/// launchd on macOS, scheduled local notifications on iOS. Kotlin only nudges;
/// Dart decides what is due, and an alarm may have started the process before
/// [fired] was listening, so fired ids wait in Kotlin for [takeFired].
abstract interface class ReminderAlarms {
  /// The Android channels notifications post on; Kotlin spells its half of the
  /// ids itself.
  static const defaultChannel = "reminders";
  static const turnFailureChannel = "turns";

  /// How long a notification post may take before it is said to have failed;
  /// the fire path's only unbounded round trip.
  static const notifyTimeout = Duration(seconds: 10);

  bool get available;

  /// Whether the system clock fires a reminder with the process dead; where
  /// false, the reminders page says so.
  bool get schedules;

  /// Whether exact alarms are permitted now; false is common on Android 14+,
  /// leaving inexact alarms that can fire late under Doze.
  Future<bool> exactAllowed();

  /// Open the system settings where exact alarms are granted.
  Future<void> requestExact();

  /// Whether this app may post notifications at all (Android 13+).
  Future<bool> notificationsAllowed();

  /// Asked from the Reminders settings page, never a firing path: a
  /// cold-started process has no activity — see "Staying alive off screen" in
  /// `android/AGENTS.md`.
  Future<void> requestNotifications();

  /// Arms the clock at [at]; a repeating schedule names its [calendar], which
  /// launchd anchors to wall-clock time instead of a count. [label] and
  /// [chatId] are fixed at arm time on iOS, which posts while the process is
  /// dead; the wake platforms ignore both.
  Future<void> schedule(
    int requestCode,
    DateTime at, {
    String? calendar,
    String? label,
    String? chatId,
  });

  Future<void> cancel(int requestCode);

  /// The codes this port still holds that [wanted] does not name — jobs armed
  /// by a launch whose knowledge is gone, which on launchd would wake the app
  /// forever.
  Future<List<int>> staleCodes(Set<int> wanted);

  /// Whether a turn started right now could be held open; Android refuses a
  /// backgrounded app the foreground service that holds the process.
  Future<bool> canHoldTurn();

  /// Releases Android's hold on a process the alarm woke, so a wake with
  /// nothing to run does not hold it open for good.
  Future<void> doneFiring();

  /// Posts a notification; [chatId] rides on its content intent for
  /// [takeOpenChat], and [channel] picks the Android channel so the user can
  /// quiet turn failures without the reminders.
  Future<void> notify({
    required String title,
    required String body,
    String? chatId,
    String channel = ReminderAlarms.defaultChannel,
  });

  Future<List<String>> takeFired();

  Stream<void> get fired;

  /// The chat id of a completion notification tapped, held like the fires since
  /// the tap may have started the process.
  Future<String?> takeOpenChat();

  /// A tap arriving while the app is already up.
  Stream<String> get openChat;
}

/// A platform with no scheduling: every reminder is left to the in-process
/// timer.
class UnavailableReminderAlarms implements ReminderAlarms {
  const UnavailableReminderAlarms();

  @override
  bool get available => false;

  @override
  bool get schedules => false;

  @override
  Future<bool> exactAllowed() async => false;

  @override
  Future<void> requestExact() async {}

  @override
  Future<bool> notificationsAllowed() async => true;

  @override
  Future<void> requestNotifications() async {}

  @override
  Future<void> schedule(
    int requestCode,
    DateTime at, {
    String? calendar,
    String? label,
    String? chatId,
  }) async {}

  @override
  Future<void> cancel(int requestCode) async {}

  @override
  Future<List<int>> staleCodes(Set<int> wanted) async => const [];

  @override
  Future<bool> canHoldTurn() async => true;

  @override
  Future<void> doneFiring() async {}

  @override
  Future<void> notify({
    required String title,
    required String body,
    String? chatId,
    String channel = ReminderAlarms.defaultChannel,
  }) async {}

  @override
  Future<List<String>> takeFired() async => const [];

  @override
  Stream<void> get fired => const Stream<void>.empty();

  @override
  Future<String?> takeOpenChat() async => null;

  @override
  Stream<String> get openChat => const Stream<String>.empty();
}
