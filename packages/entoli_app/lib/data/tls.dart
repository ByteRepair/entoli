// The TLS trust the app's network calls are made under: the system's root
// store first, the bundled Mozilla set once behind it, on Windows only, where
// a dart:io handshake never triggers schannel's population of the store —
// dart-lang/sdk#52266 (https://github.com/dart-lang/sdk/issues/52266), tracked
// on our end by #294; once fixed, discard assets/certs/cacert.pem with it.
import "dart:async";
import "dart:io";

import "package:flutter/services.dart" show rootBundle;
import "package:http/http.dart" as http;
import "package:http/io_client.dart";
import "package:web_socket_channel/io.dart";
import "package:web_socket_channel/web_socket_channel.dart";
import "app_assets.dart";

/// The Mozilla root list by curl's bundling, the only place it is named.
const _mozillaAsset = "$appAssets/certs/cacert.pem";

/// The client a provider, a download, a search or the marketplace reaches a
/// host with. See [TlsFallbackClient].
http.Client tlsClient() => TlsFallbackClient(IOClient());

/// The relay's WebSocket, under the same trust and the same fallback: the
/// first connect waits on the store's verdict, and where the certificate
/// verification refused, one reconnect under the bundled set; [readyTimeout]
/// bounds each attempt's wait on the store.
Future<WebSocketChannel> tlsWebSocketChannel(
  Uri uri, {
  List<String>? protocols,
  Duration? readyTimeout,
}) async {
  final channel = WebSocketChannel.connect(uri, protocols: protocols);
  try {
    final ready = readyTimeout == null
        ? channel.ready
        : channel.ready.timeout(readyTimeout);
    await ready;
  } catch (e) {
    // It may open yet.
    if (e is TimeoutException) unawaited(channel.sink.close());
    if (!Platform.isWindows || !_isCertificateVerify(e)) rethrow;
    final client = HttpClient(context: await _mozillaRootContext());
    try {
      final connect = WebSocket.connect(
        uri.toString(),
        protocols: protocols,
        customClient: client,
      );
      final socket = readyTimeout == null
          ? await connect
          : await connect.timeout(readyTimeout);
      return IOWebSocketChannel(socket);
    } on Object {
      // close cancels the attempt's pending socket tasks, and the caller
      // reads this attempt's own failure rather than the first refusal.
      client.close(force: true);
      rethrow;
    }
  }
  return channel;
}

Future<SecurityContext>? _mozillaRootMemo;

/// The `SecurityContext` whose trust is exactly the bundled Mozilla set, read
/// once and shared by every client here, none reading the asset until the
/// system's store has refused.
Future<SecurityContext> _mozillaRootContext() =>
    _mozillaRootMemo ??= _loadMozillaRootContext();

Future<SecurityContext> _loadMozillaRootContext() async {
  final data = await rootBundle.load(_mozillaAsset);
  // The bundle's ByteData may be a view into a larger buffer, at an offset.
  return SecurityContext()..setTrustedCertificatesBytes(
    data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
  );
}

/// [See "Reaching a provider" in packages/entoli_core/lib/agent/llm/AGENTS.md
/// for the client this wraps.]
///
/// Sends under the system's trust; where that handshake dies on the
/// certificate verification alone, the same request runs again under the
/// bundled set from a fresh copy, as `finalize` has already consumed the first.
class TlsFallbackClient extends http.BaseClient {
  TlsFallbackClient(this._client, {bool? windows, http.Client? fallback})
    : _windows = windows ?? Platform.isWindows,
      _bundledFallback = fallback;

  final http.Client _client;
  final bool _windows;

  /// The tests' way to hand the bundled set's client over: a wrapper built
  /// with one never loads the asset at all.
  final http.Client? _bundledFallback;

  Future<http.Client>? _building;

  /// The host whose certificate verify refused and now verifies under the
  /// bundled set — a map, not a flag, as one client instance can reach two
  /// hosts whose verdicts are separate facts.
  final Map<String, http.Client> _bundledHosts = {};

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final pinned = _bundledHosts[request.url.host];
    if (pinned != null) return pinned.send(request);
    try {
      return await _client.send(request);
    } on HandshakeException catch (e) {
      if (!_windows || !_isCertificateVerify(e)) rethrow;
      try {
        final client = await _mozillaClient();
        _bundledHosts[request.url.host] = client;
        return await client.send(_replayable(request));
      } on Object {
        // The bundled set refused too: the original refusal is the one a
        // turn reads, and no third trust is claimed.
        throw e;
      }
    }
  }

  @override
  void close() {
    _client.close();
    for (final client in _bundledHosts.values) {
      client.close();
    }
  }

  /// The bundled set's client, built once on the first certificate-verify
  /// refusal; nothing here loads the asset for a machine whose store answered.
  Future<http.Client> _mozillaClient() => _building ??= _bundledFallback != null
      ? Future.value(_bundledFallback)
      : _buildMozillaClient();

  static Future<http.Client> _buildMozillaClient() async {
    final context = await _mozillaRootContext();
    return IOClient(HttpClient(context: context));
  }

  // The predicate is top-level, below, because the WebSocket's ready fails
  // from a helper that is in no class: both the http send and that ready come
  // through one text check, so a wrapping layer's rewording does not get past
  // it.
}

/// A request the retry's send may finalize itself, from a buffered
/// `http.Request` whose method, url, headers and body bytes stay readable
/// after the first send's `finalize`.
http.BaseRequest _replayable(http.BaseRequest request) {
  if (request is! http.Request) return request;
  return http.Request(request.method, request.url)
    ..headers.addAll(request.headers)
    ..bodyBytes = request.bodyBytes
    ..followRedirects = request.followRedirects
    ..maxRedirects = request.maxRedirects
    ..persistentConnection = request.persistentConnection;
}

bool _isCertificateVerify(Object e) =>
    "$e".contains("CERTIFICATE_VERIFY_FAILED");
