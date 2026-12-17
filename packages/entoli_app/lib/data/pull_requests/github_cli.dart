import "dart:convert";

import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/pull_request.dart";
import "package:entoli_core/model/shell.dart";

/// GitHub's own `gh`, asked about pull requests as a command of [_project]
/// would ask it: under that project's environment, which may name the account.
/// Every answer is null where there is no such pull request or `gh` could
/// not say; only the second is logged.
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

  /// The pull request of the branch checked out in [worktree].
  Future<PullRequest?> ofBranchIn(String worktree) =>
      _view("gh pr view --json $_fields", from: worktree);

  /// The pull request at [url], asked from any directory there is.
  Future<PullRequest?> at(String url, {required String from}) =>
      _view("gh pr view ${shellQuoted(url)} --json $_fields", from: from);

  Future<PullRequest?> _view(String command, {required String from}) async {
    final result = await _shell.runOnce(
      command,
      cwd: from,
      home: from,
      environment: {..._environment, ..._quiet},
      project: _project,
    );
    final failure = result.failure;
    try {
      if (failure == null) return _parse(result.output);
      if (!failure.startsWith("no pull requests found")) {
        final why = failure.split("\n").first;
        logFailure("pull requests", "gh could not answer: $why");
      }
    } on Object catch (e) {
      logFailure("pull requests", "could not read gh's answer", e);
    }
    return null;
  }

  /// `gh` says a state in capitals, and the rest as [PullRequest] does.
  static PullRequest _parse(String output) {
    final json = jsonDecode(output) as Map<String, dynamic>;
    final state = (json["state"] as String).toLowerCase();
    return PullRequest.fromJson({...json, "state": state});
  }
}
