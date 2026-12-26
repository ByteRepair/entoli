import "dart:convert";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/pull_request.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/shell_job.dart" show firstLine;

/// GitHub's own `gh`, asked under [_project]'s environment, which may name the
/// account. Every answer is null where there is no such pull request or `gh`
/// could not say; only the second is logged.
final class GitHubCli {
  GitHubCli(this._shell, this._project, this._environment);

  final Shell _shell;
  final String? _project;
  final Map<String, String> _environment;

  /// One lookup's commit answers, so two worktrees at one commit share a
  /// request; [PullRequestFinder] builds one of these per lookup.
  final _byCommit = <String, Future<PullRequest?>>{};

  static const _fields = "url,number,title,state,additions,deletions";

  static final _shaLine = RegExp(r"^[0-9a-f]{40,64}$", multiLine: true);

  /// Neither may wait for an answer or add a line to the JSON.
  static const _quiet = {
    "GH_PROMPT_DISABLED": "1",
    "GH_NO_UPDATE_NOTIFIER": "1",
  };

  Future<PullRequest?> ofBranchIn(String worktree) async {
    final branch = await _ask("gh pr view --json $_fields", from: worktree);
    final output = branch.output;
    if (output == null && !branch.absent) return null;
    final found = output == null ? null : _parsePullRequest(output);
    return found ?? _ofHeadCommitIn(worktree);
  }

  /// The pull request at [url], asked from any directory there is.
  Future<PullRequest?> at(String url, {required String from}) async {
    final answer = await _ask(
      "gh pr view ${shellQuoted(url)} --json $_fields",
      from: from,
    );
    final output = answer.output;
    return output == null ? null : _parsePullRequest(output);
  }

  /// The pull request whose head is the commit [worktree] has checked out. A
  /// worktree on a local branch named for a review has no pull request by that
  /// name, but its commit still names the one it reviews.
  Future<PullRequest?> _ofHeadCommitIn(String worktree) async {
    final head = await _run("git rev-parse HEAD", from: worktree);
    final sha = head.failure == null ? _headShaOf(head.output) : null;
    if (sha == null) {
      logFailure(
        "pull requests",
        "git gave no commit for $worktree's head: "
            "${firstLine(head.failure ?? head.output)}",
      );
      return null;
    }
    return _byCommit[sha] ??= _pullRequestOn(sha, worktree);
  }

  /// The commit in `git rev-parse HEAD` output: the shell merges stderr into
  /// it, so the hash is read off its own line.
  static String? _headShaOf(String output) =>
      _shaLine.firstMatch(output)?.group(0);

  Future<PullRequest?> _pullRequestOn(String sha, String worktree) async {
    final answer = await _ask(
      "gh api ${shellQuoted("repos/{owner}/{repo}/commits/$sha/pulls")}",
      from: worktree,
    );
    final output = answer.output;
    if (output == null) return null;
    final found = _decode<Map<String, dynamic>>(output, (json) {
      final list = (json as List<dynamic>).cast<Map<String, dynamic>>();
      // The commit must be the PR's head: a base commit's merged PR is not this
      // worktree's PR.
      final matches = [
        for (final pr in list)
          if ((pr["head"] as Map?)?["sha"] == sha) pr,
      ];
      if (matches.isEmpty) return null;
      return matches.firstWhere(
        (pr) => pr["state"] == "open",
        orElse: () => matches.first,
      );
    });
    if (found == null) return null;
    final url = found["html_url"];
    if (url is! String) {
      logFailure("pull requests", "gh named no pull request url for $sha");
      return null;
    }
    // The commit list has no diff size; the view by address has the full shape.
    return at(url, from: worktree);
  }

  /// [command]'s output and whether it exited cleanly, with [absent] marking
  /// `gh`'s answer that there is no pull request rather than a failure.
  Future<({String? output, bool absent})> _ask(
    String command, {
    required String from,
  }) async {
    final result = await _run(command, from: from);
    final failure = result.failure;
    if (failure == null) return (output: result.output, absent: false);
    // No branch PR, a detached head, or a commit not pushed yet.
    if (failure.startsWith("no pull requests found") ||
        failure.contains("not on any branch") ||
        failure.contains("No commit found")) {
      return (output: null, absent: true);
    }
    final why = firstLine(failure);
    logFailure("pull requests", "gh could not answer: $why");
    return (output: null, absent: false);
  }

  Future<ShellResult> _run(String command, {required String from}) =>
      _shell.runOnce(
        command,
        cwd: from,
        home: from,
        environment: {..._environment, ..._quiet},
        project: _project,
      );

  static PullRequest? _parsePullRequest(String output) =>
      _decode<PullRequest>(output, (json) {
        // `gh` says a state in capitals, and the rest as [PullRequest] does.
        final map = json as Map<String, dynamic>;
        final state = (map["state"] as String).toLowerCase();
        return PullRequest.fromJson({...map, "state": state});
      });

  static T? _decode<T>(String output, T? Function(Object? json) read) {
    try {
      return read(jsonDecode(output));
    } on Object catch (e) {
      logFailure("pull requests", "could not read gh's answer", e);
      return null;
    }
  }
}
