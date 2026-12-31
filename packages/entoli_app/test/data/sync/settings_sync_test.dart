import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:entoli_app/data/sync/node_fields.dart";
import "package:entoli_app/data/sync/settings_ledger.dart";
import "package:entoli_app/data/sync/settings_sync.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/llm_provider.dart";
import "package:entoli_core/model/mcp_server_config.dart";
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_merge.dart";
import "package:entoli_core/model/tone.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:flutter_test/flutter_test.dart";

import "../../harness.dart" show memoryConfig, sameSyncedItems, tempConfig;
import "../../tracked_disk.dart";

/// A device's items for each setting the schema merges an item at a time.
class _Nodes {
  _Nodes(this.items);

  SyncedItems items;
  final writes = <Setting>[];
  final renewals = <Setting>[];

  /// Run as a write starts, while the merge making it waits on it.
  void Function(Setting setting)? onWrite;

  /// A node over each item-merged setting, as the driver binds them.
  Map<Setting, SyncedNode> get bound => {
    for (final setting in SettingKeys.itemMerged) setting: _Node(this, setting),
  };

  SyncedItems read(Setting setting) => {
    for (final MapEntry(:key, :value) in items.entries)
      if (setting.merge!.owns(key)) key: value,
  };

  Future<void> write(Setting setting, SyncedItems incoming) async {
    writes.add(setting);
    onWrite?.call(setting);
    // A device that does not sync its servers keeps its own.
    if (setting == SettingKeys.mcpServers &&
        !incoming.containsKey(SyncedMcpServers.optedIn)) {
      return;
    }
    items = {
      for (final MapEntry(:key, :value) in items.entries)
        if (!setting.merge!.owns(key)) key: value,
      ...incoming,
    };
  }

  Future<void> renewed(Setting setting) async => renewals.add(setting);

  /// The providers and servers as the other device's document keeps them,
  /// through the same codecs the driver uses: the lists its readers decode,
  /// none where that device shares none.
  Map<String, Object?> replicaFields(Setting setting, SyncedItems items) =>
      switch (setting) {
        SettingKeys.llmProviders => {
          SettingKeys.llmProviders.key: SettingKeys.llmProviders.codec.encode([
            for (final MapEntry(:key, :value) in items.entries)
              if (SyncedProviders.idOf(key) case final id?)
                ?LlmProviderConfig.fromPortable(id, value),
          ]),
        },
        SettingKeys.mcpServers => {
          SettingKeys.mcpServers.key: SettingKeys.mcpServers.codec.encode([
            for (final MapEntry(:key, :value) in items.entries)
              if (SyncedMcpServers.idOf(key) != null)
                if (McpServerConfig.fromJson(value)
                    case final RemoteMcpServer server)
                  server,
          ]),
        },
        _ => const {},
      };
}

class _Node implements SyncedNode {
  _Node(this._nodes, this._setting);

  final _Nodes _nodes;
  final Setting _setting;

  @override
  SyncedItems read() => _nodes.read(_setting);

  @override
  Future<void> write(
    SyncedItems items, {
    Map<String, String> replaced = const {},
  }) => _nodes.write(_setting, items);

  @override
  Future<void> renewed() => _nodes.renewed(_setting);

  @override
  Map<String, Object?> replicaFields(SyncedItems items) =>
      _nodes.replicaFields(_setting, items);
}

/// A [SettingsSync] with no chats here, every project there, and nobody told
/// of a peer's write.
SettingsSync _settingsSync({
  required String selfId,
  required SettingsLedger ledger,
  required Future<void> Function(String, SyncMessage) send,
  Future<DateTime?> Function(String)? pairedAt,
}) => SettingsSync(
  selfId: selfId,
  ledger: ledger,
  send: send,
  pairedAt: pairedAt,
  projectOf: (_) async => null,
  chatProject: (_) async => null,
  inDocumentTurn: (_, write) async {
    await write();
    return true;
  },
  written: (_, _, _) async {},
);

class _Device {
  _Device(
    this.id,
    Future<void> Function(String, SyncMessage) send, {
    Future<DateTime?> Function(String)? pairedAt,
    AppConfig? config,
  }) : data = AppData(config ?? memoryConfig(), deviceId: id) {
    sync =
        _settingsSync(
            selfId: id,
            ledger: ledger,
            send: send,
            pairedAt: pairedAt,
          )
          ..data = data
          ..nodeFields.nodes = nodes.bound;
  }

  final String id;
  final AppData data;
  final nodes = _Nodes({});
  final ledger = _Ledger();
  late final SettingsSync sync;

  SettingsDocument get doc =>
      data.document(SettingAddress.app(SettingsOrigin.here));

  /// Writes [setting] here as a change made now.
  Future<void> set<T extends Object>(Setting<T> setting, T? value) =>
      data.update(
        SettingAddress.app(SettingsOrigin.here),
        change: (doc) => doc.set(setting, value),
      );

  /// Writes [setting] into the held document only, for a test to send with
  /// [SettingsSync.changed] rather than on the write's own notification.
  void hold<T extends Object>(Setting<T> setting, T? value) =>
      doc.set(setting, value);

