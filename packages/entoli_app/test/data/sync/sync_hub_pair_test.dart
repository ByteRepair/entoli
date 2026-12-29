import "dart:async";
import "dart:convert";
import "dart:io" show Directory;
import "dart:math" show max;
import "dart:typed_data";

import "package:file/file.dart" show File;
import "package:file/local.dart";
import "package:clock/clock.dart";
import "package:entoli_core/model/app_data.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/sub_agents.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/agent/memory/store.dart";
import "package:entoli_core/store/file_chat_store.dart";
import "package:entoli_core/model/sync/channel.dart";
import "package:entoli_app/data/sync/chat_mirroring.dart";
import "package:entoli_app/data/sync/handshake.dart" show HandshakeException;
import "package:entoli_app/data/sync/peers.dart" show LivePeer;
import "package:entoli_app/data/sync/remote_workspace.dart";
import "package:entoli_app/data/sync/resource_transfers.dart";
import "package:entoli_app/data/sync/sync_feature.dart";
import "package:entoli_app/data/sync/sync_hub.dart";
import "package:entoli_core/model/app_settings.dart";
import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/cards/mcp_setup.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/chat_store.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/permission.dart" show ApproveMode;
import "package:entoli_core/model/profile.dart";
import "package:entoli_core/model/project.dart" show ProjectRef;
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/prompt_library.dart";
import "package:entoli_core/model/sync/cloud_board.dart";
import "package:entoli_core/model/sync/devices.dart";
import "package:entoli_core/model/sync/peer_link.dart";
import "package:entoli_core/model/sync/identity.dart";
import "package:entoli_core/model/sync/protocol.dart";
import "package:entoli_core/model/sync/workspace_call.dart";
import "package:entoli_core/model/workspace.dart" show WorkspaceText;
import "package:entoli_app/providers.dart"
    show syncHubProvider, appDataProvider, appSettingsProvider;
import "package:entoli_app/app/chat/chat_providers.dart";
import "package:entoli_app/app/settings_sync.dart"
    show settingsSyncDriverProvider;
import "package:archive/archive.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:flutter_test/flutter_test.dart";

import "../../fakes.dart"
    show
        FakeBackend,
        FakeChatStore,
        FakeCloudBoard,
        FakeDeviceRegistry,
        FakePeerLinks,
        LoopbackChannel,
        loopbackPair;
import "../../harness.dart";

