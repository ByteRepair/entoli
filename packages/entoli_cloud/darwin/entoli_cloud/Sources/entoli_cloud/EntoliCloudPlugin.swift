#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// One source for both Runners (`sharedDarwinSource`).
public final class EntoliCloudPlugin: NSObject, FlutterPlugin {
  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let board = CloudBoard(events: NativeCloudBoardEvents(binaryMessenger: messenger))
    // Held by the messenger for the life of the engine.
    NativeCloudBoardSetup.setUp(binaryMessenger: messenger, api: board)
  }
}
