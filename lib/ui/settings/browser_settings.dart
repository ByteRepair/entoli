import "dart:async";

import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/agent_browser.dart";
import "package:entoli_core/model/settings/keys.dart";
import "package:entoli_core/view/translation.dart";
import "package:entoli_core/view/widgets/busy.dart";
import "package:entoli_core/view/widgets/dialogs.dart";

import "../../app/browser_settings.dart";
import "../../app/downloads/browser_downloads.dart";
import "../../app/settings/scope.dart";
import "../../providers.dart";
import "../widgets/resettable_field.dart";
import "../widgets/section_header.dart";
import "../widgets/catalog.dart";
import "../widgets/enabled_rows.dart";
import "scoped.dart";

const _app = AppAddress();

/// The dropdown's answer that opens the file picker rather than picking.
const _chooseBrowser = "\u0000choose";

/// Settings > Agent Browser: which browser the `browser_*` tools drive, how
/// far they may go unasked, and the embedded one to download. Drawn only
/// where [AgentBrowser.available].
class BrowserSettings extends ConsumerWidget {
  const BrowserSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final browser = ref.watch(agentBrowserProvider);
    // The browser reads its pick off disk; watching the setting is what
    // redraws the switch once it changes.
    ref.watch(appSettingsProvider.select((s) => s.agentBrowser));
    return ListView(
      children: [
        SectionHeader(
          context.tr("Agent browser"),
          description: context.tr(
            "A browser window the agent opens pages in, clicks and "
            "types into, for pages that need JavaScript or a login. It runs "
            "with a profile of its own, so what it logs into stays logged in "
            "and your own browser's profile is never touched.",
          ),
        ),
        // The phones' is the app's own WebView: on or off, nothing to pick.
        if (browser.inApp)
          // A pick between two browsers, not a setting with a default to
          // go back to: no reset, its slot kept so it lines up with the rest.
          ResettableSwitch(
            title: context.tr("Let the agent use a browser"),
            subtitle: context.tr(
              "A WebView kept off screen. The chat's browser card shows its "
              "page.",
            ),
            value: browser.configured,
            reset: null,
            onChanged: (on) => guarded(
              context,
              () => ref
                  .read(appSettingsProvider.notifier)
                  .setAgentBrowser(on ? webViewBrowserId : browserOffId),
            ),
          )
        else
          const _BrowserPicker(),
        // What the agent's browser does, meaning nothing with none picked.
        EnabledRows(
          enabled: browser.configured,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!browser.inApp)
                ScopedSwitch(
                  setting: SettingKeys.agentBrowserVisible,
                  at: _app,
                  title: context.tr("Show the browser window"),
                  subtitle: context.tr(
                    "Off, it runs hidden. The agent can still "
                    "open a window when it needs you to finish a check.",
                  ),
                  // Restarts the browser, which a plain write would not.
                  write: ref.read(browserPickProvider.notifier).setVisible,
                ),
              ScopedChoice(
                setting: SettingKeys.agentBrowserApproval,
                at: _app,
                title: context.tr("Before the agent acts"),
                options: {
                  BrowserApproval.never: context.tr("Don't ask"),
                  BrowserApproval.classifier: context.tr(
                    "Let the classifier decide",
                  ),
                  BrowserApproval.always: context.tr("Ask every time"),
                },
                description: context.tr(
                  "Opening a page, clicking, typing and dragging. A "
                  "site you have denied in a permission rule stays denied.",
                ),
              ),
              if (browser.trustedInput)
                ScopedChoice(
                  setting: SettingKeys.agentBrowserUploads,
                  at: _app,
                  title: context.tr("File uploads"),
                  options: {
                    BrowserUploadPolicy.classifier: context.tr(
                      "Let the classifier decide",
                    ),
                    BrowserUploadPolicy.allow: context.tr("Don't ask"),
                    BrowserUploadPolicy.user: context.tr("I choose the file"),
                  },
                  description: context.tr(
                    "Who picks a file the agent uploads to a page. "
                    "Apart from the setting above: take uploads from the "
                    "agent and leave it the rest.",
                  ),
                ),
            ],
          ),
        ),
        // Not disabled with the rest: a process left running can still quit.
        const _BrowserProcess(),
        ListTile(
          title: Text(context.tr("Browser data")),
          subtitle: Text(
            context.tr(
              "The cookies, logins and history of the "
              "browser's own profile, whichever browser is picked.",
            ),
          ),
          trailing: OutlinedButton(
            onPressed: () => _clearData(context, browser),
            child: Text(context.tr("Delete")),
          ),
        ),
        if (!browser.inApp) ...[
          const Divider(),
          SectionHeader(
            context.tr("Embedded browser"),
            description: context.tr(
              "Helium, a Chromium browser that ships with uBlock "
              "Origin: the pages the agent opens come without ads or "
              "trackers, and with fewer scripts that try to talk it into "
              "something. Downloaded from Helium's GitHub releases.",
            ),
          ),
          const _Helium(),
        ],
      ],
    );
  }

  Future<void> _clearData(BuildContext context, AgentBrowser browser) async {
    final sure = await confirm(
      context,
      title: context.tr("Delete browser data?"),
      message: context.tr(
        "The browser quits, and its cookies, logins, history and "
        "site data are deleted. Every site the agent signed into is "
        "signed out.",
      ),
      confirmLabel: context.tr("Delete"),
      destructive: true,
    );
    if (!sure || !context.mounted) return;
    try {
      await browser.clearData();
      if (context.mounted) notify(context, context.tr("Browser data deleted."));
    } catch (e) {
      logFailure("browser", "deleting the profile", e);
      if (context.mounted) {
        say(
          context,
          context.tr("Could not delete browser data: {error}", {"error": e}),
        );
      }
    }
  }
}

