/// The platforms' halves of the integrations, each over its own Pigeon
/// contract in `pigeons/`, or D-Bus on Linux. See `lib/AGENTS.md`.
library;

import "dart:io";

import "package:entoli_core/agent/integrations/integration.dart";
import "package:entoli_core/agent/integrations/location/ip_location.dart";

import "src/accounts/account_calendar.dart";
import "src/accounts/account_mail.dart";
import "src/calendar/android_calendar.dart";
import "src/calendar/apple_calendar.dart";
import "src/clock/android_clock.dart";
import "src/clock/apple_clock.dart";
import "src/compose/android_compose.dart";
import "src/email/apple_mail.dart";
import "src/files/phone_files.dart";
import "src/health/phone_health.dart";
import "src/linux/eds_calendar.dart";
import "src/linux/mpris_music.dart";
import "src/location/android_location.dart";
import "src/location/apple_location.dart";
import "src/messages/apple_messages.dart";
import "src/music/android_music.dart";
import "src/music/apple_music.dart";
import "src/music/windows_music.dart";

/// The integrations this device implements, one per kind. Where the
/// platform has its own source the fallback is not offered beside it: the
/// agent is never handed a guess where a fix was there to be had. Where it
/// has none, email and the calendar reach the user's account itself, which
/// they sign in to under the integration's pencil.
List<Integration> deviceIntegrations() => [
  if (Platform.isIOS || Platform.isMacOS)
    AppleLocation()
  else if (Platform.isAndroid)
    AndroidLocation()
  else
    IpLocation(),
  if (Platform.isIOS)
    IosCalendar()
  else if (Platform.isMacOS)
    AppleCalendar()
  else if (Platform.isAndroid)
    AndroidCalendar()
  else if (Platform.isLinux)
    EdsCalendar()
  else
    AccountCalendar(),
  if (Platform.isIOS) AppleClock() else if (Platform.isAndroid) AndroidClock(),
  if (Platform.isIOS || Platform.isMacOS)
    AppleMusic()
  else if (Platform.isAndroid)
    AndroidMusic()
  else if (Platform.isLinux)
    MprisMusic()
  else if (Platform.isWindows)
    WindowsMusic(),
  if (Platform.isMacOS)
    MacMail()
  else if (Platform.isIOS)
    AppleMail()
  else if (Platform.isAndroid)
    AndroidMail()
  else
    AccountMail(),
  if (Platform.isMacOS)
    MacMessages()
  else if (Platform.isIOS)
    IosMessages()
  else if (Platform.isAndroid)
    AndroidMessages(),
  if (Platform.isIOS || Platform.isAndroid) PhoneHealth(),
  // A desktop's cloud storage syncs to ordinary folders, which a work
  // folder grants with no integration.
  if (Platform.isIOS || Platform.isAndroid) PhoneFiles(),
];