/// Two real SyncHubs over a loopback channel pair, with only the transport
/// under the data channel stood in for.
void main() {
  late Directory tempDir;
  late _Device home;
  late _Device away;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp("sync-pair-test");
    home = await _Device.create("${tempDir.path}/home");
    away = await _Device.create("${tempDir.path}/away");
  });

  tearDown(() async {
    await home.hub.dispose();
    await away.hub.dispose();
    await tempDir.delete(recursive: true);
  });

  /// Establishes both ends of one pairing, stopping at the codes-matched gate.
  Future<void> pairing(
    _Device offers,
    _Device joins,
    ByteChannel offerLink,
    ByteChannel joinLink, {
    String? knownToOfferer,
    String? knownToJoiner,
    // A real one by default: a hand-written psk hid the base64url padding bug.
    String? psk,
  }) async {
    psk ??= generatePsk();
    final a = offers.hub.establishForTest(
      link: offerLink,
      weOffered: true,
      psk: psk,
      knownDeviceId: knownToOfferer,
    );
    final b = joins.hub.establishForTest(
      link: joinLink,
      weOffered: false,
      psk: psk,
      knownDeviceId: knownToJoiner,
    );
    if (knownToOfferer == null || knownToJoiner == null) {
      await waitForSync(
        () =>
            offers.hub.pairing.value?.stage == PairingStage.confirming &&
            joins.hub.pairing.value?.stage == PairingStage.confirming,
      );
      offers.hub.confirmPairing(true);
      joins.hub.confirmPairing(true);
    }
    await Future.wait([a, b]);
  }

  Future<void> pair(
    ByteChannel homeLink,
    ByteChannel awayLink, {
    String? knownToHome,
    String? knownToAway,
  }) => pairing(
    home,
    away,
    homeLink,
    awayLink,
    knownToOfferer: knownToHome,
    knownToJoiner: knownToAway,
  );

  /// The two, paired already, connected again.
  Future<void> redial() async {
    final links = loopbackPair();
    await pair(
      links.$1,
      links.$2,
      knownToHome: away.identity.id,
      knownToAway: home.identity.id,
    );
  }

  /// A chat on the home device, mirrored on [away] and ready to be driven.
  Future<ChatState> mirrored([
    (LoopbackChannel, LoopbackChannel)? links,
  ]) async {
    final state = _seedChat(home);
    final (homeLink, awayLink) = links ?? loopbackPair();
    await pair(homeLink, awayLink);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);
    return state;
  }

  /// A third device, mirroring "away-chat" of [away]'s, so it has a channel
  /// to [away] to speak on.
  Future<_Device> pairedWithAway() async {
    final rogue = await _Device.create("${tempDir.path}/rogue");
    addTearDown(rogue.hub.dispose);
    final now = DateTime.now();
    await away.store.saveState(
      ChatState(id: "away-chat", title: "Away", createdAt: now, updatedAt: now),
    );
    final links = loopbackPair();
    await pairing(away, rogue, links.$1, links.$2);
    rogue.hub.followChat("away-chat");
    await waitForSync(() => rogue.hub.mirror("away-chat") != null);
    return rogue;
  }

  test(
    "the codes gate refuses a handshake whose pairing page is gone",
    () async {
      // A human's back nulls the activity while the handshake is on the wire,
      // so failing takes the pair down.
      await expectLater(
        home.hub.pairingGateForTest(generatePsk(), "Laptop", isNew: true),
        throwsA(isA<HandshakeException>()),
      );
      // A known pair reconnects with no pairing window open.
      expect(home.hub.pairing.value, isNull);
      expect(await home.hub.pairingGateForTest("", "", isNew: false), isTrue);
    },
  );

  /// A data channel refuses a message past its negotiated maximum, so a large
  /// log must cross in pieces. A loopback carries any size, so what is asserted
  /// is the size of what goes over it.
  test("a log too big for one message crosses in pieces", () async {
    final now = DateTime.now();
    final state = ChatState(
      id: "big",
      title: "Long chat",
      createdAt: now,
      updatedAt: now,
    );
    await home.store.saveState(state);
    await home.store.append(state.id, [
      for (var i = 0; i < 200; i++)
        ChatRecord.part(
          messageId: "m$i",
          index: 0,
          part: TextPart(text: "x" * 2000),
        ),
    ]);

    final links = loopbackPair();
    final sent = <int>[];
    links.$1.watchSends(sent.add);
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(
      () =>
          away.hub.mirror(state.id)?.records.length ==
          (home.store as FakeChatStore).records(state.id).length,
    );

    // Well over 400KB of records, so it cannot have been one message.
    expect(sent.reduce((a, b) => a > b ? a : b), lessThan(64 * 1024));
  });

  test("a long log says how far it has got as it comes", () async {
    final now = DateTime.now();
    final state = ChatState(
      id: "long",
      title: "Long chat",
      createdAt: now,
      updatedAt: now,
    );
    await home.store.saveState(state);
    await home.store.append(state.id, [
      for (var i = 0; i < 200; i++)
        ChatRecord.part(
          messageId: "m$i",
          index: 0,
          part: TextPart(text: "x"),
        ),
    ]);
    final seen = <int>[];
    away.hub.mirrorLoads.addListener(() {
      if (away.hub.mirrorLoads.value[state.id] case final percent?) {
        seen.add(percent);
      }
    });

    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(
      () =>
          away.hub.mirror(state.id)?.records.length == 200 &&
          away.hub.mirrorLoads.value.isEmpty,
    );

    expect(seen.first, 0);
    expect(seen, orderedEquals([...seen]..sort()));
    expect(seen.where((p) => p > 0 && p < 100), isNotEmpty);
  });

  /// Everything above runs on the in-memory `FakeChatStore`. A chat on
  /// FileChatStore, whose head, meta and log go through three separate store
  /// calls.
  test("a chat on a real store mirrors with its records", () async {
    final onDisk = await _Device.create(
      "${tempDir.path}/disk",
      store: FileChatStore(
        await AppConfig.load(const LocalFileSystem(), "${tempDir.path}/disk"),
      ),
    );
    addTearDown(onDisk.hub.dispose);

    final chat = Chat(
      state: ChatState(
        id: "on-disk",
        title: "Written down",
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026),
      ),
      messages: [
        Message(
          id: "m1",
          role: MessageRole.user,
          createdAt: DateTime.utc(2026),
          parts: [TextPart(text: "said out loud")],
        ),
      ],
    );
    await writeChatTo(onDisk.store, chat);

    final links = loopbackPair();
    await pairing(onDisk, away, links.$1, links.$2);
    away.hub.followChat("on-disk");
    await waitForSync(() => away.hub.mirror("on-disk") != null);
    await waitForSync(() => away.hub.mirror("on-disk")!.records.isNotEmpty);

    final mirrored = chatFrom(
      away.hub.mirror("on-disk")!.state,
      away.hub.mirror("on-disk")!.records,
    );
    expect(mirrored.state.title, "Written down");
    expect(mirrored.messages.single.plainText, "said out loud");
  });

  /// A hub with no repository pairs happily and serves nothing; `main` cannot
  /// be reached from a test (see `packages/entoli_app/test/AGENTS.md`).
  test("a hub with no repository serves nothing", () async {
    final hub = await testSyncHub();
    addTearDown(hub.dispose);

    expect(hub.isServing, isFalse);
    hub.attach(home.repo);
    expect(hub.isServing, isTrue);
  });

  /// A real pairing leaves a gap of seconds between confirms, unlike one
  /// synchronous block.
  test(
    "a pairing survives one side confirming long before the other",
    () async {
      final state = _seedChat(home);
      final links = loopbackPair();
      final psk = generatePsk();
      final a = home.hub.establishForTest(
        link: links.$1,
        weOffered: true,
        psk: psk,
      );
      final b = away.hub.establishForTest(
        link: links.$2,
        weOffered: false,
        psk: psk,
      );
      await waitForSync(
        () =>
            home.hub.pairing.value?.stage == PairingStage.confirming &&
            away.hub.pairing.value?.stage == PairingStage.confirming,
      );
      expect(home.hub.pairing.value!.sas, away.hub.pairing.value!.sas);

      home.hub.confirmPairing(true);
      away.hub.confirmPairing(true);
      await Future.wait([a, b]);

      away.hub.followChat(state.id);
      await waitForSync(() => away.hub.mirror(state.id) != null);
      expect(away.hub.peers.value[home.identity.id]?.status, PeerStatus.online);
    },
  );

  test(
    "a pairing refused after the other side confirmed leaves nothing",
    () async {
      _seedChat(home);
      final links = loopbackPair();
      var homeSent = 0;
      links.$1.watchSends((_) => homeSent++);
      final psk = generatePsk();
      final a = home.hub.establishForTest(
        link: links.$1,
        weOffered: true,
        psk: psk,
      );
      final b = away.hub.establishForTest(
        link: links.$2,
        weOffered: false,
        psk: psk,
      );
      // Both humans confirming: the joiner's gate arms one hop after the answer
      // side's stage.
      await waitForSync(
        () =>
            home.hub.pairing.value?.stage == PairingStage.confirming &&
            away.hub.pairing.value?.stage == PairingStage.confirming,
      );

      // A refusal's close must not outrun home's hello, or both sides fail
      // with the raw transport error.
      final beforeConfirm = homeSent;
      home.hub.confirmPairing(true);
      await waitForSync(() => homeSent > beforeConfirm);
      away.hub.confirmPairing(false);
      await expectLater(b, throwsA(isA<HandshakeException>()));
      await a.catchError((_) {});

      expect(away.hub.remotes.value, isEmpty);
      expect(await away.registry.list(), isEmpty);
    },
  );

  test("pairing files each device in the other's registry", () async {
    final links = loopbackPair();
    await pair(links.$1, links.$2);

    final listed = await home.registry.list();
    expect(listed, hasLength(1));
    expect(listed.single.name, away.hub.deviceName);
    expect(home.hub.peers.value.values.single.status, PeerStatus.online);
  });

  test("a chat on the home device mirrors with its records", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);

    away.hub.followChat(state.id);
    await waitForSync(
      () =>
          away.hub.mirror(state.id)?.records.length ==
          (home.store as FakeChatStore).records(state.id).length,
    );

    final mirror = away.hub.mirror(state.id)!;
    expect(
      mirror.records.length,
      (home.store as FakeChatStore).records(state.id).length,
    );
    expect(mirror.deviceName, home.hub.deviceName);
    expect(away.hub.isChatOnline(state.id), isTrue);

    final entry = away.hub.remotes.value.singleWhere(
      (e) => e.chatId == state.id,
    );
    expect(entry.deviceId, home.identity.id);
    expect(entry.online, isTrue);
  });

  test("an interleaved round's log mirrors whole", () async {
    // Interleaved turns' records cross as the log stands, so the mirror reads
    // the same conversation.
    final now = DateTime.now();
    final state = ChatState(
      id: "relay-log",
      title: "Relay",
      createdAt: now,
      updatedAt: now,
    );
    await home.store.saveState(state);
    await home.store.append(state.id, [
      // The user prompt, then two turn openers as the room opened them.
      ChatRecord.message(id: "u1", role: MessageRole.user, createdAt: now),
      ChatRecord.message(
        id: "r1",
        role: MessageRole.assistant,
        createdAt: now,
        author: "@explore",
      ),
      ChatRecord.message(
        id: "r2",
        role: MessageRole.assistant,
        createdAt: now,
        author: "@build",
      ),
      // Explore finished first and wrote parts; build's are still coming.
      ChatRecord.part(
        messageId: "r1",
        index: 0,
        part: const TextPart(text: "over to @build"),
      ),
      ChatRecord.part(
        messageId: "r2",
        index: 0,
        part: const TextPart(text: "on it"),
      ),
      ChatRecord.part(
        messageId: "r1",
        index: 1,
        part: const MessagePart.toolCall(
          toolCall: ToolCall(
            id: "c1",
            name: "bash",
            argumentsJson: '{"command": "ls"}',
          ),
          responseId: "resp-1",
        ),
      ),
      ChatRecord.part(
        messageId: "r2",
        index: 1,
        part: const TextPart(text: " — done"),
      ),
      const ChatRecord.turnEnd(messageId: "r1", reason: TurnEnd.done),
      const ChatRecord.turnEnd(messageId: "r2", reason: TurnEnd.done),
    ]);

    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(
      () =>
          away.hub.mirror(state.id)?.records.length ==
          (home.store as FakeChatStore).records(state.id).length,
    );

    final mirror = away.hub.mirror(state.id)!;
    final homeRecords = (home.store as FakeChatStore).records(state.id);
    expect(mirror.records.length, homeRecords.length);
    // Records arrive in the order the log holds them, interleaved and all.
    String recordId(ChatRecord r) => switch (r) {
      MessageRecord(:final id) => id,
      TurnEndRecord(:final messageId) => "end:$messageId",
      _ => "",
    };
    expect(
      [for (final r in mirror.records) recordId(r)],
      [for (final r in homeRecords) recordId(r)],
    );
  });

  test("appends on the home device reach the mirror", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    final before = away.hub.mirror(state.id)!.records.length;
    await home.repo.append(state.id, [
      ChatRecord.turnEnd(messageId: "m1", reason: TurnEnd.done),
    ]);
    await waitForSync(() => away.hub.mirror(state.id)!.records.length > before);
  });

  test(
    "a running sub-agent's transcript reaches a mirror that follows it",
    () async {
      final state = await mirrored();
      final feed = home.backend.subAgents
        ..open(state.id, "call-1", const [])
        ..add(state.id, "call-1", [
          ChatRecord.message(
            id: "call-1",
            role: MessageRole.assistant,
            createdAt: DateTime.now(),
          ),
        ]);

      away.hub.followSubAgent(state.id, "call-1");
      await waitForSync(
        () => away.hub.subAgentRecords(state.id, "call-1")?.length == 1,
      );

      feed.add(state.id, "call-1", [
        const ChatRecord.part(
          messageId: "call-1",
          index: 0,
          part: MessagePart.text(text: "searching"),
        ),
      ]);
      await waitForSync(
        () => away.hub.subAgentRecords(state.id, "call-1")?.length == 2,
      );
      expect(
        replay(away.hub.subAgentRecords(state.id, "call-1")!).single.plainText,
        "searching",
      );
    },
  );

  test(
    "a finished sub-agent's transcript is read off the home device",
    () async {
      final state = await mirrored();
      (home.store as FakeChatStore).stageSubAgent(state.id, "call-1", [
        ChatRecord.message(
          id: "call-1",
          role: MessageRole.assistant,
          createdAt: DateTime.now(),
        ),
        const ChatRecord.part(
          messageId: "call-1",
          index: 0,
          part: MessagePart.text(text: "found it"),
        ),
        const ChatRecord.turnEnd(messageId: "call-1", reason: TurnEnd.done),
      ]);

      away.hub.followSubAgent(state.id, "call-1");

      await waitForSync(
        () => away.hub.subAgentRecords(state.id, "call-1")?.length == 3,
      );
    },
  );

  test("a retitle arrives as a state diff", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    await home.repo.retitle(state.id, "Renamed");
    await waitForSync(
      () => away.hub.mirror(state.id)?.state.title == "Renamed",
    );
  });

  test("a retitle while a chat opens is not undone by its snapshot", () async {
    final store = _HoldableStore();
    await home.hub.dispose();
    home = await _Device.create("${tempDir.path}/held", store: store);
    final state = _seedChat(home);
    final heldRecords = Completer<void>();
    store.onRecordsHeld = heldRecords.complete;
    final release = store.holdNextRecords();
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    // Home has read the state it will send and is held reading the log: the
    // retitle reaches the mirror ahead of the snapshot answering that open.
    await heldRecords.future;
    await home.repo.retitle(state.id, "Renamed");
    await waitForSync(
      () => away.hub.mirror(state.id)?.state.title == "Renamed",
    );

    release();
    await waitForSync(() => away.hub.mirror(state.id)?.isLoading == false);
    expect(away.hub.mirror(state.id)?.state.title, "Renamed");
  });

  test(
    "deleting the home chat drops the mirror but not the row's owner",
    () async {
      final state = _seedChat(home);
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      away.hub.followChat(state.id);
      await waitForSync(() => away.hub.mirror(state.id) != null);

      await home.repo.deleteChat(state.id);
      await waitForSync(() => away.hub.mirror(state.id) == null);
    },
  );

  test("an attachment crosses as base64 chunks and reassembles", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    // Large enough to need more than one chunk at the wire's 48KB frame.
    final bytes = Uint8List.fromList(List.generate(120 * 1024, (i) => i % 251));
    final resource = await home.store.saveResource(
      state.id,
      "photo.bin",
      bytes,
    );

    final fetched = await away.hub.fetchResource(state.id, resource);
    expect(fetched, equals(bytes));
  });

  test("whether a project runs Omada is the home device's answer", () async {
    final now = DateTime.now();
    for (final project in ["work", "play"]) {
      await home.store.saveState(
        ChatState(
          id: project,
          title: project,
          project: project,
          createdAt: now,
          updatedAt: now,
        ),
      );
    }
    Future<void> omadaOn(AppConfig config, String project) async {
      await Directory(
        config.projectDir(project: project),
      ).create(recursive: true);
      await SettingsRepo(AppData(config)).write(
        SettingKeys.omada,
        true,
        SettingAddress.project(SettingsOrigin.here, project: project),
      );
    }

    await omadaOn(home.config, "work");
    // The same name on this end says the opposite, and must not count.
    await omadaOn(away.config, "play");

    final links = loopbackPair();
    await pair(links.$1, links.$2);
    await waitForSync(() => away.hub.remotes.value.length == 2);

    final omada = {
      for (final entry in away.hub.remotes.value)
        entry.state.project: entry.omada,
    };
    expect(omada, {"work": true, "play": false});
  });

  test("a chunk from a peer the fetch did not ask is ignored", () async {
    final state = await mirrored();
    final bytes = Uint8List.fromList(List.generate(120 * 1024, (i) => i % 251));
    final resource = await home.store.saveResource(
      state.id,
      "photo.bin",
      bytes,
    );

    final rogue = await pairedWithAway();
    final fetch = away.hub.fetchResource(state.id, resource);
    await rogue.hub.sendForTest(
      "away-chat",
      SyncMessage.resourceChunk(
        id: "r0",
        bytesB64: base64Encode([9, 9, 9]),
        done: false,
      ),
    );

    expect(await fetch, equals(bytes));
  });

  /// An artifact crosses as one zip under its synthetic name, which the far
  /// side unzips into its viewer's directory.
  test("an artifact crosses as one zip under its synthetic name", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    final artifactId = await home.store.createArtifact(
      state.id,
      "/nowhere",
      "index.html",
    );
    (home.store as FakeChatStore).stageArtifact(state.id, artifactId, {
      "index.html": utf8.encode("<p>hello</p>"),
      "assets/logo.png": Uint8List.fromList([1, 2, 3, 4]),
    });

    final fetched = await away.hub.artifactBytes(state.id, artifactId);
    expect(fetched, isNotNull);
    final files = [
      for (final member in ZipDecoder().decodeBytes(fetched!))
        if (!member.isDirectory) (member.name, member.readBytes()!),
    ];
    expect(
      files.map((f) => f.$1),
      containsAll(["index.html", "assets/logo.png"]),
    );
    expect(
      utf8.decode(files.firstWhere((f) => f.$1 == "index.html").$2),
      "<p>hello</p>",
    );
  });

  // The plan lives in home's workspace; a mirror reads it fresh each time,
  // since it changes while the turn works through it.
  test("a chat's plan crosses under its synthetic name, uncached", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    expect(await away.hub.planText(state.id), isNull);

    final store = home.store as FakeChatStore;
    store.stagePlan(state.id, "- [ ] one\n  how\n");
    expect(await away.hub.planText(state.id), "- [ ] one\n  how\n");
    store.stagePlan(state.id, "- [x] one\n  how\n");
    expect(await away.hub.planText(state.id), "- [x] one\n  how\n");
  });

  group("a mirrored chat's files", () {
    test("are listed, read and changed on its home device", () async {
      final state = await mirrored();
      final files = away.hub.workspaceOf(state.id);
      final dir = home.config.workspaceDir(state.id);

      final made = await files.createFile("/", "notes.md");
      await files.writeText(made, "# Notes");
      expect(
        await home.config.fs.file("$dir/notes.md").readAsString(),
        "# Notes",
      );

      final moved = await files.rename(made, "plan.md");
      expect((await files.list("/")).single.name, "plan.md");
      expect((await files.readTextHead(moved))?.text, "# Notes");
      expect(await files.readText(moved), "# Notes");

      await files.createFolder("/", "src");
      await files.deleteEntries([moved]);
      expect((await files.list("/")).single.isDirectory, isTrue);
      // Held in memory: nothing of it is on this device.
      expect(
        away.config.fs
            .directory(away.config.workspaceDir(state.id))
            .existsSync(),
        isFalse,
      );
    });

    test("what its home device refuses fails here, saying why", () async {
      final state = await mirrored();
      final files = away.hub.workspaceOf(state.id);
      await files.createFile("/", "notes.md");

      await expectLater(
        files.createFile("/", "notes.md"),
        throwsA(
          isA<RemoteWorkspaceFailure>().having(
            (e) => e.message,
            "message",
            contains("already there"),
          ),
        ),
      );
    });

    test("a save fails while the device is away", () async {
      final state = _seedChat(home);
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      away.hub.followChat(state.id);
      await waitForSync(() => away.hub.mirror(state.id) != null);
      await links.$1.close();
      await links.$2.close();
      await waitForSync(
        () =>
            away.hub.peers.value[home.identity.id]?.status ==
            PeerStatus.offline,
      );

      await expectLater(
        away.hub.workspaceOf(state.id).writeText("/notes.md", "lost"),
        throwsA(isA<RemoteWorkspaceFailure>()),
      );
    });

    // Three bytes each, so a chunk ends inside one: four and a part of them.
    final long = "€" * 50000;

    File notes(String chatId) =>
        home.config.fs.file("${home.config.workspaceDir(chatId)}/notes.md")
          ..createSync(recursive: true);

    /// Counts the full chunks that leave by [link], cutting it at the
    /// [cutAt]th.
    int Function() watchChunks(LoopbackChannel link, {int? cutAt}) {
      var chunks = 0;
      link.watchSends((bytes) {
        if (bytes < ResourceTransfers.chunkBytes) return;
        if (++chunks == cutAt) unawaited(link.close());
      });
      return () => chunks;
    }

    /// [home] over a store that can hold up a call made of it.
    Future<_HoldableStore> holdableHome() async {
      final store = _HoldableStore();
      await home.hub.dispose();
      home = await _Device.create("${tempDir.path}/held", store: store);
      return store;
    }

    Future<void> reconnect(String chatId) async {
      await waitForSync(() => !away.hub.isChatOnline(chatId));
      await redial();
      await waitForSync(() => away.hub.isChatOnline(chatId));
    }

    test("cross in chunks, both ways", () async {
      final links = loopbackPair();
      final state = await mirrored(links);
      final file = notes(state.id);
      final sent = watchChunks(links.$2);
      final received = watchChunks(links.$1);
      final files = away.hub.workspaceOf(state.id);

      await files.writeText("/notes.md", long);
      expect(file.readAsStringSync(), long);
      expect(sent(), 4);

      final head = await files.readTextHead("/notes.md");
      expect(head, WorkspaceText(long, truncated: false));
      expect(received(), 4);
      expect(await files.readText("/notes.md"), long);
      expect(received(), 8);
    });

    test("open as what they are: cut short, empty or not text", () async {
      final state = await mirrored();
      final files = away.hub.workspaceOf(state.id);
      final file = notes(state.id);

      expect(
        await files.readTextHead("/notes.md"),
        const WorkspaceText("", truncated: false),
      );
      expect(await files.readText("/notes.md"), "");

      file.writeAsStringSync(long * 2);
      expect(
        await files.readTextHead("/notes.md"),
        const WorkspaceText("", truncated: true),
      );
      expect(await files.readText("/notes.md"), long * 2);

      file.writeAsBytesSync([0, 1]);
      expect(await files.readTextHead("/notes.md"), isNull);
    });

    test("a save cut off midway leaves the file as it was", () async {
      final links = loopbackPair();
      final state = await mirrored(links);
      final file = notes(state.id)..writeAsStringSync("old");
      watchChunks(links.$2, cutAt: 2);
      final files = away.hub.workspaceOf(state.id);

      await expectLater(
        files.writeText("/notes.md", long),
        throwsA(isA<RemoteWorkspaceFailure>()),
      );

      // Behind the first at home, which is over once this is.
      await reconnect(state.id);
      await files.writeText("/other.md", "new");
      expect(file.readAsStringSync(), "old");
    });

    test("a rename waits for the save made before it", () async {
      final store = await holdableHome();
      final state = await mirrored();
      final file = notes(state.id);
      final files = away.hub.workspaceOf(state.id);

      final release = store.holdNext();
      final both = Future.wait([
        files.writeText("/notes.md", long),
        files.rename("/notes.md", "plan.md"),
      ]);
      // A listing waits for neither, and is asked for after both.
      expect((await files.list("/")).single.name, "notes.md");
      release();
      await both;

      expect((await files.list("/")).single.name, "plan.md");
      expect(file.parent.childFile("plan.md").readAsStringSync(), long);
    });

    test("a read cut off midway fails, and the next one is whole", () async {
      final links = loopbackPair();
      final state = await mirrored(links);
      notes(state.id).writeAsStringSync(long);
      watchChunks(links.$1, cutAt: 2);
      final files = away.hub.workspaceOf(state.id);

      await expectLater(
        files.readText("/notes.md"),
        throwsA(
          isA<RemoteWorkspaceFailure>().having(
            (e) => "$e",
            "text",
            "${home.hub.deviceName}: The device is out of reach.",
          ),
        ),
      );

      await reconnect(state.id);
      expect(await files.readText("/notes.md"), long);
    });

    test("a save with no text behind it writes nothing", () async {
      final state = await mirrored();
      final file = notes(state.id)..writeAsStringSync("old");
      await away.hub.sendForTest(
        state.id,
        SyncMessage.workspaceCall(
          requestId: "none",
          chatId: state.id,
          request: const WorkspaceCall.write("/notes.md", 4),
        ),
      );

      // Behind it at home, which is over once this is.
      await away.hub.workspaceOf(state.id).writeText("/other.md", "new");
      expect(file.readAsStringSync(), "old");
    });

    test("a save's text goes to no device but the chat's own", () async {
      final store = await holdableHome();
      final state = await mirrored();
      notes(state.id);
      final rogue = await pairedWithAway();

      final release = store.holdNext();
      final saving = away.hub
          .workspaceOf(state.id)
          .writeText("/notes.md", "private");
      expect(
        await rogue.hub.fetchResource("away-chat", ".workspace/w0"),
        isNull,
      );

      release();
      await saving;
    });
  });

  test("an artifact that is not there answers null, not a hang", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    expect(await away.hub.artifactBytes(state.id, "gone"), isNull);
  });

  test("a second ask for the same artifact answers from the cache", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    final artifactId = await home.store.createArtifact(
      state.id,
      "/nowhere",
      "index.html",
    );
    (home.store as FakeChatStore).stageArtifact(state.id, artifactId, {
      "index.html": utf8.encode("<p>hello</p>"),
    });

    final first = await away.hub.artifactBytes(state.id, artifactId);
    // Cut the wire: a second ask can only be answered from the cache.
    await links.$1.close();
    await links.$2.close();
    await waitForSync(
      () =>
          away.hub.peers.value[home.identity.id]?.status == PeerStatus.offline,
    );

    expect(await away.hub.artifactBytes(state.id, artifactId), first);
  });

  test(
    "a re-published artifact is fetched fresh, not stale from the cache",
    () async {
      final state = _seedChat(home);
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      away.hub.followChat(state.id);
      await waitForSync(() => away.hub.mirror(state.id) != null);

      final artifactId = await home.store.createArtifact(
        state.id,
        "/nowhere",
        "index.html",
      );
      (home.store as FakeChatStore).stageArtifact(state.id, artifactId, {
        "index.html": utf8.encode("<p>v1</p>"),
      });
      final first = await away.hub.artifactBytes(state.id, artifactId);
      final announced = away.hub.artifactRepublished.first;

      // A mid-turn re-publish rides `recordAppend` like any other part.
      (home.store as FakeChatStore).stageArtifact(state.id, artifactId, {
        "index.html": utf8.encode("<p>v2</p>"),
      });
      final now = DateTime.now();
      await home.repo.append(state.id, [
        ChatRecord.message(
          id: "m2",
          role: MessageRole.assistant,
          createdAt: now,
        ),
        ChatRecord.part(
          messageId: "m2",
          index: 0,
          part: MessagePart.artifact(
            artifactId: artifactId,
            entryFile: "index.html",
            title: "t",
          ),
        ),
      ]);
      await waitForSync(
        () => away.hub
            .mirror(state.id)!
            .records
            .any(
              (r) =>
                  r is PartRecord &&
                  r.messageId == "m2" &&
                  r.part is ArtifactPart,
            ),
      );

      expect(await announced, (chatId: state.id, artifactId: artifactId));
      final second = await away.hub.artifactBytes(state.id, artifactId);
      expect(second, isNot(first));
      final files = [
        for (final member in ZipDecoder().decodeBytes(second!))
          if (!member.isDirectory) (member.name, member.readBytes()!),
      ];
      expect(
        utf8.decode(files.firstWhere((f) => f.$1 == "index.html").$2),
        "<p>v2</p>",
      );
    },
  );

  test("a reconnect announces the artifacts its held records name", () async {
    final state = _seedChat(home);
    final artifactId = await home.store.createArtifact(
      state.id,
      "/nowhere",
      "index.html",
    );
    await home.repo.append(state.id, [
      ChatRecord.message(
        id: "m2",
        role: MessageRole.assistant,
        createdAt: DateTime.now(),
      ),
      ChatRecord.part(
        messageId: "m2",
        index: 0,
        part: MessagePart.artifact(
          artifactId: artifactId,
          entryFile: "index.html",
          title: "t",
        ),
      ),
    ]);

    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(
      () =>
          away.hub
              .mirror(state.id)
              ?.records
              .any((r) => r is PartRecord && r.part is ArtifactPart) ??
          false,
    );
    final announced = away.hub.artifactRepublished.first;

    await links.$1.close();
    await links.$2.close();
    await waitForSync(
      () =>
          away.hub.peers.value[home.identity.id]?.status == PeerStatus.offline,
    );
    await redial();

    expect(await announced, (chatId: state.id, artifactId: artifactId));
  });

  test("a fetch for an unknown resource answers null, not a hang", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    expect(await away.hub.fetchResource(state.id, "gone.bin"), isNull);
  });

  test("a disconnect is held to on both devices", () async {
    final links = loopbackPair();
    await pair(links.$1, links.$2);

    await home.hub.disconnect(away.identity.id);

    await waitForSync(
      () =>
          away.hub.peers.value[home.identity.id]?.status ==
          PeerStatus.disconnected,
    );
    expect(
      home.hub.peers.value[away.identity.id]?.status,
      PeerStatus.disconnected,
    );
  });

  test("two devices on one cloud account pair and connect", () async {
    final board = FakeCloudBoard();
    final links = FakePeerLinks();
    Future<_Device> device(String name) => _Device.create(
      "${tempDir.path}/$name",
      cloudBoard: board,
      createLink: links.create,
    );
    final mac = await device("mac");
    final phone = await device("phone");
    addTearDown(mac.hub.dispose);
    addTearDown(phone.hub.dispose);
    for (final joining in [mac, phone, mac]) {
      await joining.hub.cloud!.refresh();
    }

    await phone.hub.connect(mac.identity.id);

    await waitForSync(() => mac.hub.isDeviceOnline(phone.identity.id));
    expect(phone.hub.isDeviceOnline(mac.identity.id), isTrue);
  });

  test("going offline keeps the stale snapshot and says so", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    await links.$1.close();
    await links.$2.close();
    await waitForSync(
      () =>
          away.hub.peers.value[home.identity.id]?.status == PeerStatus.offline,
    );

    // The point of keeping it: what was read stays readable.
    expect(away.hub.mirror(state.id), isNotNull);
    expect(away.hub.remotes.value.single.online, isFalse);
  });

  test(
    "reconnecting resumes from the line count, not a second full log",
    () async {
      final state = _seedChat(home);
      var links = loopbackPair();
      await pair(links.$1, links.$2);
      away.hub.followChat(state.id);
      await waitForSync(
        () =>
            away.hub.mirror(state.id)?.records.length ==
            (home.store as FakeChatStore).records(state.id).length,
      );
      final heldBefore = away.hub.mirror(state.id)!.records.length;

      await links.$1.close();
      await links.$2.close();
      await waitForSync(
        () =>
            away.hub.peers.value[home.identity.id]?.status ==
            PeerStatus.offline,
      );

      // Said while the peer was gone.
      await home.repo.append(state.id, [
        ChatRecord.turnEnd(messageId: "m1", reason: TurnEnd.done),
      ]);

      links = loopbackPair();
      await pair(
        links.$1,
        links.$2,
        knownToHome: away.identity.id,
        knownToAway: home.identity.id,
      );
      // followChat is still desired, so the reconnecting welcome re-opens it.
      await waitForSync(
        () =>
            away.hub.mirror(state.id)!.records.length ==
            (home.store as FakeChatStore).records(state.id).length,
      );

      final mirror = away.hub.mirror(state.id)!;
      expect(mirror.records.length, heldBefore + 1);
      // No duplicate of what the first session already carried.
      expect(mirror.records.whereType<MessageRecord>().map((m) => m.id), [
        "m1",
        "r1",
      ]);
    },
  );

  test("a redial over a connection not yet seen dead stays online", () async {
    final first = loopbackPair();
    await pair(first.$1, first.$2);
    final second = loopbackPair();
    await pair(
      second.$1,
      second.$2,
      knownToHome: away.identity.id,
      knownToAway: home.identity.id,
    );
    // The superseded connection closes after the new one is filed.
    await pumpEventQueue();

    expect(home.hub.peers.value[away.identity.id]?.status, PeerStatus.online);
    expect(away.hub.peers.value[home.identity.id]?.status, PeerStatus.online);
  });

  test("pairing again over a kept record takes the new secret", () async {
    final old = generatePsk();
    final first = loopbackPair();
    await pairing(home, away, first.$1, first.$2, psk: old);
    // Away forgot the pair; home kept its record.
    await away.hub.revoke(home.identity.id);

    final fresh = generatePsk();
    final second = loopbackPair();
    await pairing(home, away, second.$1, second.$2, psk: fresh);

    expect(await home.registry.pairingSecret(away.identity.id), fresh);
    expect(home.hub.admitsReconnect(fresh), isTrue);
    expect(home.hub.admitsReconnect(old), isFalse);
  });

  group("a peer's name", () {
    test("is the one it gives, on every connection", () async {
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      final record = (await home.registry.byId(away.identity.id))!;
      await home.registry.add(record.announcing("localhost"));

      await redial();

      final now = (await home.registry.byId(away.identity.id))!;
      expect(now.name, away.hub.deviceName);
      expect(home.hub.peers.value[away.identity.id]?.name, now.name);
    });

    test("is the user's once renamed here", () async {
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      await home.hub.rename(away.identity.id, "Desk");

      await redial();

      expect((await home.registry.byId(away.identity.id))!.name, "Desk");
      expect(home.hub.peers.value[away.identity.id]?.name, "Desk");
    });
  });

  test("a chat made after pairing appears in the mirror's list", () async {
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    await waitForSync(() => away.hub.peers.value.isNotEmpty);

    final state = _seedChat(home);
    await home.repo.saveState(state);
    await waitForSync(
      () => away.hub.remotes.value.any((e) => e.chatId == state.id),
    );

    expect(away.hub.remotes.value.single.state.title, "Home chat");
  });

  test(
    "chats there were none of at connecting are listed once there are",
    () async {
      await home.hub.dispose();
      home = await _Device.create("${tempDir.path}/late", attached: false);
      final state = _seedChat(home);
      await home.store.saveState(state);
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      expect(away.hub.remotes.value, isEmpty);

      home.hub.attach(home.repo);
      await waitForSync(
        () => away.hub.remotes.value.any((e) => e.chatId == state.id),
      );
    },
  );

  test("a listing read late does not take back a newer chat", () async {
    final store = _HoldableStore();
    await home.hub.dispose();
    home = await _Device.create("${tempDir.path}/held", store: store);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    await waitForSync(
      () => away.hub.deviceProjects.value.containsKey(home.identity.id),
    );
    var listings = 0;
    away.hub.deviceProjects.addListener(() => listings++);

    final release = store.holdNextList();
    await home.repo.createProject("work");
    await waitForSync(() => store.reading == 1);
    final state = _seedChat(home);
    final heard = home.repo.changes.firstWhere((e) => e is StateChanged);
    await home.repo.saveState(state);
    await heard;
    release();

    await waitForSync(() => listings == 2);
    // Read beside the held one, the newer listing could go out first.
    expect(store.mostReadAtOnce, 1);
    expect(away.hub.remotes.value.map((e) => e.chatId), [state.id]);
  });

  test("mirrored bytes are dropped with the mirror they belong to", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);
    away.hub.byteCache.put(state.id, "photo.bin", Uint8List(8));

    await home.repo.deleteChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) == null);

    expect(away.hub.byteCache.get(state.id, "photo.bin"), isNull);
  });

  test("a revoked device is not let back in", () async {
    final state = _seedChat(home);
    final links = loopbackPair();
    final psk = generatePsk();
    await pairing(home, away, links.$1, links.$2, psk: psk);
    away.hub.followChat(state.id);
    await waitForSync(() => away.hub.mirror(state.id) != null);

    await home.hub.revoke(away.identity.id);

    // Clearing everything but the derived token left a revoked device able to
    // redial.
    expect(home.hub.admitsReconnect(psk), isFalse);
  });

  test("revoking a device takes its mirrors and its row with it", () async {
    final state = _seedChat(home);
    await home.data.write(
      SettingsOrigin.here,
      DataNamespaces.settings,
      SettingKeys.totalContext,
      1000000,
    );
    final links = loopbackPair();
    await pair(links.$1, links.$2);
    away.hub.followChat(state.id);
    final homeId = home.identity.id;
    // The chat's settings are held here in memory, and the copy kept of the
    // device's app settings is filed under `sync/<deviceId>/`; both go with
    // the rest of it.
    await waitForSync(
      () =>
          away.hub.mirror(state.id) != null &&
          away.data.has(
            SettingsOrigin.device(homeId),
            DataNamespaces.chatMeta,
            chat: state.id,
          ),
    );
    // Home choosing sends its document, which is what away keeps a copy of.
    await waitForSync(
      () => home.hub.settingsSync.undecided.value.contains(away.identity.id),
    );
    await home.hub.settingsSync.choose(away.identity.id, homeId);
    final replica = "${away.config.syncDir}/$homeId";
    await waitForSync(() => away.config.fs.directory(replica).existsSync());

    await away.hub.revoke(homeId);

    expect(away.hub.mirror(state.id), isNull);
    expect(away.hub.remotes.value, isEmpty);
    expect(away.hub.peers.value, isEmpty);
    expect(await away.registry.list(), isEmpty);
    expect(away.config.fs.directory(replica).existsSync(), isFalse);
    expect(
      away.data.has(SettingsOrigin.device(homeId), DataNamespaces.settings),
      isFalse,
    );
    expect(
      away.data.has(
        SettingsOrigin.device(homeId),
        DataNamespaces.chatMeta,
        chat: state.id,
      ),
      isFalse,
    );
  });

  /// Driving a chat from the other end: what a following device sends runs on
  /// the home device, and nothing else does.
  group("driving", () {
    late _Turns turns;

    setUp(
      () =>
          home.hub.remoteTurns = turns = _Turns(home.repo, home.config)
            ..hub = home.hub,
    );

    test(
      "a rename of a connected device lands on every name it is said",
      () async {
        final state = await mirrored();

        await home.hub.rename(away.identity.id, "Renamed Away");
        expect(home.hub.peers.value[away.identity.id]!.name, "Renamed Away");

        // Remotes rows derive their name from the book; the mirror's field
        // stays the creation-time fallback.
        expect(away.hub.mirror(state.id)!.deviceName, home.hub.deviceName);
        await away.hub.rename(home.identity.id, "Renamed Home");
        expect(
          away.hub.remotes.value
              .firstWhere((entry) => entry.chatId == state.id)
              .deviceName,
          "Renamed Home",
        );
      },
    );

    test("a say steering the home device's turn reaches the mirror, which "
        "can ask for it now", () async {
      final state = await mirrored();

      home.hub.publishTurn(
        state.id,
        running: true,
        steering: const [SyncSteering(id: "s1", text: "use the other file")],
        calls: const ["c1"],
      );
      await waitForSync(() => away.hub.mirror(state.id)!.steering.isNotEmpty);
      final mirror = away.hub.mirror(state.id)!;
      final say = mirror.steering.single;
      expect((say.id, say.text), ("s1", "use the other file"));
      expect(mirror.calls, ["c1"]);

      await away.hub.steerNowRemote(state.id, say.id);
      await waitForSync(() => turns.steeredNow.isNotEmpty);
      expect(turns.steeredNow, [(state.id, "s1")]);
    });

    test("a following device's prompt runs on the home device", () async {
      final state = await mirrored();

      await away.hub.sendRemotePrompt(state.id, "do the thing");
      await waitForSync(() => turns.prompts.isNotEmpty);

      expect(turns.prompts.single, (state.id, "do the thing"));
    });

    test("its attachments travel with its prompt and arrive whole", () async {
      final state = await mirrored();
      // Past one frame, so the pieces have to be put back together.
      final bytes = Uint8List.fromList(List.generate(70000, (i) => i % 251));

      await away.hub.sendRemotePrompt(
        state.id,
        "look",
        attachments: [
          Attachment(
            filename: "a.bin",
            mimeType: "application/octet-stream",
            bytes: bytes,
          ),
        ],
      );
      await waitForSync(() => turns.prompts.isNotEmpty);

      final sent = turns.attached.single.single;
      expect(
        (sent.filename, sent.mimeType),
        ("a.bin", "application/octet-stream"),
      );
      expect(sent.bytes, bytes);
    });

    test("every verb reaches the home device's own controller", () async {
      final state = await mirrored();

      await away.hub.resumeRemote(state.id);
      await away.hub.respondRemoteApproval(state.id, "a1", true);
      await away.hub.answerRemoteQuestions(state.id, "q1", ["yes"]);
      await away.hub.stopCallRemote(state.id, "s1");
      await away.hub.backgroundCallRemote(state.id, "b1");
      await away.hub.steerNowRemote(state.id, "m1");
      await away.hub.abortRemote(state.id);
      await waitForSync(() => turns.aborted.isNotEmpty);

      expect(turns.resumed, [state.id]);
      expect(turns.approved, [(state.id, "a1", true)]);
      expect(turns.stoppedCalls, [(state.id, "s1")]);
      expect(turns.backgroundedCalls, [(state.id, "b1")]);
      expect(turns.steeredNow, [(state.id, "m1")]);
      expect(turns.aborted, [state.id]);
      // Compared field by field: freezed's unmodifiable list is not `==` to a
      // literal.
      expect(turns.answered.single.$1, state.id);
      expect(turns.answered.single.$2, "q1");
      expect(turns.answered.single.$3, ["yes"]);
    });

    test("a setup card's values and sign-in are kept on the home device, "
        "which says whether it then wants a sign-in", () async {
      final state = await mirrored();
      turns.mcpSignIn = true;

      final values = await away.hub.setUpMcpRemote(
        state.id,
        "s1",
        values: {"Authorization": "Bearer x"},
      );
      turns.mcpSignIn = false;
      final tokens = await away.hub.setUpMcpRemote(
        state.id,
        "s1",
        tokens: "{}",
      );

      expect((values, tokens), (true, false));
      // Field by field: a record holding a map is not `==` to a literal.
      expect(
        [for (final (c, s, _, t) in turns.mcpSetups) (c, s, t)],
        [(state.id, "s1", null), (state.id, "s1", "{}")],
      );
      expect(turns.mcpSetups.map((s) => s.$3), [
        {"Authorization": "Bearer x"},
        isEmpty,
      ]);
    });

    test("a setup for a server the chat lacks fails on the mirror", () async {
      final state = await mirrored();
      turns.mcpSignIn = null;

      await expectLater(
        away.hub.setUpMcpRemote(state.id, "gone", values: {"K": "v"}),
        throwsA(
          isA<McpSetupError>().having(
            (e) => e.failure,
            "failure",
            McpSetupFailure.notKept,
          ),
        ),
      );
    });

    test("its edits reach the home device's controller", () async {
      final state = await mirrored();

      await away.hub.editRemote(state.id, "m1", "again");
      await away.hub.regenerateRemote(state.id, "r1");
      await away.hub.stepThreadRemote(state.id, "r1", -1);
      await away.hub.deleteThreadRemote(state.id, "r1");
      await waitForSync(() => turns.edits.length == 4);

      expect(turns.edits, [
        ("edit", state.id, "m1", "again"),
        ("regenerate", state.id, "r1", null),
        ("step", state.id, "r1", -1),
        ("delete", state.id, "r1", null),
      ]);
    });

    test("a card's move and its reset reach the home device's "
        "controller", () async {
      final state = await mirrored();

      await away.hub.cardStateRemote(state.id, "c1", {"page": 2});
      await away.hub.cardStateRemote(state.id, "c1", null);
      await waitForSync(() => turns.edits.length == 2);

      final [(_, chatId, callId, moved), (_, _, _, reset)] = turns.edits;
      expect((chatId, callId), (state.id, "c1"));
      // Field by field: the state arrives as a decoded map.
      expect(moved, {"page": 2});
      expect(reset, isNull);
    });

    test("a card's states reach the mirror in its snapshot and on every "
        "move", () async {
      final state = _seedChat(home);
      await home.repo.cards.move(state.id, "c1", {"page": 1});
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      away.hub.followChat(state.id);
      await waitForSync(
        () => away.hub.chatOf(state.id)?.cardStates.of("c1") != null,
      );

      await home.repo.cards.move(state.id, "c2", {"page": 2});
      await waitForSync(
        () => away.hub.chatOf(state.id)?.cardStates.of("c2") != null,
      );
      expect(away.hub.chatOf(state.id)!.cardStates.of("c1"), {"page": 1});
    });

    test("an edit from a device not following the chat is dropped", () async {
      final state = await mirrored();
      final other = await _Device.create("${tempDir.path}/other");
      addTearDown(other.hub.dispose);
      final links = loopbackPair();
      await pairing(home, other, links.$1, links.$2, psk: generatePsk());
      // Listed there, never opened.
      await waitForSync(() => other.hub.mirror(state.id) != null);

      await other.hub.sendForTest(
        state.id,
        SyncMessage.regenerate(chatId: state.id, messageId: "r1"),
      );
      await Future<void>.delayed(Duration.zero);

      expect(turns.edits, isEmpty);
    });

    test("the mirror's repository writes land at home, and wait "
        "for the reply", () async {
      final state = await mirrored();

      await away.repo.saveMeta(state.id, ChatMeta(model: "m"));
      expect((await home.repo.loadMeta(state.id)).model, "m");
      expect((await away.repo.loadMeta(state.id)).model, "m");

      await away.repo.retitle(state.id, "Renamed");
      expect((await home.store.loadState(state.id))!.title, "Renamed");
      expect(away.hub.mirror(state.id)!.state.title, "Renamed");

      final pinned = await away.repo.pinChat(
        state.id,
        away.hub.mirror(state.id)!.state,
      );
      expect(pinned.pinned, isTrue);
      expect((await home.store.loadState(state.id))!.pinned, isTrue);

      await away.repo.deleteChat(state.id);
      expect(away.hub.mirror(state.id), isNull);
      expect(await home.store.loadState(state.id), isNull);
    });

    test("a change to the chat does not answer a pending write", () async {
      final state = await mirrored();
      final held = Completer<void>();
      addTearDown(() {
        if (!held.isCompleted) held.complete();
      });
      turns.beforeRetitle = () async {
        final current = (await home.store.loadState(state.id))!;
        await home.repo.saveState(current.copyWith(pinned: true));
        await held.future;
      };

      var answered = false;
      final writing = away.repo
          .retitle(state.id, "Renamed")
          .whenComplete(() => answered = true);
      await waitForSync(() => away.hub.mirror(state.id)!.state.pinned);
      expect(answered, isFalse);

      held.complete();
      await writing;
      expect(away.hub.mirror(state.id)!.state.title, "Renamed");
    });

    test(
      "a write to a chat this device never opened is answered too",
      () async {
        final state = _seedChat(home);
        final links = loopbackPair();
        await pair(links.$1, links.$2);
        await waitForSync(() => away.hub.mirror(state.id) != null);

        await away.repo.retitle(state.id, "From the sidebar");

        expect(away.hub.mirror(state.id)!.state.title, "From the sidebar");
      },
    );

    test("a state write cannot move a chat or name another", () async {
      final state = await mirrored();

      await away.hub.sendForTest(
        state.id,
        SyncMessage.stateWrite(chatId: "elsewhere", state: state),
      );
      await away.repo.saveState(state.copyWith(project: "work"));

      expect(await home.store.loadState("elsewhere"), isNull);
      expect((await home.store.loadState(state.id))!.project, isNull);
    });

    test(
      "a write home refuses ends rather than acting as if it landed",
      () async {
        final state = await mirrored();
        // Gone from the home device without the mirror being told.
        await home.store.delete(state.id);

        await expectLater(
          away.repo.retitle(state.id, "Renamed"),
          throwsA(
            isA<RemoteWriteFailed>().having(
              (e) => e.reason,
              "reason",
              endsWith("refused the change."),
            ),
          ),
        );
      },
    );

    test(
      "a write that fails at home is refused, not left to time out",
      () async {
        final state = await mirrored();
        turns.beforeRetitle = () async => throw StateError("disk full");

        await expectLater(
          away.repo.retitle(state.id, "Renamed"),
          throwsA(
            isA<RemoteWriteFailed>().having(
              (e) => e.reason,
              "reason",
              endsWith("refused the change."),
            ),
          ),
        );
        expect(away.hub.mirror(state.id)!.state.title, isNot("Renamed"));
      },
    );

    test(
      "a write with the home device away gives up rather than hangs",
      () async {
        final state = _seedChat(home);
        final links = loopbackPair();
        await pair(links.$1, links.$2);
        away.hub.followChat(state.id);
        await waitForSync(() => away.hub.mirror(state.id) != null);
        await links.$1.close();
        await links.$2.close();
        await waitForSync(() => !away.hub.isChatOnline(state.id));

        await expectLater(
          away.repo.saveMeta(state.id, ChatMeta(model: "m")),
          throwsA(
            isA<RemoteWriteFailed>().having(
              (e) => e.reason,
              "reason",
              endsWith("did not answer."),
            ),
          ),
        );

        expect((await home.repo.loadMeta(state.id)).model, isNull);
      },
    );

    test("a paired device's projects are named in its listing", () async {
      await home.repo.createProject("work");
      await mirrored();

      expect(away.hub.deviceProjects.value[home.identity.id], ["work"]);
    });

    test(
      "a project made or deleted there is listed here, and waited on",
      () async {
        await mirrored();

        expect(
          await away.hub.createRemoteProject(
            home.identity.id,
            "notes",
            settings: ProjectSettings(description: "jottings"),
          ),
          isTrue,
        );
        expect(await home.repo.listProjects(), contains("notes"));
        expect(home.repo.projectSettings("notes").description, "jottings");
        expect(
          away.hub.deviceProjects.value[home.identity.id],
          contains("notes"),
        );
        // Refused rather than left to time out.
        expect(
          await away.hub.createRemoteProject(home.identity.id, "notes"),
          isFalse,
        );

        expect(
          await away.hub.deleteRemoteProject(home.identity.id, "notes"),
          isTrue,
        );
        expect(await home.repo.listProjects(), isNot(contains("notes")));
        expect(
          await away.hub.deleteRemoteProject(home.identity.id, "notes"),
          isFalse,
        );
        expect(
          away.hub.deviceProjects.value[home.identity.id],
          isNot(contains("notes")),
        );
      },
    );

    test(
      "a project is read while open, written there, and forgotten after",
      () async {
        await home.repo.createProject("work");
        await mirrored();
        final ProjectRef work = (device: home.identity.id, project: "work");
        // What the replica here holds of its settings, as the page reads them.
        ProjectSettings theirs() => SettingsRepo(
          away.data,
        ).projectAt(SettingsOrigin.device(home.identity.id), project: "work");

        away.hub.followProject(work);
        await waitForSync(() => away.hub.remoteProject(work) != null);
        expect(home.hub.servedProjects.value, {"work"});
        expect(theirs().omada, isFalse);
        expect(away.hub.remoteProject(work)!.sandboxed, isFalse);

        await away.hub.writeRemoteProject(work, theirs().copy()..omada = true);
        expect(home.repo.projectSettings("work").omada, isTrue);
        await waitForSync(() => theirs().omada);

        // A change at home reaches whoever has it open.
        await home.repo.saveProjectSettings(
          "work",
          home.repo.projectSettings("work")..description = "at home",
        );
        home.hub.publishProject("work");
        await waitForSync(() => theirs().description == "at home");

        // So does a driver picked there that enforces the sandbox.
        turns.sandboxed = true;
        home.hub.publishProject("work");
        await waitForSync(
          () => away.hub.remoteProject(work)!.sandboxed == true,
        );

        away.hub.unfollowProject(work);
        expect(away.hub.remoteProject(work), isNull);
        await waitForSync(() => home.hub.servedProjects.value.isEmpty);
      },
    );

    test(
      "a project's skills and agents come with it, past one message",
      () async {
        await home.repo.createProject("work");
        await mirrored();
        final ProjectRef work = (device: home.identity.id, project: "work");
        turns.libraries["work"] = PromptLibrary([
          for (var i = 0; i < 80; i++)
            PromptDocument(
              kind: i.isEven ? CompletionKind.skill : CompletionKind.agent,
              name: "entry-$i",
              frontmatter: {"description": "d" * 1000},
              body: "b" * 1000,
            ),
        ]);

        away.hub.followProject(work);
        await waitForSync(
          () => away.hub.remoteProject(work)?.library.all.length == 80,
        );
        final skill = away.hub
            .remoteProject(work)!
            .library
            .find(CompletionKind.skill, "entry-0")!;
        expect(skill.description, "d" * 1000);
        expect(skill.body, "b" * 1000);

        // A settings write leaves the library as it was.
        await away.hub.writeRemoteProject(work, ProjectSettings(omada: true));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(away.hub.remoteProject(work)!.library.all.length, 80);

        // A change at home reaches whoever has it open.
        turns.libraries["work"] = PromptLibrary.empty;
        home.hub.publishPrompts("work");
        await waitForSync(
          () => away.hub.remoteProject(work)!.library.all.isEmpty,
        );
      },
    );

    test("a project's memories are read and changed there", () async {
      await home.repo.createProject("work");
      await mirrored();
      final memories = away.hub.memoriesOf((
        device: home.identity.id,
        project: "work",
      ));
      final store = turns.memories("work");

      await memories.add("the build uses pnpm");
      final [added] = await store.entries();
      expect(added.text, "the build uses pnpm");
      await memories.pin(added.id);
      expect((await memories.entries()).single.pinned, isTrue);
      expect((await memories.search("pnpm")).single.id, added.id);
      await memories.delete(added.id);
      expect(await store.entries(), isEmpty);
    });

    test(
      "a project not on the home device is neither read nor written",
      () async {
        await mirrored();
        final ProjectRef nowhere = (
          device: home.identity.id,
          project: "nowhere",
        );

        away.hub.followProject(nowhere);
        expect(
          await away.hub.writeRemoteProject(
            nowhere,
            ProjectSettings(omada: true),
          ),
          contains("nowhere is not a project here"),
        );

        expect(away.hub.remoteProject(nowhere), isNull);
        expect(
          home.data.has(
            SettingsOrigin.here,
            DataNamespaces.projectSettings,
            project: "nowhere",
          ),
          isFalse,
        );
      },
    );

    test("an open project stays readable while its device is away, and is "
        "read again when it is back", () async {
      _seedChat(home);
      var links = loopbackPair();
      await pair(links.$1, links.$2);
      final ProjectRef base = (device: home.identity.id, project: null);
      away.hub.followProject(base);
      await waitForSync(() => away.hub.remoteProject(base) != null);

      await links.$1.close();
      await links.$2.close();
      await waitForSync(() => !away.hub.isDeviceOnline(home.identity.id));
      expect(away.hub.remoteProject(base), isNotNull);

      await home.repo.saveProjectSettings(
        null,
        ProjectSettings(description: "while away"),
      );
      home.hub.publishProject(null);
      links = loopbackPair();
      await pair(
        links.$1,
        links.$2,
        knownToHome: away.identity.id,
        knownToAway: home.identity.id,
      );
      await waitForSync(
        () =>
            SettingsRepo(away.data)
                .projectAt(
                  SettingsOrigin.device(home.identity.id),
                  project: null,
                )
                .description ==
            "while away",
      );
    });

    test("a chat started from here is made there and listed before it is "
        "answered", () async {
      await home.repo.createProject("work");
      await mirrored();

      final id = (await away.hub.startRemoteChat((
        device: home.identity.id,
        project: "work",
      ), "hello"))?.chatId;

      expect(id, isNotNull);
      expect((await home.store.loadState(id!))!.project, "work");
      expect(away.hub.mirror(id), isNotNull);
      expect(turns.prompts.last, (id, "hello"));
    });

    test(
      "a chat started from here is made with the settings picked for it",
      () async {
        await home.repo.createProject("work");
        await mirrored();

        final id = (await away.hub.startRemoteChat(
          (device: home.identity.id, project: "work"),
          "hello",
          meta: ChatMeta(memoryOff: true),
        ))?.chatId;

        expect(id, isNotNull);
        expect((await home.repo.loadMeta(id!)).memoryOff, isTrue);
      },
    );

    test(
      "a chat asked for in a project that is not there is not made",
      () async {
        await mirrored();

        final reply = await away.hub.startRemoteChat((
          device: home.identity.id,
          project: "nowhere",
        ), "hi");

        expect(reply!.ok, isFalse);
        expect(reply.chatId, isNull);
        expect(turns.prompts, isEmpty);
      },
    );

    test("a prompt from a device not following the chat is dropped", () async {
      final state = await mirrored();
      final other = await _Device.create("${tempDir.path}/other");
      addTearDown(other.hub.dispose);
      final links = loopbackPair();
      await pairing(home, other, links.$1, links.$2, psk: generatePsk());
      // Listed there, never opened.
      await waitForSync(() => other.hub.mirror(state.id) != null);

      expect((await other.hub.sendRemotePrompt(state.id, "hi"))!.ok, isFalse);
      expect(turns.prompts, isEmpty);
    });

    test("the turn the home device is running reaches the mirror, its "
        "sub-agents at work with it", () async {
      const subAgent = RunningSubAgent(
        id: "s1",
        callId: "s1",
        agent: "explore",
        prompt: "find the parser",
        background: true,
      );
      final state = await mirrored();
      await waitForSync(() => home.hub.servedChats.value.contains(state.id));

      home.hub.publishTurn(
        state.id,
        running: true,
        approvals: const [
          ToolApproval(id: "a1", toolName: "bash", argumentsText: "ls"),
        ],
        asks: const [SyncAsk(id: "q1", argumentsJson: "{}")],
        status: "Thinking",
        subAgents: const [subAgent],
      );
      await waitForSync(() => away.hub.mirror(state.id)!.running);

      final mirror = away.hub.mirror(state.id)!;
      expect(mirror.approvals.single.argumentsText, "ls");
      expect(mirror.asks.single.id, "q1");
      expect(mirror.status, "Thinking");
      expect(mirror.runningSubAgents, [subAgent]);
    });
  });

  /// The read-only page's model over a real mirror, where there is a peer to
  /// lose.
  test(
    "the mirror's model replays the log, and says when it went stale",
    () async {
      final state = _seedChat(home);
      final links = loopbackPair();
      await pair(links.$1, links.$2);

      final container = ProviderContainer(
        overrides: [
          syncHubProvider.overrideWithValue(away.hub),
          remoteEntryProvider.overrideWith(
            (ref, id) => id == state.id
                ? RemoteChatEntry(
                    chatId: state.id,
                    deviceId: "home",
                    deviceName: "Home",
                    state: state,
                    online: true,
                  )
                : null,
          ),
        ],
      );
      addTearDown(container.dispose);
      final provider = chatDataProvider(state.id);

      // Listened, not read: disposing this provider unfollows the chat.
      container.listen(provider, (_, _) {});
      await waitForSync(() => container.read(provider).view.chat != null);
      expect(container.read(provider).view.chat!.messages, hasLength(2));
      expect(container.read(provider).view.status, isNull);

      await links.$1.close();
      await links.$2.close();
      await waitForSync(() => container.read(provider).view.status != null);
      expect(container.read(provider).view.status, contains("offline"));
      // The snapshot is what stays readable.
      expect(container.read(provider).view.chat!.messages, hasLength(2));
    },
  );

  group("settings", () {
    AppData storeOf(_Device device) => device.data;

    Future<void> setTotalContext(AppData data, int value, DateTime at) =>
        withClock(
          Clock.fixed(at),
          () => data.write(
            SettingsOrigin.here,
            DataNamespaces.settings,
            SettingKeys.totalContext,
            value,
          ),
        );

    int? contextOf(AppData data, SettingsOrigin origin) => SettingsRepo(
      data,
    ).resolve(SettingKeys.totalContext, SettingAddress.app(origin));

    test("the chat log's namespace names the replicator it is routed to", () {
      final replicator = home.hub.replicatorOf(DataNamespaces.chatLog);
      expect(replicator, isA<ChatMirroring>());
      expect(replicator.namespace, DataNamespaces.chatLog);
      // Not a document, so the store holds none of it and a peer may neither
      // offer nor write it.
      expect(DataNamespaces.documents, isNot(contains(replicator.namespace)));
      expect(DataNamespaces.named(DataNamespaces.chatLog.name), isNull);
      // A document travels as stamped keys, so no wire of its own is bound.
      expect(
        () => home.hub.replicatorOf(DataNamespaces.settings),
        throwsStateError,
      );
    });

    test("a replicator cannot be bound to a namespace the store files", () {
      expect(
        () => NamespaceReplicators([_DocumentReplicator()]),
        throwsArgumentError,
      );
    });

    test("two devices converge on the later total context", () async {
      final homeData = storeOf(home);
      final awayData = storeOf(away);
      await setTotalContext(homeData, 1000000, DateTime.utc(2026, 1, 1));
      // Anything but the default, which a root document does not hold.
      await setTotalContext(awayData, 500000, DateTime.utc(2026, 1, 2));

      final links = loopbackPair();
      await pair(links.$1, links.$2);
      await waitForSync(
        () => home.hub.settingsSync.undecided.value.contains(away.identity.id),
      );
      await home.hub.settingsSync.choose(away.identity.id, home.identity.id);
      await waitForSync(
        () =>
            contextOf(homeData, SettingsOrigin.here) == 500000 &&
            contextOf(awayData, SettingsOrigin.here) == 500000,
      );
      // The copy away keeps of the home device's settings says what home
      // holds, not what away does.
      expect(
        contextOf(awayData, SettingsOrigin.device(home.identity.id)),
        500000,
      );
    });

    test("on the same instant the chosen device's value wins", () async {
      final homeData = storeOf(home);
      final awayData = storeOf(away);
      final at = DateTime.utc(2026, 1, 3);
      await setTotalContext(homeData, 1000000, at);
      await setTotalContext(awayData, 500000, at);

      final links = loopbackPair();
      await pair(links.$1, links.$2);
      await waitForSync(
        () => home.hub.settingsSync.undecided.value.contains(away.identity.id),
      );
      await home.hub.settingsSync.choose(away.identity.id, home.identity.id);
      await waitForSync(
        () =>
            contextOf(homeData, SettingsOrigin.here) == 1000000 &&
            contextOf(awayData, SettingsOrigin.here) == 1000000,
      );
    });

    test("two devices editing different profile fields keep both", () async {
      // The real driver, over the device's own store, as the app binds it.
      TestApp withDriver(_Device device) {
        final app = TestApp.create(
          hub: device.hub,
          config: device.config,
          overrides: [appDataProvider.overrideWithValue(device.data)],
        );
        addTearDown(app.dispose);
        app.container.read(settingsSyncDriverProvider);
        return app;
      }

      final homeApp = withDriver(home);
      final awayApp = withDriver(away);
      Future<void> putProfile(TestApp app, Profile profile) => app.container
          .read(appSettingsProvider.notifier)
          .put(SettingKeys.profile, profile);
      Profile? profileOf(TestApp app) =>
          app.container.read(appSettingsProvider).profile;

      const agreed = Profile(name: "Old name", profession: "Old trade");
      await putProfile(homeApp, agreed);
      // Not what home has, so both reaching [agreed] is an exchange that has
      // landed rather than what each device already held.
      await putProfile(
        awayApp,
        const Profile(name: "Old name", profession: "Old work"),
      );

      final links = loopbackPair();
      await pair(links.$1, links.$2);
      await waitForSync(
        () => home.hub.settingsSync.undecided.value.contains(away.identity.id),
      );
      await home.hub.settingsSync.choose(away.identity.id, home.identity.id);
      // Both hold what the pair last agreed on the profile before either edit.
      await waitForSync(() => profileOf(awayApp) == agreed);
      await links.$1.close();
      await links.$2.close();
      await waitForSync(
        () =>
            away.hub.peers.value[home.identity.id]?.status ==
            PeerStatus.offline,
      );

      // One edits the name, the other the profession, neither having heard
      // of the other's edit.
      await putProfile(
        homeApp,
        const Profile(name: "Ann", profession: "Old trade"),
      );
      await putProfile(
        awayApp,
        const Profile(name: "Old name", profession: "PhD student"),
      );
      await redial();
      const both = Profile(name: "Ann", profession: "PhD student");
      await waitForSync(
        () => profileOf(homeApp) == both && profileOf(awayApp) == both,
      );
      expect(profileOf(homeApp), both);
      expect(profileOf(awayApp), both);
    });

    test("a setting changed from a paired device lands on its owner", () async {
      final links = loopbackPair();
      await pair(links.$1, links.$2);
      await waitForSync(
        () => away.hub.settingsSync.undecided.value.contains(home.identity.id),
      );
      await home.hub.settingsSync.choose(away.identity.id, home.identity.id);
      final homeId = home.identity.id;

      // As the home device's settings page does from away: Total Context to 1M.
      final refused = await SettingsRepo(away.data).putAll({
        SettingKeys.totalContext: 1000000,
      }, SettingAddress.app(SettingsOrigin.device(homeId)));
      expect(refused, isNull);
      expect(contextOf(home.data, SettingsOrigin.here), 1000000);
      // The file the home device keeps its settings in holds it too.
      final written = home.config.fs
          .file(home.config.settingsFile)
          .readAsStringSync();
      expect(jsonDecode(written)["totalContext"], 1000000);
      await waitForSync(
        () => contextOf(away.data, SettingsOrigin.device(homeId)) == 1000000,
      );
    });

    test(
      "a chat on the owner runs at the Total Context set from the other device",
      () async {
        final links = loopbackPair();
        await pair(links.$1, links.$2);
        await waitForSync(
          () =>
              away.hub.settingsSync.undecided.value.contains(home.identity.id),
        );
        await home.hub.settingsSync.choose(away.identity.id, home.identity.id);
        final state = _seedChat(home);
        await home.repo.saveMeta(
          state.id,
          ChatMeta(model: "m", provider: "test"),
        );
        home.backend.windowHolder["m"] = 2000000;
        expect(
          await home.repo.contextWindowOf(state.id),
          SettingKeys.defaultTotalContext,
        );

        await SettingsRepo(away.data).putAll({
          SettingKeys.totalContext: 1000000,
        }, SettingAddress.app(SettingsOrigin.device(home.identity.id)));

        expect(await home.repo.contextWindowOf(state.id), 1000000);
      },
    );

    test(
      "its own settings are read from a paired device, not written to it",
      () async {
        final links = loopbackPair();
        await pair(links.$1, links.$2);
        await waitForSync(
          () =>
              away.hub.settingsSync.undecided.value.contains(home.identity.id),
        );
        final homeId = home.identity.id;
        final repo = SettingsRepo(away.data);

        // approveMode is thisDevice and deviceName never leaves its device: both
        // are the home device's own, and neither is sent.
        final approve = await repo.write(
          SettingKeys.approveMode,
          ApproveMode.ask,
          SettingAddress.app(SettingsOrigin.device(homeId)),
        );
        expect(approve.refused, contains("approveMode is $homeId's own"));
        final name = await repo.write(
          SettingKeys.deviceName,
          "Renamed from away",
          SettingAddress.app(SettingsOrigin.device(homeId)),
        );
        expect(name.refused, contains("deviceName is $homeId's own"));
        final own = home.data.document(
          SettingsOrigin.here,
          DataNamespaces.settings,
        );
        expect(own.read(SettingKeys.approveMode), isNull);
        expect(own.read(SettingKeys.deviceName), isNull);
      },
    );

    test("a chat setting changed at home reaches the mirror", () async {
      final state = await mirrored();

      await home.repo.saveMeta(state.id, ChatMeta(model: "m"));
      await waitForSync(
        () async => (await away.repo.loadMeta(state.id)).model == "m",
      );
    });

    test(
      "a chat setting its home device owns is refused from the mirror",
      () async {
        final state = await mirrored();

        await expectLater(
          away.repo.saveMeta(state.id, ChatMeta(approveMode: ApproveMode.ask)),
          throwsA(
            isA<RemoteWriteFailed>().having(
              (e) => e.reason,
              "reason",
              contains("approveMode is ${home.identity.id}'s own"),
            ),
          ),
        );
        expect((await home.repo.loadMeta(state.id)).approveMode, isNull);

        // The shared keys of the same document still go.
        await away.repo.saveMeta(state.id, ChatMeta(model: "m"));
        expect((await home.repo.loadMeta(state.id)).model, "m");
        await waitForSync(
          () async => (await away.repo.loadMeta(state.id)).model == "m",
        );
      },
    );

    test(
      "the window the home resolved travels with the chat's settings",
      () async {
        final state = await mirrored();
        home.backend.windowHolder["m"] = 123000;

        await home.repo.saveMeta(
          state.id,
          ChatMeta(model: "m", provider: "test"),
        );

        await waitForSync(
          () async => await away.repo.contextWindowOf(state.id) == 123000,
        );
      },
    );

    test(
      "a mirrored chat's page reads its home device's Total Context",
      () async {
        final homeId = home.identity.id;
        await setTotalContext(home.data, 1000000, DateTime.utc(2026, 1, 1));
        final state = await mirrored();
        await waitForSync(
          () =>
              home.hub.settingsSync.undecided.value.contains(away.identity.id),
        );
        await home.hub.settingsSync.choose(away.identity.id, homeId);

        final repo = SettingsRepo(away.data);
        // What the chat's settings page resolves for the chat at its home:
        // the home device's Total Context, not a fallback.
        final origin = SettingsOrigin.device(homeId);
        await waitForSync(
          () =>
              repo.resolve(
                SettingKeys.totalContext,
                SettingAddress.chat(origin, state.id),
              ) ==
              1000000,
        );
        expect(
          repo.resolve(
            SettingKeys.totalContext,
            SettingAddress.project(origin),
          ),
          1000000,
        );
      },
    );

    test(
      "unpairing forgets the replica of a paired device's settings",
      () async {
        final homeId = home.identity.id;
        final origin = SettingsOrigin.device(homeId);
        await setTotalContext(home.data, 1000000, DateTime.utc(2026, 1, 1));
        final state = await mirrored();
        await waitForSync(
          () =>
              home.hub.settingsSync.undecided.value.contains(away.identity.id),
        );
        await home.hub.settingsSync.choose(away.identity.id, homeId);
        await waitForSync(() => contextOf(away.data, origin) == 1000000);
        await waitForSync(
          () => away.data.has(origin, DataNamespaces.chatMeta, chat: state.id),
        );

        await away.hub.revoke(homeId);

        expect(away.data.has(origin, DataNamespaces.settings), isFalse);
        expect(
          away.data.has(origin, DataNamespaces.chatMeta, chat: state.id),
          isFalse,
        );
        expect(
          away.config.fs
              .directory("${away.config.syncDir}/$homeId")
              .existsSync(),
          isFalse,
        );
        expect(contextOf(away.data, origin), SettingKeys.defaultTotalContext);
      },
    );

    test("a chat deleted at home takes its settings replica with it", () async {
      final origin = SettingsOrigin.device(home.identity.id);
      final state = await mirrored();
      await home.repo.saveMeta(state.id, ChatMeta(model: "m"));
      await waitForSync(
        () => away.data.has(origin, DataNamespaces.chatMeta, chat: state.id),
      );

      await home.repo.deleteChat(state.id);

      await waitForSync(() => away.hub.mirror(state.id) == null);
      await waitForSync(
        () => !away.data.has(origin, DataNamespaces.chatMeta, chat: state.id),
      );
    });

    test(
      "a chat moved to another project carries its settings replica there",
      () async {
        await home.repo.createProject("work");
        final origin = SettingsOrigin.device(home.identity.id);
        final state = await mirrored();
        await home.repo.saveMeta(state.id, ChatMeta(model: "m"));
        await waitForSync(
          () => away.data.has(origin, DataNamespaces.chatMeta, chat: state.id),
        );

        await home.repo.moveChat(state.id, "work");

        await waitForSync(
          () => away.hub.mirror(state.id)?.state.project == "work",
        );
        // Its settings were filed under the project it left.
        await waitForSync(
          () => !away.data.has(
            origin,
            DataNamespaces.chatMeta,
            project: null,
            chat: state.id,
          ),
        );
        await home.repo.saveMeta(state.id, ChatMeta(model: "m"));
        await waitForSync(
          () =>
              SettingsRepo(
                away.data,
              ).chatAt(origin, project: "work", chat: state.id).model ==
              "m",
        );
      },
    );

    /// The chat its mirror holds in the default project moves to `work` in
    /// the message [message] builds, and the settings replica filed under the
    /// project it left goes with it.
    ///
    /// What the mirror holds came from the open it asked for; the home is
    /// left alone after it, so nothing it shares names the old project behind
    /// the move.
    Future<void> movedBy(SyncMessage Function(ChatState moved) message) async {
      await home.repo.createProject("work");
      final origin = SettingsOrigin.device(home.identity.id);
      final state = await mirrored();
      await waitForSync(
        () => away.data.has(origin, DataNamespaces.chatMeta, chat: state.id),
      );
      await waitForSync(() => away.hub.mirror(state.id)?.isLoading == false);

      await home.hub.sendToForTest(
        away.identity.id,
        message(state.copyWith(project: "work")),
      );

      await waitForSync(
        () => away.hub.mirror(state.id)?.state.project == "work",
      );
      await waitForSync(
        () => !away.data.has(origin, DataNamespaces.chatMeta, chat: state.id),
      );
      expect(
        away.data.has(
          origin,
          DataNamespaces.chatMeta,
          project: "work",
          chat: state.id,
        ),
        isFalse,
      );
    }

    test(
      "a move a snapshot carries leaves the old project's settings behind",
      () => movedBy(
        (moved) => SyncMessage.chatSnapshot(
          chatId: moved.id,
          state: moved,
          fromLine: 0,
          totalLines: 2,
        ),
      ),
    );

    test(
      "a move a state diff carries leaves the old project's settings behind",
      () => movedBy(
        (moved) => SyncMessage.stateDiff(chatId: moved.id, state: moved),
      ),
    );

    test(
      "a move a copy index carries leaves the old project's settings behind",
      () => movedBy(
        (moved) => SyncMessage.copyIndex(requestId: "copy-1", state: moved),
      ),
    );

    test("a chat's settings sent for another project are refused", () async {
      await home.repo.createProject("work");
      await home.repo.createProject("other");
      final state = await mirrored();
      await home.repo.moveChat(state.id, "work");
      await waitForSync(
        () => away.hub.mirror(state.id)?.state.project == "work",
      );

      final refused = await SettingsRepo(away.data).writeAll(
        ChatMeta(model: "m").doc,
        SettingAddress.chat(
          SettingsOrigin.device(home.identity.id),
          state.id,
          project: "other",
        ),
      );

      expect(refused, contains("${state.id} is not in other here"));
      expect((await home.repo.loadMeta(state.id)).model, isNull);
    });
  });
}

