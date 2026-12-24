import "l10n/translation.dart";
import "settings/keys.dart";
import "settings/setting.dart";

/// The folders a sandboxed command may write beside the workspaces without
/// anyone granting them: what ordinary tools write in passing, where a
/// refusal only ever sent the agent out of the sandbox altogether. Each is
/// on unless the user turns it off, at the default project or a project,
/// and is drawn as its own toggle rather than as a work folder. See
/// "Approvals" in `packages/entoli_core/lib/agent/approvals.md`.
enum SandboxGrant {
  systemTemps(SettingKeys.sandboxTemps),
  caches(SettingKeys.sandboxCaches),
  toolchains(SettingKeys.sandboxToolchains),
  git(SettingKeys.sandboxGit);

  const SandboxGrant(this.setting);

  final Setting<bool> setting;

  Phrase get title => Phrase(
    (tr) => switch (this) {
      systemTemps => tr.model.systemTempFolders,
      caches => tr.model.packageAndBuildCaches,
      toolchains => tr.model.languageToolchains,
      git => tr.model.gitRepositories,
    },
  );
  Phrase get description => Phrase(
    (tr) => switch (this) {
      systemTemps => tr.model.tmpAndYourUsersTemp,
      caches => tr.model.cacheNpmPubCacheCargo,
      toolchains => tr.model.whereUvKeepsThePythons,
      git => tr.model.theGitFolderOfA,
    },
  );

  /// The settings page's id for this grant's toggle.
  String get settingId => "sandbox.$name";
}
