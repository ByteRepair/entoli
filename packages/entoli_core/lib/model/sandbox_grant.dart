import "l10n/phrases.dart";
import "settings/keys.dart";
import "settings/setting.dart";

/// The folders a sandboxed command may write beside the workspaces without
/// anyone granting them: what ordinary tools write in passing, where a
/// refusal only ever sent the agent out of the sandbox altogether. Each is
/// on unless the user turns it off, at the default project or a project,
/// and is drawn as its own toggle rather than as a work folder. See
/// "Approvals" in `packages/entoli_core/lib/agent/AGENTS.md`.
enum SandboxGrant {
  systemTemps(
    SettingKeys.sandboxTemps,
    ModelPhrase.systemTempFolders,
    ModelPhrase.tmpAndYourUsersTemp,
  ),
  caches(
    SettingKeys.sandboxCaches,
    ModelPhrase.packageAndBuildCaches,
    ModelPhrase.cacheNpmPubCacheCargo,
  ),
  toolchains(
    SettingKeys.sandboxToolchains,
    ModelPhrase.languageToolchains,
    ModelPhrase.whereUvKeepsThePythons,
  ),
  git(
    SettingKeys.sandboxGit,
    ModelPhrase.gitRepositories,
    ModelPhrase.theGitFolderOfA,
  );

  const SandboxGrant(this.setting, this.title, this.description);

  final Setting<bool> setting;
  final Phrase title;
  final Phrase description;

  /// The settings page's id for this grant's toggle.
  String get settingId => "sandbox.$name";
}
