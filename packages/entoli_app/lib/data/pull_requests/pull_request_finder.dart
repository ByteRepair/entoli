import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/worktree.dart";

import "github_cli.dart";

/// Finds the pull requests a chat's work is in.
class PullRequestFinder {
  PullRequestFinder(this._config, this._shell) : _gitHub = GitHubCli(_shell);

  final AppConfig _config;
  final Shell _shell;
  final GitHubCli _gitHub;

  /// How far down a workspace a worktree is looked for: it may hold a whole
  /// dependency tree, and this runs as each turn ends.
  static const _maxDepth = 5;

  /// [chat]'s pull requests as they stand now: those it already had, then
  /// those of the branches its worktrees are on.
  Future<List<PullRequest>> find(ChatState chat) async {
    // Only commands on the host reach the worktrees and the user's `gh`.
    if (!_shell.projectFolders(project: chat.project).offered) {
      return chat.pullRequests;
    }
    final workspace = _config.workspaceDir(chat.id, project: chat.project);
    final current = await _checkedOutIn(workspace);
    return [
      for (final pr in chat.pullRequests)
        if (!current.containsKey(pr.url)) await _refreshed(pr, from: workspace),
      ...current.values,
    ];
  }

  /// By address, so two worktrees on one pull request give it once.
  Future<Map<String, PullRequest>> _checkedOutIn(String workspace) async {
    final worktrees = await Worktree.under(
      _config.fs,
      workspace,
      maxDepth: _maxDepth,
    );
    final found = <String, PullRequest>{};
    for (final worktree in worktrees) {
      final pr = await _gitHub.ofBranchIn(worktree.path);
      if (pr != null) found[pr.url] = pr;
    }
    return found;
  }

  /// [pr] asked about by address, its worktree being gone or on another
  /// branch. As it was where nobody answers.
  Future<PullRequest> _refreshed(PullRequest pr, {required String from}) async {
    if (pr.isMerged) return pr;
    return await _gitHub.at(pr.url, from: from) ?? pr;
  }
}
