import "dart:async";
import "dart:convert";

import "package:clock/clock.dart";
import "package:entoli_app/data/sync/settings_sync.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/setting.dart";
import "package:entoli_core/model/settings/settings_merge.dart";
import "package:entoli_core/model/tone.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:flutter_test/flutter_test.dart";

import "../../harness.dart" show memoryConfig, sameSyncedItems;

/// A device's items for each setting the schema merges an item at a time.
class _Nodes implements SyncedNodes {
  _Nodes(this.items);

  SyncedItems items;
  final writes = <Setting>[];
  final renewals = <Setting>[];

  @override
  SyncedItems read(Setting setting) => {
    for (final MapEntry(:key, :value) in items.entries)
      if (setting.merge.owns(key)) key: value,
  };

  @override
  Future<void> write(
    Setting setting,
    SyncedItems incoming, {
    Map<String, String> replaced = const {},
  }) async {
    writes.add(setting);
    // A device that does not sync its servers keeps its own.
    if (setting == SettingKeys.mcpServers &&
        !incoming.containsKey(SyncedMcpServers.optedIn)) {
      return;
    }
    items = {
      for (final MapEntry(:key, :value) in items.entries)
        if (!setting.merge.owns(key)) key: value,
      ...incoming,
    };
  }

  @override
  Future<void> renewed(Setting setting) async => renewals.add(setting);

  /// The providers as the other device's document keeps them, through the
  /// same codec the driver uses: the list its reader decodes, each item back
  /// under its id.
  @override
  Map<String, Object?> replicaFields(Setting setting, SyncedItems items) =>
      setting == SettingKeys.llmProviders
      ? {
          SettingKeys.llmProviders.key: SettingKeys.llmProviders.codec.encode(
            SettingKeys.llmProviders.portable!.decode(items)!,
          ),
        }
      : const {};
}

class _Device {
  _Device(
    this.id,
    Future<void> Function(String, SyncMessage) send, {
    SettingsLedger? ledger,
    Future<DateTime?> Function(String)? pairedAt,
  }) : data = AppData(memoryConfig(), deviceId: id) {
    sync =
        SettingsSync(
            selfId: id,
            ledger: ledger ?? _Ledger(),
            send: send,
            pairedAt: pairedAt,
          )
          ..data = data
          ..nodes = nodes;
  }

  final String id;
  final AppData data;
  final nodes = _Nodes({});
  late final SettingsSync sync;

  SettingsDocument get doc =>
      data.document(SettingsOrigin.here, DataNamespaces.settings);

  /// Writes [setting] here as a change made now.
  Future<void> set<T extends Object>(Setting<T> setting, T? value) async {
    doc.set(setting, value);
    await data.persist(SettingsOrigin.here, DataNamespaces.settings);
  }

  /// Writes [setting] into the held document only, for a test to send with
  /// [SettingsSync.changed] rather than on the write's own notification.
  void hold<T extends Object>(Setting<T> setting, T? value) =>
      doc.set(setting, value);

  T? read<T extends Object>(Setting<T> setting) => doc.read(setting);
}

/// Two devices wired to each other through JSON.
class _Pair {
  _Pair({
    SettingsLedger? ledgerA,
    Future<DateTime?> Function(String)? pairedAtA,
  }) {
    a = _Device("A", _send("A"), ledger: ledgerA, pairedAt: pairedAtA);
    b = _Device("B", _send("B"));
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
    await connect();
    await a.sync.choose("B", "A");
    await settle();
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

  test("a conflict goes to the winner", () async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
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
      await connect();
      await a.sync.choose("B", "A");
      await settle();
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
    await connect();
    await a.sync.choose("B", "A");
    await settle();
    final replica = b.data.document(
      SettingsOrigin.device("A"),
      DataNamespaces.settings,
    );
    // The device's own document shape: a provider under its own id, not the
    // merge's item key.
    expect(replica.raw[SettingKeys.llmProviders.key], [
      {"id": "x", "api": "openai", "baseUrl": "https://x.example", "name": "X"},
    ]);
  });

