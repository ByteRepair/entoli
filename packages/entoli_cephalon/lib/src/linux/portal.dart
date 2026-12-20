import "dart:async";
import "dart:math";

import "package:dbus/dbus.dart";

/// The portal ended a request some way other than success: the user
/// cancelled it (1), or it ended otherwise (2).
class PortalCancelled implements Exception {
  const PortalCancelled(this.method, this.response);

  final String method;
  final int response;

  bool get byUser => response == 1;

  @override
  String toString() => "$method ended with response $response";
}

/// xdg-desktop-portal over the session bus. A portal method answers at once
/// with a request object; its result comes later, in that object's
/// `Response` signal.
class Portal {
  Portal(this.bus, {this.appId = "io.byterepair.entoli"});

  static const name = "org.freedesktop.portal.Desktop";
  static final path = DBusObjectPath("/org/freedesktop/portal/desktop");

  final DBusClient bus;

  /// What the portal knows this app by: the desktop entry's basename.
  final String appId;

  final _random = Random.secure();
  Future<String>? _owner;

  DBusRemoteObject get object => DBusRemoteObject(bus, name: name, path: path);

  /// The portal's unique name, which every signal is matched against so
  /// that no other peer can answer for it.
  Future<String> owner() async {
    final owner = _owner ??= _connect();
    try {
      return await owner;
    } catch (_) {
      _owner = null;
      rethrow;
    }
  }

  Future<String> _connect() async {
    // An unsandboxed app names itself before its first portal call, since
    // the portal cannot tell it from its process. A portal before 1.19 has
    // no registry and guesses from the systemd scope.
    try {
      await bus.callMethod(
        destination: name,
        path: path,
        interface: "org.freedesktop.host.portal.Registry",
        name: "Register",
        values: [DBusString(appId), DBusDict.stringVariant({})],
        replySignature: DBusSignature(""),
      );
    } on DBusMethodResponseException catch (_) {}
    final owner = await bus.getNameOwner(name);
    if (owner == null) throw StateError("No desktop portal is running.");
    return owner;
  }

  /// A token for a handle's last element, unique and not guessable.
  String token() => "entoli${_random.nextInt(1 << 32)}";

  /// Calls [method] of [interface] with [args], then [options], the vardict
  /// every portal method ends with, and answers the results of its
  /// `Response`. Throws [PortalCancelled] for any response but success.
  Future<Map<String, DBusValue>> request(
    String interface,
    String method,
    List<DBusValue> args, [
    Map<String, DBusValue> options = const {},
  ]) async {
    final owner = await this.owner();
    final token = this.token();
    final sender = bus.uniqueName.substring(1).replaceAll(".", "_");
    final expected = DBusObjectPath(
      "/org/freedesktop/portal/desktop/request/$sender/$token",
    );
    final response = Completer<DBusSignal>();
    StreamSubscription<DBusSignal> listen(DBusObjectPath handle) =>
        DBusSignalStream(
          bus,
          sender: owner,
          interface: "org.freedesktop.portal.Request",
          name: "Response",
          path: handle,
          signature: DBusSignature("ua{sv}"),
        ).listen(
          (signal) {
            if (!response.isCompleted) response.complete(signal);
          },
          onError: (Object e, StackTrace s) {
            if (!response.isCompleted) response.completeError(e, s);
          },
        );

    // Subscribed before the call, so a quick answer is not missed.
    var subscription = listen(expected);
    try {
      final reply = await bus.callMethod(
        destination: name,
        path: path,
        interface: interface,
        name: method,
        values: [
          ...args,
          DBusDict.stringVariant({
            ...options,
            "handle_token": DBusString(token),
          }),
        ],
        replySignature: DBusSignature("o"),
      );
      final handle = reply.returnValues.single.asObjectPath();
      if (handle != expected) {
        // A portal before 0.9 picks the path itself.
        await subscription.cancel();
        subscription = listen(handle);
      }
      final signal = await response.future;
      final code = signal.values[0].asUint32();
      if (code != 0) throw PortalCancelled(method, code);
      return signal.values[1].asStringVariantDict();
    } finally {
      await subscription.cancel();
    }
  }

  /// Opens a session of [interface] by its `CreateSession`.
  Future<PortalSession> createSession(
    String interface, [
    Map<String, DBusValue> options = const {},
  ]) async {
    final results = await request(interface, "CreateSession", const [], {
      ...options,
      "session_handle_token": DBusString(token()),
    });
    // Declared an object path, but sent as a string by every portal.
    final handle = results["session_handle"];
    return PortalSession(this, switch (handle) {
      final DBusObjectPath path => path,
      final DBusString text => DBusObjectPath(text.value),
      _ => throw StateError("$interface named no session."),
    });
  }
}

/// A portal session, alive until closed or until this connection goes.
class PortalSession {
  PortalSession(this.portal, this.path);

  final Portal portal;
  final DBusObjectPath path;

  Future<void> close() async {
    try {
      await portal.bus.callMethod(
        destination: Portal.name,
        path: path,
        interface: "org.freedesktop.portal.Session",
        name: "Close",
        replySignature: DBusSignature(""),
      );
    } on DBusMethodResponseException catch (_) {
      // Already closed, by the portal or the user.
    }
  }
}
