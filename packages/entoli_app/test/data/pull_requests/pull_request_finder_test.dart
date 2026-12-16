import "dart:convert";
import "dart:io";

import "package:entoli_app/data/pull_requests/pull_request_finder.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project_settings.dart";
import "package:entoli_core/model/shell.dart"
    show ShellResult, UnavailableShell;
import "package:entoli_shell/host_project_folders.dart";
import "package:file/local.dart";
import "package:flutter_test/flutter_test.dart";
import "package:path/path.dart" as p;

import "../../harness.dart";
import "../builtin/builtin_fakes.dart" show FakeShell;

PullRequest _pr(int number, PullRequestState state) => PullRequest(
  url: "https://github.com/me/app/pull/$number",
  number: number,
  title: "PR $number",
  state: state,
  additions: 5,
  deletions: 2,
);

/// Real git worktrees, and a `gh` that knows [onBranch] by the branch it is
/// asked from and [atUrl] by address.
void main() {
  late AppConfig config;
  late String repo;
  late String workspace;
  final onBranch = <String, PullRequest>{};
  final atUrl = <String, PullRequest>{};
  late FakeShell shell;

  String git(String directory, List<String> arguments) {
    final result = Process.runSync("git", ["-C", directory, ...arguments]);
    expect(result.exitCode, 0, reason: "${result.stderr}");
    return "${result.stdout}".trim();
  }

  ShellResult gh(String command) {
    final url = RegExp("https://[^ ']+").stringMatch(command);
    final found = url != null
        ? atUrl[url]
        : onBranch[git(shell.cwds.last, ["branch", "--show-current"])];
    if (found == null) {
      return const ShellResult(returnCode: 1, output: "no pull requests found");
    }
    final state = found.state.name.toUpperCase();
    return ShellResult(
      returnCode: 0,
      output: jsonEncode({...found.toJson(), "state": state}),
    );
  }

  final chat = makeState("c1");
  setUp(() {
    onBranch.clear();
    atUrl.clear();
    config = tempConfig();
    workspace = config.workspaceDir(chat.id);
    repo = p.join(tempDir().path, "repo");
    Directory(repo).createSync();
    git(repo, ["init", "-q"]);
    git(repo, [
      ...["-c", "user.name=t", "-c", "user.email=t@t"],
      ...["commit", "-q", "--allow-empty", "-m", "init"],
    ]);
    shell = FakeShell(
      gh,
      folders: const HostProjectFolders(UnavailableShell(), LocalFileSystem()),
    );
  });

  void addWorktree(String path, String branch) => git(repo, [
    "worktree",
    "add",
    "-q",
    p.join(workspace, path),
    "-b",
    branch,
  ]);

  Future<List<PullRequest>> find([List<PullRequest> known = const []]) =>
      PullRequestFinder(config, shell).find(chat.copyWith(pullRequests: known));

  test("the branch of each worktree, five directories down at most", () async {
    addWorktree("worktree", "none");
    addWorktree("a/b/c/d/five", "five");
    addWorktree("a/b/c/d/e/six", "six");
    final five = onBranch["five"] = _pr(5, PullRequestState.merged);
    onBranch["six"] = _pr(6, PullRequestState.open);

    expect(await find(), [five]);
  });

  test("those whose worktree is gone, by address until merged", () async {
    final closed = _pr(1, PullRequestState.closed);
    atUrl[closed.url] = closed;
    final merged = _pr(2, PullRequestState.merged);
    final unanswered = _pr(3, PullRequestState.open);

    expect(await find([_pr(1, PullRequestState.open), merged, unanswered]), [
      closed,
      merged,
      unanswered,
    ]);
    expect(shell.ran, hasLength(2));
  });

  test("under the project's own environment", () async {
    final settings = ProjectSettings.load(config)
      ..environment = {"GH_TOKEN": "work"};
    await settings.save(config);

    await find([_pr(1, PullRequestState.open)]);

    expect(shell.environments.single, containsPair("GH_TOKEN", "work"));
  });

  test(
    "no more than are known where commands do not run on the host",
    () async {
      final known = [_pr(1, PullRequestState.open)];
      shell = FakeShell(gh);

      expect(await find(known), known);
      expect(shell.ran, isEmpty);
    },
  );
}