// ------------------------------------------------------------------ harness

/// The home device's end of a teleported turn, with no controller under it.
/// What the real one does with these is `RemoteTurnDriver`'s; what is checked
/// here is that they arrive at all, and only from the holder.
class _Turns implements RemoteTurns {
  _Turns(this.repo, this.config);

  /// The writes are the repository's, run for real so they land and answer.
  final ChatRepository repo;
  final AppConfig config;
  final attached = <List<Attachment>>[];
  final libraries = <String?, PromptLibrary>{};
  final edits = <(String, String, String, Object?)>[];
  final prompts = <(String, String)>[];
  final resumed = <String>[];
  final aborted = <String>[];
  final stoppedCalls = <(String, String)>[];
  final backgroundedCalls = <(String, String)>[];
  final steeredNow = <(String, String)>[];
  final approved = <(String, String, bool)>[];
  final answered = <(String, String, List<String?>)>[];
  final mcpSetups = <(String, String, Map<String, String>, String?)>[];

  /// What [setUpMcp] answers: null for a server the chat does not have.
  bool? mcpSignIn = false;

  @override
  void prompt(
    String chatId,
    String text, {
    List<Attachment> attachments = const [],
    bool queue = false,
  }) {
    prompts.add((chatId, text));
    attached.add(attachments);
  }

