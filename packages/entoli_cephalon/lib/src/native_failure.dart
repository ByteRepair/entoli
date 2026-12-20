import "package:entoli_core/model/cephalon/desktop_host.dart"
    show DesktopFailure;
import "package:flutter/services.dart" show PlatformException;

extension NativeFailures<T> on Future<T> {
  /// This call to the native half, its error as a [DesktopFailure].
  Future<T> get orDesktopFailure async {
    try {
      return await this;
    } on PlatformException catch (e, stack) {
      Error.throwWithStackTrace(DesktopFailure(e.code, e.message ?? ""), stack);
    }
  }
}