  test("a chat's log is no document a peer may offer or write", () async {
    await connect();
    await pair._send("B")(
      "A",
      SyncMessage.dataOffer(
        namespace: DataNamespaces.chatLog.name,
        origin: "B",
        fields: {
          "totalContext": {
            "v": 1000000,
            "at": DateTime.utc(2026, 1, 6).millisecondsSinceEpoch,
            "by": "B",
          },
        },
      ),
    );
    await settle();
    expect(
      a.data.has(SettingsOrigin.device("B"), DataNamespaces.settings),
      isFalse,
    );
    await a.sync.receivedWrite(
      "B",
      SyncDataWrite(
        requestId: "r0",
        namespace: DataNamespaces.chatLog.name,
        origin: "A",
        fields: {
          SettingKeys.totalContext.key: {"v": 1000000},
        },
      ),
    );
    final refused = pair.sent["A"]!.last as SyncReply;
    expect(refused.ok, isFalse);
    expect(refused.reason, contains(DataNamespaces.chatLog.name));
    expect(a.read(SettingKeys.totalContext), isNull);
  });

  test("a peer's write to this device's own key is refused", () async {
    await connect();
    await b.sync.receivedWrite(
      "A",
      SyncDataWrite(
        requestId: "r1",
        namespace: "settings",
        origin: "B",
        fields: {
          SettingKeys.appTheme.key: {"v": "dark"},
        },
      ),
    );
    final refused = pair.sent["B"]!.last as SyncReply;
    expect(refused.ok, isFalse);
    expect(refused.reason, contains("own"));
    expect(b.read(SettingKeys.appTheme), isNull);
  });

