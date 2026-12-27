import "package:entoli_app/app/chat/chat_model.dart";
import "package:entoli_app/app/chat/chat_source.dart";
import "package:entoli_app/app/devices/device.dart" show Access;
import "package:entoli_core/model/room/room_state.dart";
import "package:flutter/foundation.dart";
import "package:flutter_test/flutter_test.dart";

class _FakeSource implements ChatSource {
  _FakeSource(this._state);

  ChatViewState _state;
  final _changes = ChangeNotifier();
  var attached = 0;
  var detached = 0;

  @override
  ChatViewState get state => _state;

  @override
  Listenable get changes => _changes;

  @override
  void attach() => attached++;

  @override
  void detach() => detached++;

  void push(ChatViewState next) {
    _state = next;
    _changes.notifyListeners();
  }

  void close() => _changes.dispose();
}

class _FakeFacts implements ChatFactsSource {
  _FakeFacts(this._facts);

  ChatFacts _facts;
  final _changes = ChangeNotifier();
  var attached = 0;
  var detached = 0;

  @override
  ChatFacts get facts => _facts;

  @override
  Listenable get changes => _changes;

  @override
  void attach() => attached++;

  @override
  void detach() => detached++;

  void push(ChatFacts next) {
    _facts = next;
    _changes.notifyListeners();
  }

  void close() => _changes.dispose();
}

void main() {
  final desktop = const ChatFacts(
    runsOn: "desk",
    homeName: "Desktop",
    online: true,
    kept: true,
  );

  test("combines the conversation with the facts of where it lives", () {
    final source = _FakeSource(ChatViewState(status: "one"));
    final facts = _FakeFacts(desktop);
    final model = ChatModel(source: source, facts: facts);
    addTearDown(() {
      model.dispose();
      source.close();
      facts.close();
    });

    expect(source.attached, 1);
    expect(facts.attached, 1);
    expect(model.state.view.status, "one");
    expect(model.state.facts, desktop);
  });

  test("a source change notifies with the new view, facts kept", () {
    final source = _FakeSource(ChatViewState(status: "one"));
    final facts = _FakeFacts(desktop);
    final model = ChatModel(source: source, facts: facts);
    addTearDown(() {
      model.dispose();
      source.close();
      facts.close();
    });
    var notified = 0;
    model.addListener(() => notified++);

    source.push(ChatViewState(status: "two"));
    expect(notified, 1);
    expect(model.view.status, "two");
    expect(model.facts, desktop);
  });

  test("a facts change notifies with the new facts, view kept", () {
    final source = _FakeSource(ChatViewState(status: "one"));
    final facts = _FakeFacts(desktop);
    final model = ChatModel(source: source, facts: facts);
    addTearDown(() {
      model.dispose();
      source.close();
      facts.close();
    });
    var notified = 0;
    model.addListener(() => notified++);

    facts.push(const ChatFacts.here());
    expect(notified, 1);
    expect(model.view.status, "one");
    expect(model.facts, const ChatFacts.here());
  });

  test("two models share nothing", () {
    final a = _FakeSource(ChatViewState(status: "a"));
    final af = _FakeFacts(const ChatFacts.here());
    final b = _FakeSource(ChatViewState(status: "b"));
    final bf = _FakeFacts(desktop);
    final first = ChatModel(source: a, facts: af);
    final second = ChatModel(source: b, facts: bf);
    addTearDown(() {
      first.dispose();
      second.dispose();
      a.close();
      af.close();
      b.close();
      bf.close();
    });

    a.push(ChatViewState(status: "a2"));
    expect(first.view.status, "a2");
    expect(second.view.status, "b");
    expect(second.facts, desktop);
  });

  test("disposing detaches both sources and stops listening", () {
    final source = _FakeSource(ChatViewState(status: "one"));
    final facts = _FakeFacts(desktop);
    final model = ChatModel(source: source, facts: facts);
    addTearDown(() {
      source.close();
      facts.close();
    });
    var notified = 0;
    model.addListener(() => notified++);

    model.dispose();
    expect(source.detached, 1);
    expect(facts.detached, 1);
    source.push(ChatViewState(status: "two"));
    facts.push(const ChatFacts.here());
    expect(notified, 0);
  });

  group("facts", () {
    test("a local chat runs here and is written here", () {
      const facts = ChatFacts.here();
      expect(facts.runsHere, isTrue);
      expect(facts.livesHere, isTrue);
      expect(facts.access, Access.full);
    });

    test("a mirrored chat is read-only while its device is away", () {
      const online = ChatFacts(
        runsOn: "desk",
        homeName: "Desktop",
        online: true,
      );
      const away = ChatFacts(runsOn: "desk", homeName: "Desktop");
      expect(online.runsHere, isFalse);
      expect(online.livesHere, isFalse);
      expect(online.access, Access.full);
      expect(away.access, Access.readOnly);
    });

    test("a kept copy is written here even while the device is away", () {
      const copy = ChatFacts(homeName: "Desktop", kept: true, copied: true);
      expect(copy.runsHere, isTrue);
      expect(copy.livesHere, isFalse);
      expect(copy.access, Access.full);
    });
  });
}
