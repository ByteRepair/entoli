import "package:entoli_app/app/pull_request_watch.dart";
import "package:entoli_app/data/pull_requests/pull_request_finder.dart";
import "package:entoli_core/model/models.dart";
import "package:flutter_test/flutter_test.dart";

import "../harness.dart";

const _open = PullRequest(
  url: "https://github.com/me/app/pull/1",
  number: 1,
  title: "One",
  state: PullRequestState.open,
);
final _merged = _open.copyWith(state: PullRequestState.merged);

void main() {
  late TestApp app;
  late _Finder finder;
  late PullRequestWatch watch;
  late int changes;

  setUp(() {
    app = TestApp.create();
    finder = _Finder();
    changes = 0;
    watch = PullRequestWatch(
      app.repo,
      finder,
      app.backend.runningTurns,
      onChanged: () => changes++,
    );
  });
  tearDown(() {
    watch.dispose();
    app.dispose();
  });

  Future<String> newChat() async => (await app.repo.createChat()).state.id;

  Future<List<PullRequest>> saved(String id) async =>
      (await app.repo.loadState(id))!.pullRequests;

  test("a chat's are looked up as its turn ends", () async {
    final id = await newChat();

    app.backend.runningTurns.value = {id};
    expect(finder.asked, isEmpty);
    app.backend.runningTurns.value = const {};
    await watch.refresh(id);

    expect(await saved(id), [_open]);
    expect(changes, 1);
  });

  test("only a chat with an open one is asked about again", () async {
    final open = await newChat();
    final merged = await newChat();
    await watch.refresh(open);
    finder.found = [_merged];
    await watch.refresh(merged);
    finder.asked.clear();

    await watch.refreshOpen();

    expect(finder.asked, [open]);
    expect(await saved(open), [_merged]);
  });
}

class _Finder implements PullRequestFinder {
  List<PullRequest> found = const [_open];

  /// The chats asked about.
  final asked = <String>[];

  @override
  Future<List<PullRequest>> find(ChatState chat) async {
    asked.add(chat.id);
    return found;
  }
}