  @override
  void resume(String chatId) => resumed.add(chatId);

  @override
  void abort(String chatId) => aborted.add(chatId);

  @override
  void stopCall(String chatId, String callId) =>
      stoppedCalls.add((chatId, callId));

  @override
  void backgroundCall(String chatId, String callId) =>
      backgroundedCalls.add((chatId, callId));

  @override
  void steerNow(String chatId, String messageId) =>
      steeredNow.add((chatId, messageId));

  @override
  void approve(String chatId, String approvalId, bool allow) =>
      approved.add((chatId, approvalId, allow));

  @override
  void answer(String chatId, String requestId, List<String?> answers) =>
      answered.add((chatId, requestId, answers));

  @override
  void editResend(String chatId, String messageId, String text) =>
      edits.add(("edit", chatId, messageId, text));

  @override
  void regenerate(String chatId, String messageId) =>
      edits.add(("regenerate", chatId, messageId, null));

  @override
  void react(String chatId, String messageId, String emoji) =>
      edits.add(("react", chatId, messageId, emoji));

  @override
  void setCardState(
    String chatId,
    String callId,
    Map<String, dynamic>? state,
  ) => edits.add(("cardState", chatId, callId, state));

  @override
  Future<bool?> setUpMcp(
    String chatId,
    String server, {
    Map<String, String> values = const {},
    String? tokens,
  }) async {
    mcpSetups.add((chatId, server, {...values}, tokens));
    return mcpSignIn;
  }

