#if os(iOS)
  import Flutter
#else
  import FlutterMacOS
#endif

/// Sets up each integration's contract. One source for both Runners
/// (`sharedDarwinSource`).
public final class EntoliIntegrationsPlugin: NSObject, FlutterPlugin {
  /// Held for the life of the process: CoreLocation answers its delegate.
  private static var location: AppleLocation?

  public static func register(with registrar: FlutterPluginRegistrar) {
    #if os(iOS)
      let messenger = registrar.messenger()
    #else
      let messenger = registrar.messenger
    #endif
    let location = AppleLocation()
    AppleLocationApiSetup.setUp(binaryMessenger: messenger, api: location)
    self.location = location
  }
}