/// Which browser is driven: off, the embedded one, one found on the machine,
/// or one picked from the disk, which is started first to check it can be.
class _BrowserPicker extends ConsumerWidget {
  const _BrowserPicker();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final found = ref.watch(foundBrowsersProvider).value ?? const [];
    final pick = ref.watch(browserPickProvider);
    final picked = scopeOf(ref, _app).resolve(SettingKeys.agentBrowser);
    final installed = ref.watch(agentBrowserProvider).embedded.installedVersion;
    final custom =
        picked != null &&
        picked != embeddedBrowserId &&
        !found.any((b) => b.path == picked);
    return LabelledField(
      label: context.tr("Browser"),
      child: DropdownButtonFormField<String?>(
        key: ValueKey(picked),
        initialValue: picked == embeddedBrowserId && installed == null
            ? null
            : picked,
        isExpanded: true,
        decoration: InputDecoration(
          helperText: pick.verifying
              ? context.tr("Starting it to check it can be driven…")
              : picked == null
              ? context.tr("Off: the agent has no browser tools.")
              : context.tr("Only Chromium-family browsers can be driven."),
          errorText: pick.problem,
          errorMaxLines: 4,
        ),
        items: [
          DropdownMenuItem(value: null, child: Text(context.tr("Off"))),
          if (installed != null)
            DropdownMenuItem(
              value: embeddedBrowserId,
              child: Text(
                context.tr("Embedded (Helium {installed})", {
                  "installed": installed,
                }),
              ),
            ),
          for (final found in found)
            DropdownMenuItem(value: found.path, child: Text(found.name)),
          if (custom)
            DropdownMenuItem(
              value: picked,
              child: Text(picked, overflow: TextOverflow.ellipsis),
            ),
          DropdownMenuItem(
            value: _chooseBrowser,
            child: Text(context.tr("Choose a browser…")),
          ),
        ],
        onChanged: pick.verifying
            ? null
            : (value) => guarded(context, () async {
                final picker = ref.read(browserPickProvider.notifier);
                if (value != _chooseBrowser) return picker.pick(value);
                final file = await ref
                    .read(filePickerProvider)
                    .file(confirmLabel: context.tr("Use this browser"));
                if (file != null) await picker.pickFile(file.path);
              }),
      ),
    );
  }
}

class _BrowserProcess extends ConsumerWidget {
  const _BrowserProcess();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final running = ref.watch(browserRunningProvider);
    final configured = ref.watch(agentBrowserProvider).configured;
    return ListTile(
      title: Text(context.tr("Browser process")),
      subtitle: Text(
        running
            ? context.tr("Running. It quits by itself after ten idle minutes.")
            : configured
            ? context.tr("Not running. It starts when the agent opens a page.")
            : context.tr("Not running."),
      ),
      trailing: OutlinedButton(
        onPressed: running
            ? () => guarded(context, ref.read(agentBrowserProvider).close)
            : null,
        child: Text(context.tr("Quit")),
      ),
    );
  }
}

/// The embedded browser's row: its version, a download's progress, and what
/// can be done to it.
class _Helium extends ConsumerWidget {
  const _Helium();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const id = EmbeddedBrowserDownloads.id;
    final downloads = ref.watch(embeddedBrowserDownloadsProvider);
    final notifier = ref.read(embeddedBrowserDownloadsProvider.notifier);
    final installed = ref.watch(agentBrowserProvider).embedded.installedVersion;
    final progress = downloads.active[id];
    final failure = downloads.failures[id];
    return CatalogTile(
      title: Text(context.tr("Helium")),
      summary: installed == null
          ? context.tr("Not downloaded")
          : context.tr("Version {version}", {"version": installed}),
      failure: failure,
      progress: progress,
      trailing: CatalogAction(
        downloading: progress != null,
        installed: installed != null,
        onCancel: () => notifier.cancel(id),
        onDelete: () => guarded(context, () => notifier.delete(id)),
        deleteTitle: context.tr("Delete Helium?"),
        deleteMessage: context.tr(
          "The agent has no embedded browser until it is downloaded "
          "again.",
        ),
        onDownload: () => notifier.install(id),
        onUpdate: () => notifier.install(id),
      ),
    );
  }
}