  @override
  void stepThread(String chatId, String messageId, int step) =>
      edits.add(("step", chatId, messageId, step));

  @override
  void deleteThread(String chatId, String messageId) =>
      edits.add(("delete", chatId, messageId, null));

  /// Runs at the start of [retitle], so a test can change the chat between
  /// the write arriving and the home device applying it.
  Future<void> Function()? beforeRetitle;

  @override
  Future<void> saveState(
    String chatId,
    ChatState state, {
    required bool reanchor,
  }) => repo.saveState(state, reanchor: reanchor);

  @override
  Future<void> retitle(String chatId, String title) async {
    await beforeRetitle?.call();
    await repo.retitle(chatId, title);
  }

  @override
  Future<void> delete(String chatId) => repo.deleteChat(chatId);

  /// Set once the hub exists, so a write is published the way the real
  /// one's listener does.
  SyncHub? hub;

  @override
  AppSettings appSettings = AppSettings();

  @override
  bool sandboxed = false;

  ProjectSettings _projectSettings(String? project) =>
      repo.projectSettings(project);

  @override
  Future<void> writeProject(String? project, ProjectSettings settings) async {
    await repo.saveProjectSettings(project, settings);
    hub?.publishProject(project);
  }

  @override
  bool isBusy(String chatId) => false;

