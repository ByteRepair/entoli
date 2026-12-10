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
import "../../core/l10n/translation.dart";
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
          context.tr.settings.agentBrowser,
          description: context.tr.settings.aBrowserWindowTheAgent,
        ),
        // The phones' is the app's own WebView: on or off, nothing to pick.
        if (browser.inApp)
          // A pick between two browsers, not a setting with a default to
          // go back to: no reset, its slot kept so it lines up with the rest.
          ResettableSwitch(
            title: context.tr.settings.letTheAgentUseA,
            subtitle: context.tr.settings.aWebViewKeptOffScreen,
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
                  title: context.tr.settings.showTheBrowserWindow,
                  subtitle: context.tr.settings.offItRunsHiddenThe,
                  // Restarts the browser, which a plain write would not.
                  write: ref.read(browserPickProvider.notifier).setVisible,
                ),
              ScopedChoice(
                setting: SettingKeys.agentBrowserApproval,
                at: _app,
                title: context.tr.settings.beforeTheAgentActs,
                options: {
                  BrowserApproval.never: context.tr.settings.dontAsk,
                  BrowserApproval.classifier:
                      context.tr.settings.letTheClassifierDecide,
                  BrowserApproval.always: context.tr.settings.askEveryTime,
                },
                description: context.tr.settings.openingAPageClickingTyping,
              ),
              if (browser.trustedInput)
                ScopedChoice(
                  setting: SettingKeys.agentBrowserUploads,
                  at: _app,
                  title: context.tr.settings.fileUploads,
                  options: {
                    BrowserUploadPolicy.classifier:
                        context.tr.settings.letTheClassifierDecide,
                    BrowserUploadPolicy.allow: context.tr.settings.dontAsk,
                    BrowserUploadPolicy.user:
                        context.tr.settings.iChooseTheFile,
                  },
                  description: context.tr.settings.whoPicksAFileThe,
                ),
            ],
          ),
        ),
        // Not disabled with the rest: a process left running can still quit.
        const _BrowserProcess(),
        ListTile(
          title: Text(context.tr.settings.browserData),
          subtitle: Text(context.tr.settings.theCookiesLoginsAndHistory),
          trailing: OutlinedButton(
            onPressed: () => _clearData(context, browser),
            child: Text(context.tr.common.delete),
          ),
        ),
        if (!browser.inApp) ...[
          const Divider(),
          SectionHeader(
            context.tr.settings.embeddedBrowser,
            description: context.tr.settings.heliumAChromiumBrowserThat,
          ),
          const _Helium(),
        ],
      ],
    );
  }

  Future<void> _clearData(BuildContext context, AgentBrowser browser) async {
    final sure = await confirm(
      context,
      title: context.tr.settings.deleteBrowserData,
      message: context.tr.settings.theBrowserQuitsAndIts,
      confirmLabel: context.tr.common.delete,
      destructive: true,
    );
    if (!sure || !context.mounted) return;
    try {
      await browser.clearData();
      if (context.mounted) {
        notify(context, context.tr.settings.browserDataDeleted);
      }
    } catch (e) {
      logFailure("browser", "deleting the profile", e);
      if (context.mounted) {
        say(context, context.tr.settings.couldNotDeleteBrowserData(error: e));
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
      label: context.tr.catalog.browser,
      child: DropdownButtonFormField<String?>(
        key: ValueKey(picked),
        initialValue: picked == embeddedBrowserId && installed == null
            ? null
            : picked,
        isExpanded: true,
        decoration: InputDecoration(
          helperText: pick.verifying
              ? context.tr.settings.startingItToCheckIt
              : picked == null
              ? context.tr.settings.offTheAgentHasNo
              : context.tr.settings.onlyChromiumFamilyBrowsersCan,
          errorText: pick.problem,
          errorMaxLines: 4,
        ),
        items: [
          DropdownMenuItem(value: null, child: Text(context.tr.common.off)),
          if (installed != null)
            DropdownMenuItem(
              value: embeddedBrowserId,
              child: Text(
                context.tr.settings.embeddedHeliumInstalled(
                  installed: installed,
                ),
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
            child: Text(context.tr.settings.chooseABrowser),
          ),
        ],
        onChanged: pick.verifying
            ? null
            : (value) => guarded(context, () async {
                final picker = ref.read(browserPickProvider.notifier);
                if (value != _chooseBrowser) return picker.pick(value);
                final file = await ref
                    .read(filePickerProvider)
                    .file(confirmLabel: context.tr.settings.useThisBrowser);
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
      title: Text(context.tr.settings.browserProcess),
      subtitle: Text(
        running
            ? context.tr.settings.runningItQuitsByItself
            : configured
            ? context.tr.settings.notRunningItStartsWhen
            : context.tr.settings.notRunning,
      ),
      trailing: OutlinedButton(
        onPressed: running
            ? () => guarded(context, ref.read(agentBrowserProvider).close)
            : null,
        child: Text(context.tr.settings.quit),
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
      title: Text(context.tr.settings.helium),
      summary: installed == null
          ? context.tr.settings.notDownloaded
          : context.tr.settings.versionVersion(version: installed),
      failure: failure,
      progress: progress,
      trailing: CatalogAction(
        downloading: progress != null,
        installed: installed != null,
        onCancel: () => notifier.cancel(id),
        onDelete: () => guarded(context, () => notifier.delete(id)),
        deleteTitle: context.tr.settings.deleteHelium,
        deleteMessage: context.tr.settings.theAgentHasNoEmbedded,
        onDownload: () => notifier.install(id),
        onUpdate: () => notifier.install(id),
      ),
    );
  }
}
