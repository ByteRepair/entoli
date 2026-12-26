import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/permission.dart";
import "package:entoli_core/model/shell.dart" show bashToolName;
import "package:entoli_core/model/web_search.dart" show webfetchToolName;

import "../../core/l10n/translation.dart";

/// Per tool: what it is called, and what the pattern field matches for it —
/// a command, a path or a host.
typedef RuleTool = ({Phrase name, Phrase field, Phrase hint});

final Map<String, RuleTool> ruleTools = {
  bashToolName: (
    name: Phrase((tr) => tr.settings.shellCommandsBash),
    field: Phrase((tr) => tr.settings.command),
    hint: Phrase((tr) => tr.settings.podmanToolboxAnyArgumentsA),
  ),
  "read": (
    name: Phrase((tr) => tr.settings.readingFilesRead),
    field: Phrase((tr) => tr.settings.fileOrFolder),
    hint: Phrase((tr) => tr.settings.projectsX),
  ),
  "write": (
    name: Phrase((tr) => tr.settings.writingFilesWrite),
    field: Phrase((tr) => tr.settings.fileOrFolder),
    hint: Phrase((tr) => tr.settings.projectsX),
  ),
  "edit": (
    name: Phrase((tr) => tr.settings.editingFilesEdit),
    field: Phrase((tr) => tr.settings.fileOrFolder),
    hint: Phrase((tr) => tr.settings.projectsX),
  ),
  webfetchToolName: (
    name: Phrase((tr) => tr.settings.webFetchesWebfetch),
    field: Phrase((tr) => tr.settings.domain),
    hint: Phrase((tr) => tr.settings.exampleComSubdomainsIncluded),
  ),
  "*": (
    name: Phrase((tr) => tr.settings.everyTool),
    field: Phrase((tr) => tr.settings.pattern),
    hint: Phrase((tr) => tr.settings.aCommandAPathOr),
  ),
};

typedef RuleOption = ({Phrase label, Phrase help});

/// Null is the rule saying nothing, so the approval mode decides.
final Map<PermissionDecision?, RuleOption> ruleDecisions = {
  null: (
    label: Phrase((tr) => tr.settings.defaultTheApprovalModeDecides),
    help: Phrase((tr) => tr.settings.thisRuleDoesntChangeItTheApproval),
  ),
  PermissionDecision.allow: (
    label: Phrase((tr) => tr.settings.runWithoutAsking),
    help: Phrase((tr) => tr.settings.runsStraightAwayWithoutThe),
  ),
  PermissionDecision.ask: (
    label: Phrase((tr) => tr.settings.askMeFirst),
    help: Phrase((tr) => tr.settings.alwaysShowsTheApprovalBanner),
  ),
  PermissionDecision.deny: (
    label: Phrase((tr) => tr.settings.blockIt),
    help: Phrase((tr) => tr.settings.neverRunsTheAgentIs),
  ),
};

/// A rule's sandbox as the form asks it; the rule holds it as `unconfined`,
/// `network` and `writes`.
enum RuleScope { workspaces, folders, anywhere }

RuleScope ruleScopeOf(PermissionRule rule) => rule.unconfined
    ? RuleScope.anywhere
    : rule.writes.isEmpty
    ? RuleScope.workspaces
    : RuleScope.folders;

final Map<RuleScope, RuleOption> ruleScopes = {
  RuleScope.workspaces: (
    label: Phrase((tr) => tr.settings.defaultWorkspacesOnly),
    help: Phrase((tr) => tr.settings.thisRuleDoesntChangeItTheCommand),
  ),
  RuleScope.folders: (
    label: Phrase((tr) => tr.settings.workspacesAndTheseFolders),
    help: Phrase((tr) => tr.settings.theDefaultPlusTheFolders),
  ),
  RuleScope.anywhere: (
    label: Phrase((tr) => tr.settings.anywhereNoSandbox),
    help: Phrase((tr) => tr.settings.runsWithYourFullUser),
  ),
};

String ruleTitle(Translations tr, PermissionRule rule) {
  final tool = ruleTools[rule.tool]?.name;
  return "${tool == null ? rule.tool : tool.said(tr)}: ${rule.pattern}";
}

String ruleSubtitle(
  Translations tr,
  PermissionRule rule, {
  required bool sandboxed,
}) => [
  if (rule.decision case final decision?)
    ruleDecisions[decision]!.label.said(tr),
  if (sandboxed && rule.setsSandbox) ...[
    if (rule.network && !rule.unconfined) tr.settings.networkAccess,
    switch (ruleScopeOf(rule)) {
      RuleScope.workspaces => null,
      RuleScope.folders => tr.settings.alsoWritesToFolders(
        folders: rule.writes.join(", "),
      ),
      RuleScope.anywhere => tr.settings.noSandbox,
    },
  ],
].nonNulls.join(" · ");

/// The sandbox question is asked only where [sandboxed]; elsewhere a rule
/// keeps the answer it came with, so editing one synced from a sandboxed
/// device does not drop its folders.
class PermissionRuleDraft {
  PermissionRuleDraft(PermissionRule? rule, {required this.sandboxed})
    : tool = rule?.tool ?? bashToolName,
      pattern = rule?.pattern ?? "",
      decision = rule == null ? PermissionDecision.allow : rule.decision,
      scope = rule == null ? RuleScope.workspaces : ruleScopeOf(rule),
      folders = rule?.writes.join(", ") ?? "",
      network = rule?.network ?? false;

  /// Whether the form offers the sandbox's question: `Project.sandboxed`
  /// of the rule's project.
  final bool sandboxed;

  String tool;
  String pattern;
  PermissionDecision? decision;

  /// Kept while [takesScope] is false, so switching back restores it.
  RuleScope scope;

  /// Comma-separated.
  String folders;

  /// Kept while [takesScope] is false, so switching back restores it.
  bool network;

  bool get takesScope =>
      PermissionRule.takesSandbox(tool) && decision != PermissionDecision.deny;

  bool get asksScope => sandboxed && takesScope;

  bool get offersNetwork => asksScope && scope != RuleScope.anywhere;

  bool get _keepsNetwork => takesScope && scope != RuleScope.anywhere;

  List<String> get folderList => [
    for (final dir in folders.split(","))
      if (dir.trim().isNotEmpty) dir.trim(),
  ];

  bool get foldersMissing =>
      asksScope && scope == RuleScope.folders && folderList.isEmpty;

  PermissionRule get rule {
    final scope = takesScope ? this.scope : RuleScope.workspaces;
    return PermissionRule(
      tool: tool,
      pattern: pattern.trim(),
      decision: decision,
      unconfined: scope == RuleScope.anywhere,
      network: _keepsNetwork && network,
      writes: scope == RuleScope.folders ? folderList : const [],
    );
  }

  /// Why it cannot be saved, or null where it can. Empty where a field already
  /// says so, or where there is nothing to say yet.
  Phrase? get problem {
    final made = rule;
    if (made.pattern.isEmpty || foldersMissing) return const Verbatim("");
    // Sandbox grants kept for a sandboxed device do nothing on this one.
    if (made.saysNothing || (!sandboxed && made.decision == null)) {
      return asksScope
          ? Phrase((tr) => tr.settings.withBothOnDefaultThis)
          : Phrase((tr) => tr.settings.onDefaultThisRuleWould);
    }
    return null;
  }
}