  @override
  Future<void> idle(String chatId) async {}

  @override
  Future<void> reload(String chatId) async {}

  @override
  Future<String> startChat(String? project, {ChatMeta? meta}) async =>
      (await repo.createChat(project: project, meta: meta)).state.id;

  @override
  Future<void> createProject(String name) => repo.createProject(name);

  @override
  Future<void> deleteProject(String name) => repo.deleteProject(name);

  @override
  PromptLibrary library(String? project) =>
      libraries[project] ?? PromptLibrary.empty;

  @override
  Memories memories(String? project) {
    // The same store the real project resolves.
    final owner = memoryOwner(project, _projectSettings(project).memory);
    return MemoryStore(
      const LocalFileSystem(),
      config.memoryDir(project: owner),
    );
  }
}

class _Device {
  _Device(
    this.identity,
    this.hub,
    this.registry,
    this.store,
    this.repo,
    this.config,
    this.backend,
    this.data,
  );

  static Future<_Device> create(
    String dir, {
    ChatStore? store,
    CloudBoard? cloudBoard,
    PeerLinkFactory? createLink,
    bool attached = true,
  }) async {
    final config = await AppConfig.load(const LocalFileSystem(), dir);
    final registry = FakeDeviceRegistry();
    final chats = store ?? FakeChatStore();
    final backend = FakeBackend();
    final hub = await testSyncHub(
      devices: registry,
      cloudBoard: cloudBoard,
      createLink: createLink,
    );
    final data = AppData(config, deviceId: hub.identity.id, remoteWriter: hub);
    hub.data = data;
    final repo = ChatRepository(
      chats,
      backend,
      data,
      appSettings: (origin) => SettingsRepo(data).appAt(origin),
    );
    if (attached) hub.attach(repo);
    return _Device(
      hub.identity,
      hub,
      registry,
      chats,
      repo,
      config,
      backend,
      data,
    );
  }

