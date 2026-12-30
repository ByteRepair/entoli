import "dart:async";

import "package:entoli_app/app/project_groups.dart";
import "package:entoli_app/app/sidebar/sidebar_chat.dart";
import "package:entoli_app/app/sidebar/sidebar_data.dart";
import "package:entoli_app/app/sidebar/sidebar_sources.dart";
import "package:entoli_app/data/sync/paired_chats.dart";
import "package:entoli_core/model/agent_backend.dart" show ChatActivity;
import "package:entoli_core/model/chat_meta.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";

class _FakeLocal implements LocalChatsSource {
  _FakeLocal(this.chats);

  List<ChatState> chats;
  final events = StreamController<RepoEvent>.broadcast();
  Completer<void>? loading;
  Object? error;

  @override
  Future<List<ChatState>> list() async {
    if (loading != null) await loading!.future;
    if (error != null) throw error!;
    return List.of(chats);
  }

  @override
  Stream<RepoEvent> get changes => events.stream;

  void send(RepoEvent event) => events.add(event);
}

class _FakePaired extends ChangeNotifier implements PairedChatsSource {
  List<RemoteChatEntry> _value = const [];

  @override
  List<RemoteChatEntry> get value => _value;

  void set(List<RemoteChatEntry> next) {
    _value = next;
    notifyListeners();
  }
}

/// A set of chat ids the sidebar listens to: its busy chats, or its browser's
/// open tabs.
class _FakeSet extends ChangeNotifier implements ValueListenable<Set<String>> {
  Set<String> _value = const {};

  @override
  Set<String> get value => _value;

  void set(Set<String> next) {
    _value = next;
    notifyListeners();
  }
}

class _FakeActivity extends ChangeNotifier implements ActivityChatsSource {
  Map<String, ChatActivity> _value = const {};

  @override
  Map<String, ChatActivity> get value => _value;

  void set(Map<String, ChatActivity> next) {
    _value = next;
    notifyListeners();
  }
}