  T? read<T extends Object>(Setting<T> setting) => doc.read(setting);
}

/// Two devices wired to each other through JSON.
class _Pair {
  /// [configB] files B's documents somewhere other than in memory, as a test
  /// of its disk needs.
  _Pair({Future<DateTime?> Function(String)? pairedAtA, AppConfig? configB}) {
    a = _Device("A", _send("A"), pairedAt: pairedAtA);
    b = _Device("B", _send("B"), config: configB);
  }

  late final _Device a, b;
  final sent = <String, List<SyncMessage>>{"A": [], "B": []};

  Future<void> Function(String, SyncMessage) _send(String from) =>
      (to, message) async {
        final copy = SyncMessage.fromJson(
          jsonDecode(jsonEncode(message.toJson())),
        );
        sent[from]!.add(copy);
        final receiver = to == "B" ? b : a;
        scheduleMicrotask(() async {
          switch (copy) {
            case final SyncDataOffer offer:
              await receiver.sync.received(from, offer);
            case final SyncDataWrite write:
              await receiver.sync.receivedWrite(from, write);
            default:
              break;
          }
        });
      };

  List<SyncDataOffer> offersOf(String from) =>
      sent[from]!.whereType<SyncDataOffer>().toList();
}

class _Ledger implements SettingsLedger {
  final states = <String, String>{};

  @override
  Future<SettingsPairState> read(String peerId) async =>
      SettingsPairState.fromJson(jsonDecode(states[peerId] ?? "null"));

  @override
  Future<void> write(String peerId, SettingsPairState state) async =>
      states[peerId] = jsonEncode(state.toJson());

  @override
  Future<void> forget(String peerId) async => states.remove(peerId);
}

/// One remote MCP server as a node holds it, with the sync turned on.
const _servers = <String, Map<String, Object?>>{
  "mcp": {"on": true},
  "mcp:r1": {
    "id": "r1",
    "name": "github",
    "type": "http",
    "url": "https://mcp.example/mcp",
  },
};

/// [_servers]' server as a replica decodes it.
final _shared = RemoteMcpServer(
  id: "r1",
  name: "github",
  url: Uri.parse("https://mcp.example/mcp"),
);

/// A field as a peer writes it: the value, and the owner's stamp it read, if
/// any.
Map<String, Object?> _field(Object? value, [DateTime? read]) => {
  "v": value,
  if (read != null) ...{"at": read.millisecondsSinceEpoch, "by": "A"},
};