  final FakeBackend backend;
  final SyncIdentity identity;
  final SyncHub hub;
  final DeviceRegistry registry;
  final ChatStore store;
  final ChatRepository repo;
  final AppConfig config;
  final AppData data;
}

/// A store whose next look at a chat, or listing of them, can be held up.
class _HoldableStore extends FakeChatStore with HeldStateReads {
  Completer<void>? _heldList;

  /// Holds the next listing after reading it, so it answers with the chats
  /// there were before.
  void Function() holdNextList() {
    final held = _heldList = Completer();
    void release() {
      if (!held.isCompleted) held.complete();
    }

    addTearDown(release);
    return release;
  }

  Completer<void>? _heldRecords;

  /// Told the moment a held read of a log begins, so a test can act while it
  /// waits.
  void Function()? onRecordsHeld;

  /// Holds the next read of a chat's log until what this returns is called.
  void Function() holdNextRecords() {
    final held = _heldRecords = Completer();
    void release() {
      if (!held.isCompleted) held.complete();
    }

    addTearDown(release);
    return release;
  }

  @override
  Future<List<ChatRecord>> readRecords(String chatId) async {
    final held = _heldRecords;
    _heldRecords = null;
    if (held != null) onRecordsHeld?.call();
    await held?.future;
    return super.readRecords(chatId);
  }