void main() {
  ChatState state(
    String id, {
    String? project,
    DateTime? expires,
    bool pinned = false,
  }) => ChatState(
    id: id,
    title: id,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    project: project,
    pinned: pinned,
    tempTtlExpiresAt: expires,
  );

  RemoteChatEntry remote(
    ChatState state, {
    bool online = true,
    bool running = false,
    bool kept = false,
    bool local = false,
  }) => RemoteChatEntry(
    chatId: state.id,
    deviceId: "phone",
    deviceName: "Phone",
    state: state,
    online: online,
    running: running,
    kept: kept,
    local: local,
  );

  ({
    _FakeLocal local,
    _FakePaired paired,
    _FakeSet busy,
    _FakeSet browser,
    _FakeActivity activity,
    SidebarData data,
  })
  build([List<ChatState> chats = const []]) {
    final local = _FakeLocal(List.of(chats));
    final paired = _FakePaired();
    final busy = _FakeSet();
    final browser = _FakeSet();
    final activity = _FakeActivity();
    final data = SidebarData(
      local: local,
      remotes: paired,
      busy: busy,
      browser: browser,
      activity: activity,
    );
    addTearDown(data.dispose);
    addTearDown(local.events.close);
    return (
      local: local,
      paired: paired,
      busy: busy,
      browser: browser,
      activity: activity,
      data: data,
    );
  }

  List<String> visibleIds(SidebarData data) => [
    for (final chat in data.visible()) chat.state.id,
  ];

  group("local chats", () {
    test("the list is read once and shown", () async {
      final t = build([state("a"), state("b")]);
      expect(t.data.ready, isFalse);
      await pumpEventQueue();
      expect(t.data.ready, isTrue);
      expect(t.data.error, isNull);
      expect(visibleIds(t.data), unorderedEquals(["a", "b"]));
    });

    test(
      "an event during the first read is kept and applied after it",
      () async {
        final local = _FakeLocal([state("a")])..loading = Completer<void>();
        final paired = _FakePaired();
        final busy = _FakeSet();
        final data = SidebarData(
          local: local,
          remotes: paired,
          busy: busy,
          browser: _FakeSet(),
          activity: _FakeActivity(),
        );
        addTearDown(data.dispose);
        addTearDown(local.events.close);

        local.send(StateChanged(state("b")));
        local.send(const Deleted("a"));
        await pumpEventQueue();
        expect(visibleIds(data), isNot(contains("a")));
        expect(visibleIds(data), isNot(contains("b")));

        local.loading!.complete();
        await pumpEventQueue();
        expect(visibleIds(data), ["b"]);
      },
    );

    test("StateChanged replaces the item and notifies", () async {
      final t = build([state("a")]);
      await pumpEventQueue();
      var notified = 0;
      t.data.addListener(() => notified++);

      t.local.send(StateChanged(state("a").copyWith(title: "renamed")));
      await pumpEventQueue();
      expect(notified, 1);
      expect(t.data.visible().single.state.title, "renamed");
    });

    test("Moved changes the project it belongs to", () async {
      final t = build([state("a", project: "work")]);
      await pumpEventQueue();
      final work = const ProjectGroup("work", here: true);
      final other = const ProjectGroup("other", here: true);
      expect(t.data.project(work).chats.map((c) => c.state.id), ["a"]);
      expect(t.data.project(other).chats, isEmpty);

      t.local.send(const Moved("a", "other"));
      await pumpEventQueue();
      expect(t.data.project(work).chats, isEmpty);
      expect(t.data.project(other).chats.map((c) => c.state.id), ["a"]);
    });

    test(
      "Deleted removes it and ProjectsChanged takes its project's",
      () async {
        final t = build([
          state("a", project: "work"),
          state("b", project: "work"),
          state("c", project: "home"),
        ]);
        await pumpEventQueue();

        t.local.send(const Deleted("c"));
        await pumpEventQueue();
        expect(visibleIds(t.data), unorderedEquals(["a", "b"]));

        t.local.send(const ProjectsChanged(deleted: ["a", "b"]));
        await pumpEventQueue();
        expect(t.data.visible(), isEmpty);
      },
    );

    test("Appended and MetaChanged are not the sidebar's business", () async {
      final t = build([state("a")]);
      await pumpEventQueue();
      var notified = 0;
      t.data.addListener(() => notified++);

      t.local.send(const Appended("a", []));
      t.local.send(MetaChanged("a", ChatMeta()));
      await pumpEventQueue();
      expect(notified, 0);
    });

    test("a failed read is kept until a later event reads again", () async {
      final local = _FakeLocal([state("a")])..error = Exception("disk");
      final paired = _FakePaired();
      final busy = _FakeSet();
      final data = SidebarData(
        local: local,
        remotes: paired,
        busy: busy,
        browser: _FakeSet(),
        activity: _FakeActivity(),
      );
      addTearDown(data.dispose);
      addTearDown(local.events.close);

      await pumpEventQueue();
      expect(data.error, isNotNull);
      expect(data.ready, isTrue);
      expect(data.visible(), isEmpty);

      local.error = null;
      local.send(StateChanged(state("a")));
      await pumpEventQueue();
      expect(data.error, isNull);
      expect(visibleIds(data), ["a"]);
    });
  });

  group("paired chats", () {
    test("a mirrored chat appears and goes with the device's list", () async {
      final t = build();
      await pumpEventQueue();

      t.paired.set([remote(state("m"), running: true)]);
      await pumpEventQueue();
      final chat = t.data.visible().single;
      expect(chat.origin, SidebarOrigin.mirrored);
      expect(chat.deviceId, "phone");
      expect(chat.meta.running, isTrue);
      expect(chat.meta.remote, isTrue);
      expect(chat.meta.mutable, isTrue);
      expect(chat.meta.offline, isFalse);

      t.paired.set(const []);
      await pumpEventQueue();
      expect(t.data.visible(), isEmpty);
    });

    test(
      "a mirrored chat whose device is away is hidden unless read",
      () async {
        final t = build();
        await pumpEventQueue();

        t.paired.set([remote(state("m"), online: false, running: true)]);
        await pumpEventQueue();
        expect(t.data.visible(), isEmpty);

        t.data.opened("m");
        expect(visibleIds(t.data), ["m"]);
        final chat = t.data.visible().single;
        expect(chat.meta.running, isFalse);
        expect(chat.meta.offline, isTrue);
        expect(chat.meta.mutable, isFalse);
        expect(chat.meta.openable, isFalse);
      },
    );

    test("a kept copy stays listed and is not called offline", () async {
      final t = build();
      await pumpEventQueue();

      t.paired.set([
        remote(state("c"), online: false, kept: true, local: true),
      ]);
      await pumpEventQueue();
      final chat = t.data.visible().single;
      expect(chat.origin, SidebarOrigin.copy);
      expect(chat.meta.keptOffline, isTrue);
      expect(chat.meta.offline, isFalse);
      expect(chat.meta.mutable, isTrue);
      expect(chat.meta.openable, isTrue);
    });

    test("an expired chat is never listed", () async {
      final t = build([state("old", expires: DateTime(2020)), state("live")]);
      await pumpEventQueue();
      t.paired.set([remote(state("remote-old", expires: DateTime(2020)))]);
      await pumpEventQueue();
      expect(visibleIds(t.data), ["live"]);
    });
  });

  group("busy", () {
    test("busy here marks a local chat running and clears it", () async {
      final t = build([state("a")]);
      await pumpEventQueue();

      t.busy.set({"a"});
      await pumpEventQueue();
      expect(t.data.visible().single.meta.running, isTrue);

      t.busy.set({});
      await pumpEventQueue();
      expect(t.data.visible().single.meta.running, isFalse);
    });

    test("a mirrored chat's running is its home device's", () async {
      final t = build();
      await pumpEventQueue();

      t.paired.set([remote(state("m"), running: false)]);
      t.busy.set({"m"});
      await pumpEventQueue();
      expect(t.data.visible().single.meta.running, isFalse);
    });

    test("activity says what a chat waits on and runs behind it", () async {
      final t = build([state("a")]);
      await pumpEventQueue();

      t.activity.set({"a": const ChatActivity(waiting: true, background: 2)});
      await pumpEventQueue();
      final chat = t.data.visible().single;
      expect(chat.meta.running, isTrue);
      expect(chat.meta.waiting, isTrue);
      expect(chat.meta.background, 2);

      t.activity.set(const {});
      await pumpEventQueue();
      expect(t.data.visible().single.meta.running, isFalse);
    });

    test("a browser tab marks the chat's browser open", () async {
      final t = build([state("a")]);
      await pumpEventQueue();

      t.busy.set({"a"});
      t.browser.set({"a"});
      await pumpEventQueue();
      final chat = t.data.visible().single;
      expect(chat.meta.running, isTrue);
      expect(chat.meta.browser, isTrue);

      t.busy.set({});
      t.browser.set({});
      await pumpEventQueue();
      expect(t.data.visible().single.meta.running, isFalse);
      expect(t.data.visible().single.meta.browser, isFalse);
    });

    test(
      "a chat that finishes off screen is marked done until opened",
      () async {
        final t = build([state("a")]);
        await pumpEventQueue();

        t.busy.set({"a"});
        await pumpEventQueue();
        expect(t.data.visible().single.meta.done, isFalse);

        t.busy.set({});
        await pumpEventQueue();
        expect(t.data.visible().single.meta.done, isTrue);

        t.data.opened("a");
        expect(t.data.visible().single.meta.done, isFalse);
      },
    );
  });

  group("disposal", () {
    test("nothing listens once disposed", () async {
      final local = _FakeLocal([state("a")]);
      final paired = _FakePaired();
      final busy = _FakeSet();
      final browser = _FakeSet();
      final data = SidebarData(
        local: local,
        remotes: paired,
        busy: busy,
        browser: browser,
        activity: _FakeActivity(),
      );
      addTearDown(local.events.close);
      await pumpEventQueue();
      var notified = 0;
      data.addListener(() => notified++);

      data.dispose();
      paired.set([remote(state("m"))]);
      busy.set({"a"});
      browser.set({"a"});
      local.send(StateChanged(state("b")));
      await pumpEventQueue();
      expect(notified, 0);
    });
  });
}