  test("a peer's write to a shared key lands here and goes out", () async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
    await b.sync.receivedWrite(
      "A",
      SyncDataWrite(
        requestId: "r2",
        namespace: "settings",
        origin: "B",
        fields: {
          SettingKeys.totalContext.key: {"v": 1000000},
        },
      ),
    );
    final reply = pair.sent["B"]!.last as SyncReply;
    expect(reply.ok, isTrue);
    expect(b.read(SettingKeys.totalContext), 1000000);
    await settle();
    expect(a.read(SettingKeys.totalContext), 1000000);
  });

  test("the ledger keeps hashes, not keys", () async {
    final ledger = _Ledger();
    final pair = _Pair(ledgerA: ledger);
    final a = pair.a, b = pair.b;
    a.nodes.items = {
      "provider:x": {"name": "X", "key": "kx"},
    };
    b.nodes.items = {
      "provider:y": {"name": "Y", "key": "ky"},
    };
    await a.sync.greet("B");
    await b.sync.greet("A");
    await settle();
    await a.sync.choose("B", "A");
    await settle();
    expect(ledger.states["B"], isNot(contains("kx")));
    expect(ledger.states["B"], isNot(contains("ky")));
  });

  test("a second edit made before the first's reply is kept", () async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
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
        origin: "B",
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
    const servers = {
      "mcp": {"on": true},
      "mcp:r1": {
        "id": "r1",
        "name": "github",
        "url": "https://mcp.example/mcp",
      },
    };
    a.nodes.items = {...a.nodes.items, ...servers};
    b.nodes.items = {...a.nodes.items};
    await a.set(SettingKeys.syncMcpServers, true);
    await b.set(SettingKeys.syncMcpServers, true);
    await connect();
    await a.sync.choose("B", "A");
    await settle();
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
    b.nodes.items = {...b.nodes.items, ...servers};

    // A takes the sync up again: the pair shares the kind anew.
    a.nodes.items = {...a.nodes.items, ...servers};
    a.sync.changed();
    await settle();
    expect(b.nodes.renewals, contains(SettingKeys.mcpServers));
    // A sent the kind, so its own offer already carried it.
    expect(a.nodes.renewals, isEmpty);
  });

  test("an offer naming another device's document is ignored", () async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
    final late = DateTime.utc(2026, 1, 9).millisecondsSinceEpoch;
    // A peer naming this device's own document, and one naming a third
    // device's: neither is the document it may send.
    await b.sync.received(
      "A",
      SyncDataOffer(
        namespace: DataNamespaces.settings.name,
        origin: "B",
        fields: {
          SettingKeys.tone.key: {"v": "formal", "at": late, "by": "A"},
        },
      ),
    );
    await b.sync.received(
      "A",
      SyncDataOffer(
        namespace: DataNamespaces.settings.name,
        origin: "C",
        fields: {
          SettingKeys.tone.key: {"v": "formal", "at": late, "by": "A"},
        },
      ),
    );
    await settle();
    expect(b.read(SettingKeys.tone), isNull);
    expect(
      b.data.has(SettingsOrigin.device("C"), DataNamespaces.settings),
      isFalse,
    );
  });

  test("an edit from a device whose clock is behind lands", () async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
    final day = DateTime.utc(2026, 1, 10);
    await withClock(Clock.fixed(day), () async {
      await a.set(SettingKeys.totalContext, 500000);
    });
    await settle();
    // A write carrying the stamp its sender read, from a clock a month behind.
    final behind = DateTime.utc(2025, 12, 1);
    await withClock(Clock.fixed(behind), () async {
      await a.sync.receivedWrite(
        "B",
        SyncDataWrite(
          requestId: "r9",
          namespace: "settings",
          origin: "A",
          fields: {
            SettingKeys.totalContext.key: {
              "v": 2000000,
              "at": day.millisecondsSinceEpoch,
              "by": "A",
            },
          },
        ),
      );
    });
    expect((pair.sent["A"]!.last as SyncReply).ok, isTrue);
    expect(a.read(SettingKeys.totalContext), 2000000);
    // The owner stamps what it lands with its own clock.
    expect(
      a.doc.stampOf(SettingKeys.totalContext.key)?.at,
      behind.millisecondsSinceEpoch,
    );
  });

  test("a key the owner moved since it was read is refused", () async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
    final day = DateTime.utc(2026, 1, 10);
    await withClock(Clock.fixed(day), () async {
      await a.set(SettingKeys.totalContext, 500000);
    });
    await settle();
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 11)), () async {
      await a.set(SettingKeys.totalContext, 1000000);
    });
    await a.sync.receivedWrite(
      "B",
      SyncDataWrite(
        requestId: "r10",
        namespace: "settings",
        origin: "A",
        fields: {
          SettingKeys.totalContext.key: {
            "v": 2000000,
            "at": day.millisecondsSinceEpoch,
            "by": "A",
          },
        },
      ),
    );
    final reply = pair.sent["A"]!.last as SyncReply;
    expect(reply.ok, isFalse);
    expect(reply.reason, contains("totalContext"));
    expect(a.read(SettingKeys.totalContext), 1000000);
  });

  test("a group with one stale key lands whole or not at all", () async {
    await connect();
    await a.sync.choose("B", "A");
    await settle();
    final day = DateTime.utc(2026, 1, 10);
    await withClock(Clock.fixed(day), () async {
      await a.set(SettingKeys.tone, Tone.formal);
      await a.set(SettingKeys.totalContext, 500000);
    });
    await settle();
    await withClock(Clock.fixed(DateTime.utc(2026, 1, 11)), () async {
      await a.set(SettingKeys.totalContext, 1000000);
    });
    await a.sync.receivedWrite(
      "B",
      SyncDataWrite(
        requestId: "r11",
        namespace: "settings",
        origin: "A",
        fields: {
          SettingKeys.tone.key: {
            "v": "kind",
            "at": day.millisecondsSinceEpoch,
            "by": "A",
          },
          SettingKeys.totalContext.key: {
            "v": 2000000,
            "at": day.millisecondsSinceEpoch,
            "by": "A",
          },
        },
      ),
    );
    final reply = pair.sent["A"]!.last as SyncReply;
    expect(reply.ok, isFalse);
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
        namespace: DataNamespaces.settings.name,
        origin: "A",
        fields: {
          SettingKeys.autoUpdate.key: {"v": true, "at": later, "by": "A"},
        },
        reply: true,
      ),
    );
    await settle();
    expect(a.read(SettingKeys.autoUpdate), isFalse);
  });
}