  /// Listings being read now, and the most there were at once.
  int reading = 0;
  int mostReadAtOnce = 0;

  @override
  Future<List<ChatState>> list() async {
    final held = _heldList;
    _heldList = null;
    mostReadAtOnce = max(mostReadAtOnce, ++reading);
    try {
      final chats = await super.list();
      await held?.future;
      return chats;
    } finally {
      reading--;
    }
  }
}

/// A replicator naming a document namespace, which the table must refuse.
class _DocumentReplicator implements NamespaceReplicator {
  @override
  DataNamespace get namespace => DataNamespaces.settings;

  @override
  Future<void> handle(LivePeer peer, SyncMessage message) async {}
}

ChatState _seedChat(_Device device) {
  final now = DateTime.now();
  final state = ChatState(
    id: "chat-1",
    title: "Home chat",
    createdAt: now,
    updatedAt: now,
  );
  device.store.saveState(state);
  device.store.append(state.id, [
    ChatRecord.message(id: "m1", role: MessageRole.user, createdAt: now),
    ChatRecord.message(id: "r1", role: MessageRole.assistant, createdAt: now),
  ]);
  return state;
}

/// [waitFor] with more headroom: a real handshake's elliptic curve work takes
/// time.
Future<void> waitForSync(FutureOr<bool> Function() done) =>
    waitFor(done, limit: const Duration(seconds: 10));