void main() {
  late _Pair pair;
  late _Device a, b;

  setUp(() {
    pair = _Pair();
    a = pair.a;
    b = pair.b;
    a.nodes.items = {
      "provider:x": {"name": "X", "baseUrl": "https://x.example", "key": "kx"},
    };
    b.nodes.items = {
      "provider:y": {"name": "Y", "baseUrl": "https://y.example", "key": "ky"},
    };
  });

  Future<void> settle() async {
    for (var i = 0; i < 40; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> connect() async {
    await a.sync.greet("B");
    await b.sync.greet("A");
    await settle();
  }

  /// Both devices up and settled, with A winning what the two conflict over.
  Future<void> joined() async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
  }

  /// [fields] written to [to] by the other device; the reply [to] sent back.
  Future<SyncReply> writeTo(
    _Device to,
    Map<String, Map<String, Object?>> fields, {
    String namespace = "settings",
  }) async {
    await to.sync.receivedWrite(
      to == a ? "B" : "A",
      SyncDataWrite(requestId: "r", namespace: namespace, fields: fields),
    );
    return pair.sent[to.id]!.last as SyncReply;
  }

  test("nothing is synced until a precedence is chosen", () async {
    await connect();
    expect(a.sync.undecided.value, {"B"});
    expect(b.sync.undecided.value, {"A"});
    expect(a.nodes.writes, isEmpty);
    expect(b.nodes.writes, isEmpty);
    expect(
      [
        ...pair.offersOf("A"),
        ...pair.offersOf("B"),
      ].every((o) => o.fields.isEmpty),
      isTrue,
    );
  });

  test(
    "the chosen device's profile is kept, and providers are joined",
    () async {
      a.nodes.items = {
        ...a.nodes.items,
        SyncedProfile.item: const Profile(name: "Ann").toJson(),
      };
      b.nodes.items = {
        ...b.nodes.items,
        SyncedProfile.item: const Profile(name: "Bob").toJson(),
      };
      await connect();
      await b.sync.choose("A", "B");
      await settle();
      expect(a.sync.undecided.value, isEmpty);
      expect(b.sync.undecided.value, isEmpty);
      expect(a.nodes.items[SyncedProfile.item], {"name": "Bob"});
      expect(b.nodes.items[SyncedProfile.item], {"name": "Bob"});
      expect(sameSyncedItems(a.nodes.items, b.nodes.items), isTrue);
      expect(a.nodes.items.keys, containsAll(["provider:x", "provider:y"]));
    },
  );

  test("a later edit on either side reaches the other", () async {
    await joined();
    await withClock(
      Clock.fixed(DateTime.utc(2026, 1, 2)),
      () => b.set(SettingKeys.tone, Tone.formal),
    );
    await settle();
    expect(a.read(SettingKeys.tone), Tone.formal);

    b.nodes.items = {
      ...b.nodes.items,
      "provider:x": {"name": "X", "baseUrl": "https://x.example", "key": "new"},
    };
    b.sync.changed();
    await settle();
    expect(a.nodes.items["provider:x"], {
      "name": "X",
      "baseUrl": "https://x.example",
      "key": "new",
    });
    expect(sameSyncedItems(a.nodes.items, b.nodes.items), isTrue);
  });

  test("an edit made here while a merge writes is not undone by it", () async {
    a.nodes.items = {
      ...a.nodes.items,
      SyncedProfile.item: const Profile(name: "Ann").toJson(),
    };
    await joined();
    const edited = Profile(name: "Ann", profession: "PhD student");
    b.nodes.onWrite = (setting) {
      if (setting != SettingKeys.llmProviders) return;
      b.nodes.onWrite = null;
      b.nodes.items = {...b.nodes.items, SyncedProfile.item: edited.toJson()};
      b.sync.changed();
    };
    a.nodes.items = {
      ...a.nodes.items,
      "provider:x": {"name": "X", "baseUrl": "https://x.example", "key": "new"},
    };
    a.sync.changed();
    await settle();
    expect(b.nodes.items[SyncedProfile.item], edited.toJson());
    expect(a.nodes.items[SyncedProfile.item], edited.toJson());
    expect(a.nodes.items["provider:x"]?["key"], "new");
  });

  test("a merge an edit interrupts keeps the peer's change too", () async {
    a.nodes.items = {
      ...a.nodes.items,
      SyncedProfile.item: const Profile(name: "Ann").toJson(),
    };
    await joined();
    b.nodes.onWrite = (setting) {
      if (setting != SettingKeys.llmProviders) return;
      b.nodes.onWrite = null;
      final profile = b.nodes.items[SyncedProfile.item]!;
      b.nodes.items = {
        ...b.nodes.items,
        SyncedProfile.item: {...profile, "profession": "PhD student"},
      };
      b.sync.changed();
    };
    a.nodes.items = {
      ...a.nodes.items,
      SyncedProfile.item: const Profile(name: "Ann Lee").toJson(),
      "provider:x": {"name": "X", "baseUrl": "https://x.example", "key": "new"},
    };
    a.sync.changed();
    await settle();
    const both = Profile(name: "Ann Lee", profession: "PhD student");
    expect(b.nodes.items[SyncedProfile.item], both.toJson());
    expect(a.nodes.items[SyncedProfile.item], both.toJson());
  });

  test(
    "a reply to an offer a disconnect dropped does not undo a newer edit",
    () async {
      a.nodes.items = {
        ...a.nodes.items,
        SyncedProfile.item: const Profile(name: "Old name").toJson(),
      };
      await joined();
      final stale = pair
          .offersOf("B")
          .lastWhere(
            (o) => o.reply && o.fields.containsKey(SettingKeys.profile.key),
          );
      a.nodes.items = {
        ...a.nodes.items,
        SyncedProfile.item: const Profile(name: "Ann").toJson(),
      };
      a.sync.changed();
      await settle();
      expect(b.nodes.items[SyncedProfile.item], {"name": "Ann"});

      await a.sync.received("B", stale);
      expect(a.nodes.items[SyncedProfile.item], {"name": "Ann"});
    },
  );

  test("a reply to an earlier offer is not taken for the one out", () async {
    a.nodes.items = {
      ...a.nodes.items,
      SyncedProfile.item: const Profile(name: "Old name").toJson(),
    };
    await joined();
    final stale = pair
        .offersOf("B")
        .lastWhere(
          (o) => o.reply && o.fields.containsKey(SettingKeys.profile.key),
        );
    a.nodes.items = {
      ...a.nodes.items,
      SyncedProfile.item: const Profile(name: "Ann").toJson(),
    };
    a.sync.changed();
    // Queued behind the new offer, ahead of the reply that answers it.
    await a.sync.received("B", stale);
    await settle();
    expect(a.nodes.items[SyncedProfile.item], {"name": "Ann"});
    expect(b.nodes.items[SyncedProfile.item], {"name": "Ann"});
  });

  test(
    "an offer out while the store is unbound holds back none after",
    () async {
      await joined();
      // The reply arrives with no store here to merge it into.
      b.nodes.onWrite = (_) {
        b.nodes.onWrite = null;
        a.sync.data = null;
      };
      a.nodes.items = {
        ...a.nodes.items,
        SyncedProfile.item: const Profile(name: "Ann").toJson(),
      };
      a.sync.changed();
      await settle();
      a.sync.data = a.data;
      await settle();
      a.nodes.items = {
        ...a.nodes.items,
        SyncedProfile.item: const Profile(name: "Ann Lee").toJson(),
      };
      a.sync.changed();
      await settle();
      expect(b.nodes.items[SyncedProfile.item], {"name": "Ann Lee"});
    },
  );

  test("a conflict goes to the winner", () async {
    await joined();
    // Both edit the same field before either hears of the other's.
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 3)), () async {
      a.nodes.items = {
        ...a.nodes.items,
        SyncedProfile.item: const Profile(name: "Ann A").toJson(),
      };
      b.nodes.items = {
        ...b.nodes.items,
        SyncedProfile.item: const Profile(name: "Ann B").toJson(),
      };
      a.sync.changed();
      b.sync.changed();
      await settle();
    });
    expect(a.nodes.items[SyncedProfile.item], {"name": "Ann A"});
    expect(b.nodes.items[SyncedProfile.item], {"name": "Ann A"});
    expect(sameSyncedItems(a.nodes.items, b.nodes.items), isTrue);
  });

  test("No Sync keeps each device's own", () async {
    await connect();
    await a.sync.choose("B", null);
    await settle();
    expect(b.sync.undecided.value, isEmpty);
    expect(b.sync.precedences.value["A"]?.syncs, isFalse);
    await withClock(
      Clock.fixed(DateTime.utc(2026, 1, 4)),
      () => a.set(SettingKeys.tone, Tone.formal),
    );
    await settle();
    expect(a.read(SettingKeys.tone), Tone.formal);
    expect(b.read(SettingKeys.tone), isNull);
  });

  test("a key that stays on its device is never in an offer", () async {
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 5)), () async {
      await a.set(SettingKeys.deviceName, "Ann's laptop");
      await a.set(SettingKeys.totalContext, 1000000);
      await joined();
    });
    final offers = pair.offersOf("A")..removeWhere((o) => o.fields.isEmpty);
    expect(offers, isNotEmpty);
    for (final offer in offers) {
      expect(offer.fields, isNot(contains("deviceName")));
    }
    expect(offers.last.fields, contains("totalContext"));
    expect(b.read(SettingKeys.totalContext), 1000000);
    expect(b.read(SettingKeys.deviceName), isNull);
  });

  test("a replica keeps the node items its device shares", () async {
    await joined();
    final replica = b.data.document(
      SettingAddress.app(SettingsOrigin.device("A")),
    );
    // The device's own document shape: a provider under its own id, not the
    // merge's item key.
    expect(replica.raw[SettingKeys.llmProviders.key], [
      {"id": "x", "api": "openai", "baseUrl": "https://x.example", "name": "X"},
    ]);
  });

  test(
    "a namespace with no document is ignored, and a write refused",
    () async {
      await connect();
      await pair._send("B")(
        "A",
        SyncMessage.dataOffer(
          namespace: "chatLog",
          fields: {
            "totalContext": {"v": 1000000, "at": 1, "by": "B"},
          },
        ),
      );
      await settle();
      expect(
        a.data.document(SettingAddress.app(SettingsOrigin.device("B"))).isEmpty,
        isTrue,
      );
      final refused = await writeTo(a, {
        SettingKeys.totalContext.key: _field(1000000),
      }, namespace: "chatLog");
      expect(refused.ok, isFalse);
      expect(refused.reason, contains("chatLog"));
      expect(a.read(SettingKeys.totalContext), isNull);
    },
  );

  test("a peer's write to this device's own key is refused", () async {
    await joined();
    final refused = await writeTo(b, {
      SettingKeys.appTheme.key: _field("dark"),
    });
    expect(refused.ok, isFalse);
    expect(refused.reason, contains("own"));
    expect(b.read(SettingKeys.appTheme), isNull);
  });

  test("a peer's write to a shared key lands here and goes out", () async {
    await joined();
    final reply = await writeTo(b, {
      SettingKeys.totalContext.key: _field(1000000),
    });
    expect(reply.ok, isTrue);
    expect(b.read(SettingKeys.totalContext), 1000000);
    await settle();
    expect(a.read(SettingKeys.totalContext), 1000000);
  });

  test("the ledger keeps hashes, not keys", () async {
    await joined();
    expect(
      a.ledger.states["B"],
      allOf(isNotNull, isNot(contains("kx")), isNot(contains("ky"))),
    );
  });

  test("a second edit made before the first's reply is kept", () async {
    await joined();
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 8)), () async {
      a.hold(SettingKeys.tone, Tone.formal);
      a.sync.changed();
      // Before the reply to the first offer has come back.
      a.hold(SettingKeys.tone, Tone.kind);
      a.sync.changed();
      await settle();
    });
    expect(a.read(SettingKeys.tone), Tone.kind);
    expect(b.read(SettingKeys.tone), Tone.kind);
  });

  test("a choice the peer kept from before the pairing is not taken", () async {
    final paired = DateTime.utc(2026, 1, 9);
    final pair = _Pair(pairedAtA: (_) async => paired);
    final a = pair.a;
    // B's choice, from the pairing A has since forgotten.
    final stale = SyncPrecedence(
      winner: "B",
      decidedAt: paired.subtract(const Duration(days: 1)),
    );
    await a.sync.greet("B");
    await pair._send("B")(
      "A",
      SyncMessage.dataOffer(
        namespace: "settings",
        fields: {
          "profile": {
            "v": {"name": "Bob"},
            "at": paired.millisecondsSinceEpoch,
            "by": "B",
          },
        },
        precedence: stale.toJson(),
      ),
    );
    await settle();
    expect(a.sync.undecided.value, {"B"});
    expect(a.read(SettingKeys.profile), isNull);
    // Answered, if only with its own precedence, so B's offer is not left
    // waiting.
    expect((pair.sent["A"]!.last as SyncDataOffer).reply, isTrue);
  });

  test("a kind the pair stopped sharing is renewed when it comes back", () async {
    a.nodes.items = {...a.nodes.items, ..._servers};
    b.nodes.items = {...a.nodes.items};
    await a.set(SettingKeys.syncMcpServers, true);
    await b.set(SettingKeys.syncMcpServers, true);
    await joined();
    expect(a.nodes.renewals, isEmpty);
    expect(b.nodes.renewals, isEmpty);

    // A leaves the servers out: the merge drops the kind, and the base with it.
    a.nodes.items = {
      for (final MapEntry(:key, :value) in a.nodes.items.entries)
        if (!key.startsWith("mcp")) key: value,
    };
    a.sync.changed();
    await settle();
    expect(b.nodes.renewals, isEmpty);
    // B keeps its own servers: a kind left out is not read as having been
    // removed.
    b.nodes.items = {...b.nodes.items, ..._servers};

    // A takes the sync up again: the pair shares the kind anew.
    a.nodes.items = {...a.nodes.items, ..._servers};
    a.sync.changed();
    await settle();
    expect(b.nodes.renewals, contains(SettingKeys.mcpServers));
    // A sent the kind, so its own offer already carried it.
    expect(a.nodes.renewals, isEmpty);
  });

  test("an edit from a device whose clock is behind lands", () async {
    await joined();
    final day = DateTime.utc(2026, 1, 10);
    await withClock(Clock.fixed(day), () async {
      await a.set(SettingKeys.totalContext, 500000);
    });
    await settle();
    // A write carrying the stamp its sender read, from a clock a month behind.
    final behind = DateTime.utc(2025, 12, 1);
    final reply = await withClock(
      Clock.fixed(behind),
      () => writeTo(a, {SettingKeys.totalContext.key: _field(2000000, day)}),
    );
    expect(reply.ok, isTrue);
    expect(a.read(SettingKeys.totalContext), 2000000);
    // The owner stamps what it lands with its own clock.
    expect(
      a.doc.stampOf(SettingKeys.totalContext.key)?.at,
      behind.millisecondsSinceEpoch,
    );
  });

  test("a key merged item by item is refused at the owner, even read at the "
      "owner's own stamp", () async {
    await joined();
    final day = DateTime.utc(2026, 1, 10);
    await a.data.update(
      SettingAddress.app(SettingsOrigin.here),
      change: (doc) => doc.putRaw(
        SettingKeys.llmProviders.key,
        const <Object?>[],
        stamp: Stamp(at: day.millisecondsSinceEpoch, by: "A"),
      ),
    );
    await settle();
    // Sent as a peer would, past the sender's own refusal of it.
    final writes = <String, Map<String, Object?>>{
      SettingKeys.llmProviders.key: _field([
        {"id": "z", "api": "openai", "baseUrl": "https://z.example"},
      ], day),
      SettingKeys.profile.key: _field({"name": "Mallory"}),
    };
    for (final MapEntry(:key, :value) in writes.entries) {
      final before = jsonEncode(a.doc.toJson());
      final reply = await writeTo(a, {key: value});
      expect(reply.ok, isFalse, reason: key);
      expect(
        reply.reason,
        "$key syncs item by item and cannot be written whole",
      );
      expect(jsonEncode(a.doc.toJson()), before, reason: key);
    }
  });

  test("an app write from a peer the pair does not sync with is refused, "
      "and nothing lands", () async {
    // Undecided, and then No Sync: neither shares the app's settings.
    await connect();
    for (final decide in [() async {}, () => a.sync.choose("B", null)]) {
      await decide();
      await settle();
      expect(b.sync.precedences.value["A"]?.syncs ?? false, isFalse);
      final reply = await writeTo(b, {
        SettingKeys.totalContext.key: _field(1000000),
      });
      expect(reply.ok, isFalse);
      expect(reply.reason, contains("do not sync"));
      expect(b.read(SettingKeys.totalContext), isNull);
      expect(b.doc.has(SettingKeys.totalContext.key), isFalse);
    }
  });

  test(
    "a write carrying a key this build does not know is refused whole",
    () async {
      await joined();
      final reply = await writeTo(b, {
        "noSuchKey": _field("planted"),
        SettingKeys.totalContext.key: _field(1000000),
      });
      expect(reply.ok, isFalse);
      expect(reply.reason, "noSuchKey is not a setting this build knows");
      expect(b.doc.raw.containsKey("noSuchKey"), isFalse);
      expect(b.read(SettingKeys.totalContext), isNull);
    },
  );

  test("a write the owner's disk refuses is answered, and leaves its "
      "document as it was", () async {
    final pair = _Pair(configB: tempConfig("ss_"));
    final a = pair.a, b = pair.b;
    await a.sync.greet("B");
    await b.sync.greet("A");
    await settle();
    await a.sync.choose("B", "A");
    await settle();
    await b.set(SettingKeys.tone, Tone.kind);
    await settle();
    final before = jsonEncode(b.doc.toJson());

    TrackedDisk.refuseWriteTo = b.data.config.settingsFile;
    addTearDown(() => TrackedDisk.refuseWriteTo = null);
    await b.sync.receivedWrite(
      "A",
      SyncDataWrite(
        requestId: "r",
        namespace: DataNamespace.settings.name,
        fields: {SettingKeys.totalContext.key: _field(1000000)},
      ),
    );
    // The refusal was the disk's, not a later write's.
    expect(TrackedDisk.refuseWriteTo, isNull);
    final reply = pair.sent["B"]!.whereType<SyncReply>().last;
    expect(reply.requestId, "r");
    expect(reply.ok, isFalse);
    expect(reply.reason, "it could not be saved there");
    expect(jsonEncode(b.doc.toJson()), before);
    expect(b.doc.isCopy, isFalse);
    // Nor did the file take it.
    final fresh = AppData(b.data.config, deviceId: "B");
    expect(
      fresh
          .document(const SettingAddress.app(SettingsOrigin.here))
          .read(SettingKeys.totalContext),
      isNull,
    );
  });

  test("a write with one key the owner moved since it was read is refused "
      "whole", () async {
    await joined();
    final day = DateTime.utc(2026, 1, 10);
    await withClock(Clock.fixed(day), () async {
      await a.set(SettingKeys.tone, Tone.formal);
      await a.set(SettingKeys.totalContext, 500000);
    });
    await settle();
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 11)), () async {
      await a.set(SettingKeys.totalContext, 1000000);
    });
    final reply = await writeTo(a, {
      SettingKeys.tone.key: _field("kind", day),
      SettingKeys.totalContext.key: _field(2000000, day),
    });
    expect(reply.ok, isFalse);
    expect(reply.reason, contains("totalContext"));
    expect(a.read(SettingKeys.tone), Tone.formal);
    expect(a.read(SettingKeys.totalContext), 1000000);
  });

  test("a reply never writes this device's own key", () async {
    await connect();
    // B wins a tie, so a later stamp from B's copy of this device's document
    // would win it.
    await b.sync.choose("A", "B");
    await settle();
    await a.set(SettingKeys.autoUpdate, false);
    final later = DateTime.utc(2026, 6, 1).millisecondsSinceEpoch;
    await a.sync.received(
      "B",
      SyncDataOffer(
        namespace: DataNamespace.settings.name,
        fields: {
          SettingKeys.autoUpdate.key: {"v": true, "at": later, "by": "A"},
        },
        reply: true,
      ),
    );
    await settle();
    expect(a.read(SettingKeys.autoUpdate), isFalse);
  });

  test("an in-flight app offer survives a project offer", () async {
    final ledger = _Ledger();
    final sent = <SyncMessage>[];
    final data = AppData(memoryConfig(), deviceId: "A");
    final sync = _settingsSync(
      selfId: "A",
      ledger: ledger,
      send: (_, message) async => sent.add(message),
    )..data = data;
    await sync.greet("B");
    await sync.choose("B", "A");
    // An app offer is out to B, unanswered.
    final before = ledger.states["B"];

    await sync.received(
      "B",
      SyncDataOffer(
        namespace: DataNamespace.projectSettings.name,
        project: "work",
        fields: {
          SettingKeys.description.key: {
            "v": "Work",
            "at": DateTime.utc(2026, 2, 1).millisecondsSinceEpoch,
            "by": "B",
          },
        },
        // A later choice than any this device made, which would be the
        // pair's were it the app's settings.
        precedence: SyncPrecedence(
          winner: "B",
          decidedAt: DateTime.utc(2100),
        ).toJson(),
      ),
    );
    // A project's settings travel whatever the pair chose about its own, and
    // are no choice of the pair's to make.
    expect(ledger.states["B"], before);
    expect(sync.precedences.value["B"]?.winner, "A");
    expect(
      data
          .document(
            SettingAddress.project(SettingsOrigin.device("B"), project: "work"),
          )
          .read(SettingKeys.description),
      "Work",
    );

    // The app offer is still out: a change waits for its reply.
    final offers = sent.whereType<SyncDataOffer>().length;
    data
        .document(SettingAddress.app(SettingsOrigin.here))
        .set(SettingKeys.tone, Tone.formal);
    sync.changed();
    await sync.settle();
    expect(sent.whereType<SyncDataOffer>().length, offers);
  });

  test(
    "a reply with no codec bound leaves the pair's base as it was",
    () async {
      final ledger = _Ledger();
      final data = AppData(memoryConfig(), deviceId: "A");
      final sync =
          _settingsSync(
              selfId: "A",
              ledger: ledger,
              send: (_, message) async {},
            )
            ..data = data
            ..nodeFields.nodes = _Nodes({
              "provider:x": {
                "name": "X",
                "baseUrl": "https://x.example",
                "key": "kx",
              },
            }).bound;
      await sync.greet("B");
      await sync.choose("B", "A");
      // The codec goes away before the reply lands, as when the container that
      // binds it is disposed first.
      sync.nodeFields.nodes = null;
      final before = ledger.states["B"];

      await sync.received(
        "B",
        SyncDataOffer(
          namespace: DataNamespace.settings.name,
          fields: {
            SettingKeys.llmProviders.key: {
              "v": {
                "provider:x": {
                  "name": "X",
                  "baseUrl": "https://x.example",
                  "key": "kx",
                },
              },
            },
          },
          reply: true,
          precedence: sync.precedences.value["B"]?.toJson(),
        ),
      );
      expect(ledger.states["B"], before);
    },
  );

  test("a non-app reply naming this device is refused", () async {
    await joined();
    await b.sync.received(
      "A",
      SyncDataOffer(
        namespace: DataNamespace.projectSettings.name,
        project: "work",
        fields: {
          SettingKeys.description.key: {
            "v": "planted",
            "at": DateTime.utc(2026, 1, 9).millisecondsSinceEpoch,
            "by": "A",
          },
        },
        reply: true,
      ),
    );
    await settle();
    // Only an app offer is ever answered; a reply naming this device's own
    // document files nothing under its id and writes nothing of its own.
    expect(
      b.data
          .document(
            SettingAddress.project(SettingsOrigin.device("B"), project: "work"),
          )
          .isEmpty,
      isTrue,
    );
    expect(
      b.data
          .document(
            SettingAddress.project(SettingsOrigin.here, project: "work"),
          )
          .read(SettingKeys.description),
      isNull,
    );
  });

  test("an offer naming an address the store cannot hold is ignored", () async {
    await joined();
    final field = {
      SettingKeys.description.key: {
        "v": "planted",
        "at": DateTime.utc(2026, 1, 9).millisecondsSinceEpoch,
        "by": "A",
      },
    };
    for (final offer in [
      // A chat named at the project's level.
      SyncDataOffer(
        namespace: DataNamespace.projectSettings.name,
        project: "work",
        chat: "c1",
        fields: field,
      ),
      // A name that would lead out of the directory it is written in.
      SyncDataOffer(
        namespace: DataNamespace.projectSettings.name,
        project: "..",
        fields: field,
      ),
    ]) {
      await b.sync.received("A", offer);
    }
    await settle();
    // Neither filed anything: no project's settings replica was made.
    expect(
      b.data.config.fs
          .directory("${b.data.config.syncDir}/A/projectSettings")
          .existsSync(),
      isFalse,
    );
  });

  test(
    "turning MCP sharing off clears the shared servers from the replica",
    () async {
      a.nodes.items = {...a.nodes.items, ..._servers};
      b.nodes.items = {...a.nodes.items};
      await a.set(SettingKeys.syncMcpServers, true);
      await b.set(SettingKeys.syncMcpServers, true);
      await joined();
      final replica = b.data.document(
        SettingAddress.app(SettingsOrigin.device("A")),
      );
      expect(replica.read(SettingKeys.mcpServers), [_shared]);

      // A stops sharing them: its node reports none, as turning the gate off
      // makes it.
      a.nodes.items = {
        for (final MapEntry(:key, :value) in a.nodes.items.entries)
          if (!key.startsWith("mcp")) key: value,
      };
      a.sync.changed();
      await settle();
      expect(replica.read(SettingKeys.mcpServers), isEmpty);
    },
  );

  test(
    "the owner's withdrawal is stamped, so an older offer cannot undo it",
    () async {
      await joined();
      const at = SettingAddress.project(SettingsOrigin.here, project: "work");
      // The project is made first: the store files nothing into a user
      // project's directory that is not there.
      a.data.config.fs
          .directory(a.data.config.projectDir(project: "work"))
          .createSync(recursive: true);
      final project = a.data.document(at);
      final opened = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
      final closed = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch;
      final reopened = DateTime.utc(2026, 1, 3).millisecondsSinceEpoch;
      await withClock(Clock.fixed(DateTime.utc(2026, 1, 1)), () async {
        await a.set(SettingKeys.syncMcpServers, true);
        await a.data.update(
          at,
          change: (doc) => doc.set(SettingKeys.mcpServersOff, ["r1"]),
        );
      });
      await a.sync.offer("B", at);
      await settle();
      final replica = b.data.document(
        SettingAddress.project(SettingsOrigin.device("A"), project: "work"),
      );
      expect(replica.read(SettingKeys.mcpServersOff), ["r1"]);

      // The gate closes: the owner declares the key cleared at the gate's
      // stamp, and keeps its own value.
      await withClock(
        Clock.fixed(DateTime.utc(2026, 1, 2)),
        () => a.set(SettingKeys.syncMcpServers, false),
      );
      await a.sync.offer("B", at);
      await settle();
      expect(replica.has(SettingKeys.mcpServersOff.key), isFalse);
      expect(
        replica.stampOf(SettingKeys.mcpServersOff.key),
        Stamp(at: closed, by: "A"),
      );
      expect(project.read(SettingKeys.mcpServersOff), ["r1"]);

      // An offer of the value at an older stamp does not bring it back.
      await b.sync.received(
        "A",
        SyncDataOffer(
          namespace: DataNamespace.projectSettings.name,
          project: "work",
          fields: {
            SettingKeys.mcpServersOff.key: {
              "v": ["r1"],
              "at": opened,
              "by": "A",
            },
          },
        ),
      );
      expect(replica.has(SettingKeys.mcpServersOff.key), isFalse);
      expect(
        replica.stampOf(SettingKeys.mcpServersOff.key),
        Stamp(at: closed, by: "A"),
      );

      // The gate reopens: the key is offered again past the tombstone.
      await withClock(
        Clock.fixed(DateTime.utc(2026, 1, 3)),
        () => a.set(SettingKeys.syncMcpServers, true),
      );
      await a.sync.offer("B", at);
      await settle();
      expect(replica.read(SettingKeys.mcpServersOff), ["r1"]);
      expect(
        replica.stampOf(SettingKeys.mcpServersOff.key),
        Stamp(at: reopened, by: "A"),
      );
    },
  );

  test("a node key a closed gate cleared cannot be brought back by an older "
      "offer, and no reply declares a withdrawal", () async {
    a.nodes.items = {...a.nodes.items, ..._servers};
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 1)), () async {
      await a.set(SettingKeys.syncMcpServers, true);
      await b.set(SettingKeys.syncMcpServers, true);
    });
    await joined();
    final replica = b.data.document(
      SettingAddress.app(SettingsOrigin.device("A")),
    );
    expect(replica.read(SettingKeys.mcpServers), [_shared]);
    final opened = DateTime.utc(2026, 1, 1).millisecondsSinceEpoch;
    expect(replica.stampOf(SettingKeys.mcpServers.key), isNotNull);

    // The gate closes: the node reports none, and the field's stamp is the
    // gate's, past the items the replica holds.
    a.nodes.items = {
      for (final MapEntry(:key, :value) in a.nodes.items.entries)
        if (!key.startsWith("mcp")) key: value,
    };
    final closed = DateTime.utc(2026, 1, 2).millisecondsSinceEpoch;
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 2)), () async {
      await a.set(SettingKeys.syncMcpServers, false);
      a.sync.changed();
      await settle();
    });
    expect(replica.read(SettingKeys.mcpServers), isEmpty);
    expect(
      replica.stampOf(SettingKeys.mcpServers.key),
      Stamp(at: closed, by: "A"),
    );

    // An offer of the items at an older stamp does not bring them back, and
    // the reply this device answers with declares no withdrawal of its own.
    await b.sync.received(
      "A",
      SyncDataOffer(
        namespace: DataNamespace.settings.name,
        fields: {
          SettingKeys.mcpServers.key: {"v": _servers, "at": opened, "by": "A"},
        },
      ),
    );
    await settle();
    expect(replica.read(SettingKeys.mcpServers), isEmpty);
    expect(
      replica.stampOf(SettingKeys.mcpServers.key),
      Stamp(at: closed, by: "A"),
    );
    final reply = pair.offersOf("B").lastWhere((o) => o.reply);
    for (final key in [
      SettingKeys.mcpServers.key,
      SettingKeys.mcpServersOff.key,
    ]) {
      if (reply.fields[key] case final field?) {
        expect(field["v"], isNotNull, reason: key);
      }
    }

    // The gate reopens: the servers come back at the gate's later stamp.
    a.nodes.items = {...a.nodes.items, ..._servers};
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 3)), () async {
      await a.set(SettingKeys.syncMcpServers, true);
      a.sync.changed();
      await settle();
    });
    expect(replica.read(SettingKeys.mcpServers), [_shared]);
    expect(
      replica.stampOf(SettingKeys.mcpServers.key),
      Stamp(at: DateTime.utc(2026, 1, 3).millisecondsSinceEpoch, by: "A"),
    );
  });

  test(
    "an offer waits for the store, and then carries the node items",
    () async {
      final ledger = _Ledger()
        ..states["B"] = jsonEncode(
          SettingsPairState(
            precedence: SyncPrecedence(
              winner: "A",
              decidedAt: DateTime.utc(2026, 1, 1),
            ),
          ).toJson(),
        );
      final sent = <SyncMessage>[];
      const providers = {
        "provider:x": {
          "name": "X",
          "baseUrl": "https://x.example",
          "key": "kx",
        },
      };
      final sync = _settingsSync(
        selfId: "A",
        ledger: ledger,
        send: (_, message) async => sent.add(message),
      )..nodeFields.nodes = _Nodes(providers).bound;
      // Nothing is offered before the store is here: no empty offer goes out,
      // which would leave the reply merged against node items never sent.
      await sync.greet("B");
      await sync.settle();
      expect(sent, isEmpty);

      sync.data = AppData(memoryConfig(), deviceId: "A");
      await sync.settle();
      final offer = sent.single as SyncDataOffer;
      expect(offer.namespace, DataNamespace.settings.name);
      expect(offer.fields[SettingKeys.llmProviders.key]?["v"], providers);
    },
  );
}
