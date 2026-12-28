import "package:entoli_core/model/config.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/settings/origin.dart";
import "package:entoli_core/model/settings/settings_repo.dart";
import "package:entoli_core/model/shell.dart";
import "package:entoli_core/model/worktree.dart";

import "github_cli.dart";

class PullRequestFinder {
  const PullRequestFinder(this._config, this._settings, this._shell);

  final AppConfig _config;
  final SettingsRepo _settings;
  final Shell _shell;

  /// How far down a workspace a worktree is looked for: it may hold a whole
  /// dependency tree, and this runs as each turn starts and ends.
  static const _maxDepth = 5;

  Future<List<PullRequest>> find(ChatState chat) async {
    // Only commands on the host reach the worktrees and the user's `gh`.
    if (!_shell.projectFolders(project: chat.project).offered) {
      return chat.pullRequests;
    }
    final workspace = _config.workspaceDir(chat.id, project: chat.project);
    final settings = _settings.projectAt(
      SettingsOrigin.here,
      project: chat.project,
    );
    final gitHub = GitHubCli(
      _shell,
      chat.project,
      settings.environment ?? const {},
    );
    final current = await _checkedOutIn(workspace, gitHub);
    // By address, their worktrees being gone or on another branch. One nobody
    // answers about stays as it was.
    final earlier = await Future.wait([
      for (final pr in chat.pullRequests)
        if (!current.containsKey(pr.url))
          pr.isMerged
              ? Future.value(pr)
              : gitHub.at(pr.url, from: workspace).then((now) => now ?? pr),
    ]);
    return [...earlier, ...current.values];
  }

  /// By address, so two worktrees on one pull request give it once.
  Future<Map<String, PullRequest>> _checkedOutIn(
    String workspace,
    GitHubCli gitHub,
  ) async {
    final worktrees = await Worktree.under(
      _config.fs,
      workspace,
      maxDepth: _maxDepth,
    );
    final found = await Future.wait([
      for (final worktree in worktrees) gitHub.ofBranchIn(worktree.path),
    ]);
    return {for (final pr in found.nonNulls) pr.url: pr};
  }
}
