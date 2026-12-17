import "dart:convert";
import "dart:io";

import "package:path/path.dart" as p;
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/documents.dart" show RenameWriter;
import "package:entoli_core/model/secret_store.dart";
import "package:entoli_core/model/sync/devices.dart";

import "package:entoli_core/model/keyed_queue.dart";

/// Paired devices on the disk, their pairing secrets beside them in the
/// [SecretStore].
///
/// The records are public — id, name, public key, when seen — so they live in
/// `<dataDir>/sync/devices.json` where a backup can skip them wholesale. The
/// secrets are not: one JSON map under [pairingSecretsKey], in the keyring
/// wherever there is one.
class FileDeviceRegistry implements DeviceRegistry {
  FileDeviceRegistry(this._config, this._secrets)
    : _writer = RenameWriter(_config.fs);

  final AppConfig _config;
  final SecretStore _secrets;
  final RenameWriter _writer;

  /// The writes to each of the two, in turn: devices connecting at once would
  /// otherwise each write back what the other had not yet changed.
  final _writes = KeyedQueue();

  String get _path => p.join(_config.syncDir, "devices.json");

  Future<Map<String, dynamic>> _read() async {
    try {
      final file = File(_path);
      if (!file.existsSync()) return {};
      return jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  Future<void> _write(Map<String, dynamic> json) =>
      _writer.write(_path, jsonEncode(json));

  List<PairedDevice> _devicesOf(Map<String, dynamic> json) => [
    for (final entry
        in (json["devices"] as List<Object?>? ?? const []).cast<Map>())
      PairedDevice.fromJson(entry.cast<String, dynamic>()),
  ];

  Set<String> _unpairedOf(Map<String, dynamic> json) =>
      (json["unpaired"] as List<Object?>? ?? const []).cast<String>().toSet();

  @override
  Future<Set<String>> unpaired() async => _unpairedOf(await _read());

  @override
  Future<List<PairedDevice>> list() async =>
      _devicesOf(await _read())..sort((a, b) => a.name.compareTo(b.name));

  @override
  Future<PairedDevice?> byId(String id) async {
    for (final device in await list()) {
      if (device.id == id) return device;
    }
    return null;
  }

  @override
  Future<void> add(PairedDevice device) => _file(device.id, device);

  @override
  Future<void> remove(String id) async {
    await _file(id, null);
    await setPairingSecret(id, null);
  }

  /// Files [device] under [id], or with none marks [id] unpaired.
  Future<void> _file(String id, PairedDevice? device) =>
      _writes.run(_path, () async => _fileIn(await _read(), id, device));

  /// Files what [change] makes of the device under [id], if there is one.
  Future<void> _update(
    String id,
    PairedDevice Function(PairedDevice device) change,
  ) => _writes.run(_path, () async {
    final json = await _read();
    for (final device in _devicesOf(json)) {
      if (device.id == id) return _fileIn(json, id, change(device));
    }
  });

  Future<void> _fileIn(
    Map<String, dynamic> json,
    String id,
    PairedDevice? device,
  ) => _write({
    "devices": [
      for (final other in _devicesOf(json))
        if (other.id != id) other.toJson(),
      ?device?.toJson(),
    ],
    "unpaired": [
      for (final other in _unpairedOf(json))
        if (other != id) other,
      if (device == null) id,
    ],
  });

  @override
  Future<void> markSeen(String id, {List<String>? addresses}) =>
      _update(id, (device) {
        device.lastSeenAt = DateTime.now();
        if (addresses != null && addresses.isNotEmpty) {
          device.addresses = addresses;
        }
        return device;
      });

  @override
  Future<void> rename(String id, String name) =>
      _update(id, (device) => device.withName(name));

  @override
  Future<String?> pairingSecret(String id) async {
    final raw = await _secrets.read(pairingSecretsKey);
    if (raw == null) return null;
    return secretMapOf(raw)[id];
  }

  @override
  Future<void> setPairingSecret(String id, String? secretB64) =>
      _writes.run(pairingSecretsKey, () => _writeSecret(id, secretB64));

  Future<void> _writeSecret(String id, String? secretB64) async {
    final raw = await _secrets.read(pairingSecretsKey);
    var map = raw == null ? <String, String>{} : secretMapOf(raw);
    if (secretB64 == null) {
      if (!map.containsKey(id)) return;
      map.remove(id);
    } else {
      map = {...map, id: secretB64};
    }
    await _secrets.write(pairingSecretsKey, secretBytesOf(map));
  }
}
