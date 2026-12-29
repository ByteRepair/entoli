import "dart:convert";

import "package:entoli_app/data/pull_requests/pull_request_finder.dart";
import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/address.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/model/settings/origin.dart";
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

  /// The PR a commit belongs to, and the head it has where that is not the
  /// commit itself.
  final onCommit = <String, ({PullRequest pr, String? head})>{};
  late FakeShell shell;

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
      final entry = onCommit[sha];
      if (entry == null) return const ShellResult(returnCode: 0, output: "[]");
      final found = entry.pr;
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
            "head": {"sha": entry.head ?? sha},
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
    return ShellResult(
      returnCode: 0,
      output: jsonEncode({
        ...found.toJson(),
        "state": found.state.name.toUpperCase(),
      }),
    );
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

  String headOf(String worktree) =>
      repo.git(["rev-parse", "HEAD"], from: p.join(workspace, worktree));

  Future<List<PullRequest>> find([List<PullRequest> known = const []]) =>
      PullRequestFinder(
        config,
        settingsIn(config),
        shell,
      ).find(chat.copyWith(pullRequests: known));

  test("the branch of each worktree, five directories down at most", () async {
    addWorktree("worktree", "none");
    addWorktree("a/b/c/d/five", "five");
    addWorktree("a/b/c/d/e/six", "six");
    final five = onBranch["five"] = _pr(5, PullRequestState.merged);
    onBranch["six"] = _pr(6, PullRequestState.open);

    expect(await find(), [five]);
  });

  test(
    "a branch with no PR of its own finds the one whose head its commit is",
    () async {
      addWorktree("worktree", "pr-787-review");
      final pr = _pr(7, PullRequestState.open);
      onCommit[headOf("worktree")] = (pr: pr, head: null);
      atUrl[pr.url] = pr;

      expect(await find(), [pr]);
    },
  );

  test("a commit that is not a PR's head does not claim that PR", () async {
    addWorktree("worktree", "from-master");
    final merged = _pr(7, PullRequestState.merged);
    onCommit[headOf("worktree")] = (pr: merged, head: "f" * 40);
    atUrl[merged.url] = merged;

    expect(await find(), isEmpty);
  });

  test("a commit's PR whose view fails leaves what was known", () async {
    addWorktree("worktree", "pr-787-review");
    final pr = _pr(7, PullRequestState.open);
    onCommit[headOf("worktree")] = (pr: pr, head: null);

    // atUrl has no answer for the follow-up view, so nothing new is recorded
    // and the chat keeps the PR it already had.
    expect(await find([pr]), [pr]);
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
    await settingsIn(config).putAll({
      SettingKeys.environment: {"GH_TOKEN": "work"},
    }, const SettingAddress.project(SettingsOrigin.here));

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
