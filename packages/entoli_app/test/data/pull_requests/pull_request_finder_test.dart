import "dart:convert";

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

import "../../git_repo.dart";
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
/// asked from, [atUrl] by address, and [onCommit] by the commit a PR carries.
void main() {
  late AppConfig config;
  late GitRepo repo;
  late String workspace;
  final onBranch = <String, PullRequest>{};
  final atUrl = <String, PullRequest>{};
  final onCommit = <String, PullRequest>{};
  late FakeShell shell;

  ShellResult prJson(PullRequest found) => ShellResult(
    returnCode: 0,
    output: jsonEncode({
      ...found.toJson(),
      "state": found.state.name.toUpperCase(),
    }),
  );

  ShellResult gh(String command) {
    if (command == "git rev-parse HEAD") {
      return ShellResult(
        returnCode: 0,
        output: repo.git(["rev-parse", "HEAD"], from: shell.cwds.last),
      );
    }
    if (command.startsWith("gh api ")) {
      final sha = RegExp(
        r"/commits/([0-9a-f]+)/pulls",
      ).firstMatch(command)?.group(1);
      final found = onCommit[sha];
      if (found == null) return const ShellResult(returnCode: 0, output: "[]");
      return ShellResult(
        returnCode: 0,
        output: jsonEncode([
          {
            "html_url": found.url,
            "number": found.number,
            "title": found.title,
            "state": found.state == PullRequestState.merged
                ? "closed"
                : found.state.name,
            "merged_at": found.state == PullRequestState.merged
                ? "2026-01-01T00:00:00Z"
                : null,
            "head": {"sha": sha},
          },
        ]),
      );
    }
    final url = RegExp("https://[^ ']+").stringMatch(command);
    final found = url != null
        ? atUrl[url]
        : onBranch[repo.git([
            "branch",
            "--show-current",
          ], from: shell.cwds.last)];
    if (found == null) {
      return const ShellResult(returnCode: 1, output: "no pull requests found");
    }
    return prJson(found);
  }

  final chat = makeState("c1");
  setUp(() {
    onBranch.clear();
    atUrl.clear();
    onCommit.clear();
    config = tempConfig();
    workspace = config.workspaceDir(chat.id);
    repo = GitRepo(p.join(tempDir().path, "repo"));
    shell = FakeShell(
      gh,
      folders: const HostProjectFolders(UnavailableShell(), LocalFileSystem()),
    );
  });

  void addWorktree(String path, String branch) =>
      repo.addWorktree(p.join(workspace, path), branch);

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

  test(
    "a branch with no PR of its own finds the one its head commit is on",
    () async {
      addWorktree("worktree", "pr-787-review");
      final pr = _pr(7, PullRequestState.open);
      final head = repo.git([
        "rev-parse",
        "HEAD",
      ], from: p.join(workspace, "worktree"));
      onCommit[head] = pr;
      atUrl[pr.url] = pr;

      expect(await find(), [pr]);
    },
  );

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
