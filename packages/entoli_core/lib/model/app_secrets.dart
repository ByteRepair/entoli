import "dart:convert";
import "dart:typed_data";

import "package:collection/collection.dart";

import "mcp_server_config.dart" show isMcpSignInKey;
import "secret_store.dart";

/// The secrets that are not sync's, held beside the two sync items in the same
/// store: every provider's API key, the integrations' secret fields, the MCP
/// servers' and the TURN relay's password.
///
/// Each kind crosses as a single map under one item, so a user browsing their
/// keyring sees the app rather than counting providers, and a map that writes
/// to empty deletes the item. Reads are served synchronously from the in-memory
/// mirror filled by [load], because `LlmRegistry` resolves a key on the path to
/// every model call.
class AppSecrets {
  AppSecrets(this._store)
    : _providers = _SecretMap(_store, providerKeysKey),
      _integrations = _SecretMap(_store, integrationSecretsKey),
      _mcp = _SecretMap(_store, mcpSecretsKey),
      _accounts = _SecretMap(_store, accountTokensKey);

  final SecretStore _store;
  final _SecretMap _providers;
  final _SecretMap _integrations;
  final _SecretMap _mcp;
  final _SecretMap _accounts;
  String? _turnPassword;

  Future<void> load() async {
    final (_, _, _, _, turn) = await (
      _providers.load(),
      _integrations.load(),
      _mcp.load(),
      _accounts.load(),
      _store.read(turnPasswordKey),
    ).wait;
    _turnPassword = turn == null || turn.isEmpty ? null : utf8.decode(turn);
  }

  /// The stored key for a provider, or null for none. Sync: read off the
  /// mirror, so a model call is never held on a keyring round trip.
  String? providerKey(String providerId) => _providers[providerId];

  /// Whether the store behind this is the OS keyring — what the settings page
  /// says where it names where a key went.
  bool get encrypted => _store.encrypted;

  /// Stores or clears one provider's key. Null removes the entry; a key that
  /// is already the stored value writes nothing, so toggling a dialog open and
  /// shut saves nothing. True where it changed the stored key.
  Future<bool> setProviderKey(String providerId, String? key) =>
      _providers.setAll({providerId: key});

  /// Each of [providerIds]' stored keys, by id; one with none is left out.
  Map<String, String> providerKeys(Iterable<String> providerIds) => {
    for (final id in providerIds) id: ?_providers[id],
  };

  /// [keys] stored or, where null, cleared, in one write of the store.
  Future<void> setProviderKeys(Map<String, String?> keys) =>
      _providers.setAll(keys);

  /// An integration's secret field, keyed `<integration id>.<field key>`,
  /// or null for none.
  String? integrationSecret(String key) => _integrations[key];

  /// [secrets] stored or, where null, cleared, in one write of the store.
  Future<void> setIntegrationSecrets(Map<String, String?> secrets) =>
      _integrations.setAll(secrets);

  /// An MCP server's secret, keyed `<server id>.<what>`, or null for none.
  String? mcpSecret(String key) => _mcp[key];

  /// Every MCP secret whose key starts with [prefix].
  Map<String, String> mcpSecretsUnder(String prefix) => _mcp.under(prefix);

  /// Every MCP server's secrets but its sign-in: what a backup carries
  /// where the user asked, by their keys.
  Map<String, String> get mcpSettingsSecrets => {
    for (final MapEntry(:key, :value) in _mcp.under("").entries)
      if (!isMcpSignInKey(key)) key: value,
  };

  /// [secrets] stored or, where null, cleared, in one write of the store.
  Future<void> setMcpSecrets(Map<String, String?> secrets) =>
      _mcp.setAll(secrets);

  /// What signing in to provider [providerId]'s account left, or null.
  String? accountTokens(String providerId) => _accounts[providerId];

  /// Stores or, where null, clears provider [providerId]'s account tokens.
  Future<void> setAccountTokens(String providerId, String? tokens) =>
      _accounts.setAll({providerId: tokens});

  /// The TURN credential, or null for none. Sync, like the provider keys.
  String? get turnPassword => _turnPassword;

  Future<void> setTurnPassword(String? password) async {
    if (password == null || password.isEmpty) {
      if (_turnPassword == null) return;
      _turnPassword = null;
      await _store.delete(turnPasswordKey);
      return;
    }
    if (_turnPassword == password) return;
    _turnPassword = password;
    await _store.write(
      turnPasswordKey,
      Uint8List.fromList(utf8.encode(password)),
    );
  }
}

/// One map of secrets under one item of the store, mirrored in memory.
class _SecretMap {
  _SecretMap(this._store, this._key);

  final SecretStore _store;
  final String _key;
  Map<String, String> _values = const {};

  Future<void> load() async {
    final raw = await _store.read(_key);
    _values = raw == null || raw.isEmpty ? const {} : secretMapOf(raw);
  }

  String? operator [](String key) => _values[key];

  Map<String, String> under(String prefix) => {
    for (final MapEntry(:key, :value) in _values.entries)
      if (key.startsWith(prefix)) key: value,
  };

  /// [changes] stored or, where null or empty, cleared, in one write; none
  /// at all where nothing changed, which answers false.
  Future<bool> setAll(Map<String, String?> changes) async {
    final next = {..._values};
    for (final MapEntry(:key, :value) in changes.entries) {
      value == null || value.isEmpty ? next.remove(key) : next[key] = value;
    }
    if (const MapEquality<String, String>().equals(next, _values)) return false;
    _values = next;
    if (next.isEmpty) {
      await _store.delete(_key);
    } else {
      await _store.write(_key, secretBytesOf(next));
    }
    return true;
  }
}
