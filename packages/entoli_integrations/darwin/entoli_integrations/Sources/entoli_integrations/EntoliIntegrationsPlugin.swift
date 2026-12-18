#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Sets up each integration's contract. One source for both Runners
/// (`sharedDarwinSource`): what one platform alone has is set up there
/// alone, and the Dart side asks for nothing else.
public final class EntoliIntegrationsPlugin: NSObject, FlutterPlugin {
  /// Held for the life of the process: CoreLocation answers its delegate,
  /// and a compose sheet's delegate answers when it closes.
  private static var integrations: [AnyObject] = []

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let location = AppleLocation()
    AppleLocationApiSetup.setUp(binaryMessenger: messenger, api: location)
    let events = EventStore()
    let calendar = AppleCalendar(events)
    let tasks = AppleTasks(events)
    AppleCalendarApiSetup.setUp(binaryMessenger: messenger, api: calendar)
    AppleTasksApiSetup.setUp(binaryMessenger: messenger, api: tasks)
    #if os(iOS)
      let clock = AppleClock()
      let music = PhoneMusic()
      let mail = PhoneMail()
      let messages = PhoneMessages()
      let files = ExternalFiles()
      let health = AppleHealth()
      AppleClockApiSetup.setUp(binaryMessenger: messenger, api: clock)
      ExternalFilesApiSetup.setUp(binaryMessenger: messenger, api: files)
      HealthApiSetup.setUp(binaryMessenger: messenger, api: health)
      integrations = [location, calendar, tasks, clock, music, mail, messages, files, health]
    #else
      let music = MacMusic()
      let mail = MacMail()
      let messages = MacMessages()
      let history = MacMessageHistory()
      AppleMessageHistoryApiSetup.setUp(binaryMessenger: messenger, api: history)
      integrations = [location, calendar, tasks, music, mail, messages, history]
    #endif
    AppleMusicApiSetup.setUp(binaryMessenger: messenger, api: music)
    AppleMailApiSetup.setUp(binaryMessenger: messenger, api: mail)
    AppleMessagesApiSetup.setUp(binaryMessenger: messenger, api: messages)
  }
}
