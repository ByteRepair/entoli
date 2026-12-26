import "dart:convert";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/pull_request.dart";
import "package:entoli_core/model/shell.dart";

/// GitHub's own `gh`, asked under [_project]'s environment, which may name the
/// account. Every answer is null where there is no such pull request or `gh`
/// could not say; only the second is logged.
final class GitHubCli {
  const GitHubCli(this._shell, this._project, this._environment);

  final Shell _shell;
  final String? _project;
  final Map<String, String> _environment;

  static const _fields = "url,number,title,state,additions,deletions";

  /// Neither may wait for an answer or add a line to the JSON.
  static const _quiet = {
    "GH_PROMPT_DISABLED": "1",
    "GH_NO_UPDATE_NOTIFIER": "1",
  };

  Future<PullRequest?> ofBranchIn(String worktree) async {
    final branch = await _ask("gh pr view --json $_fields", from: worktree);
    if (branch.output != null) return _parsePullRequest(branch.output!);
    if (!branch.absent) return null;
    return _ofHeadCommitIn(worktree);
  }

  /// The pull request at [url], asked from any directory there is.
  Future<PullRequest?> at(String url, {required String from}) async {
    final answer = await _ask(
      "gh pr view ${shellQuoted(url)} --json $_fields",
      from: from,
    );
    return answer.output == null ? null : _parsePullRequest(answer.output!);
  }

  /// The pull request whose commits include the one [worktree] has checked
  /// out. A worktree on a local branch named for a review has no pull request
  /// by that name, but its commit still belongs to the one it reviews.
  Future<PullRequest?> _ofHeadCommitIn(String worktree) async {
    final head = await _run("git rev-parse HEAD", from: worktree);
    if (head.failure != null) {
      logFailure(
        "pull requests",
        "git could not name $worktree's head: ${head.failure!.split("\n").first}",
      );
      return null;
    }
    final sha = head.output.trim();
    if (sha.isEmpty) return null;
    final answer = await _ask(
      "gh api repos/{owner}/{repo}/commits/$sha/pulls",
      from: worktree,
    );
    final output = answer.output;
    if (output == null) return null;
    final Map<String, dynamic> found;
    try {
      final list = (jsonDecode(output) as List<dynamic>)
          .cast<Map<String, dynamic>>();
      if (list.isEmpty) return null;
      found = list.firstWhere(
        (pr) => (pr["head"] as Map?)?["sha"] == sha,
        orElse: () => list.first,
      );
    } on Object catch (e) {
      logFailure("pull requests", "could not read gh's answer", e);
      return null;
    }
    final url = found["html_url"];
    if (url is! String) return null;
    // The commit list has no diff size; the view by address has the full shape.
    return await at(url, from: worktree) ?? _fromList(found, url);
  }

  /// A pull request as the commit list described it, for when the follow-up
  /// view could not answer.
  static PullRequest? _fromList(Map<String, dynamic> json, String url) {
    final number = json["number"];
    final title = json["title"];
    if (number is! int || title is! String) return null;
    final state = json["merged_at"] != null
        ? PullRequestState.merged
        : json["state"] == "open"
        ? PullRequestState.open
        : PullRequestState.closed;
    return PullRequest.fromJson({
      "url": url,
      "number": number,
      "title": title,
      "state": state.name,
    });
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
    // No PR for the branch, or none yet for a commit not pushed.
    if (failure.startsWith("no pull requests found") ||
        failure.contains("No commit found")) {
      return (output: null, absent: true);
    }
    final why = failure.split("\n").first;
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

  static PullRequest? _parsePullRequest(String output) {
    try {
      // `gh` says a state in capitals, and the rest as [PullRequest] does.
      final json = jsonDecode(output) as Map<String, dynamic>;
      final state = (json["state"] as String).toLowerCase();
      return PullRequest.fromJson({...json, "state": state});
    } on Object catch (e) {
      logFailure("pull requests", "could not read gh's answer", e);
      return null;
    }
  }
}
