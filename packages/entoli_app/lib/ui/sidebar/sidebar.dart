import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/devices/project.dart";
import "../../core/l10n/translation.dart";
import "../../providers.dart";
import "../app_command.dart";
import "../chat_actions.dart";
import "../marketplace/marketplace_page.dart";
import "../project_actions.dart";
import "../settings/settings_category.dart";
import "../../app/remote_projects.dart";
import "../selection.dart";
import "../widgets/nothing.dart";
import "../widgets/search_field.dart";
import "../../app/chat_groups.dart";
import "package:entoli_core/view/widgets/context_menu_region.dart";
import "package:entoli_core/view/edition.dart" show Corners;
import "package:entoli_core/view/widgets/paper.dart";
import "package:entoli_core/view/widgets/paper_slip.dart";
import "project_palette.dart";

/// The sidebar's width where it is docked beside the chat pane.
const sidebarWidth = 300.0;

class Sidebar extends ConsumerStatefulWidget {
  const Sidebar({super.key});

  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  final TextEditingController _search = TextEditingController();

  /// A notifier rather than `setState`: the list is what a keystroke changes,
  /// and the project switcher above it has no business rebuilding to answer one.
  ///
  /// Rather than listening to `_search` directly, which is a
  /// `ValueListenable<TextEditingValue>` and would do — but the value it
  /// carries is the text *and the caret*, so moving the caret in the field
  /// would rebuild and regroup the whole list. This holds the text alone, and
  /// so only fires when the text is what changed. Same reason `Composer` keeps
  /// `_canSend`.
  final ValueNotifier<String> _query = ValueNotifier("");

  @override
  void initState() {
    super.initState();
    _search.addListener(() => _query.value = _search.text);
  }

  @override
  void dispose() {
    _search.dispose();
    _query.dispose();
    super.dispose();
  }

  /// The buttons beside the switcher: the pages the project has beside its
  /// chats, which `project_actions.dart` says.
  List<Widget> _projectButtons(
    BuildContext context,
    WidgetRef ref,
    Project project,
  ) => [
    if (project.hasWorkspace)
      IconButton(
        icon: const Icon(Icons.folder_outlined),
        tooltip: context.tr.shell.projectWorkspace(
          project: projectName(context.tr, project.name),
        ),
        onPressed: () => openProjectWorkspace(context, ref, project.at),
      ),
    if (project.hasMemories)
      IconButton(
        icon: const Icon(Icons.psychology_outlined),
        tooltip: context.tr.shell.memories,
        onPressed: () => openProjectMemories(context, project.at),
      ),
    if (project.hasSettings)
      IconButton(
        icon: const Icon(Icons.settings),
        tooltip: context.tr.shell.projectSettings,
        onPressed: () => openProjectSettings(context, project.at),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedProjectProvider);
    final project = ref.watch(projectProvider(selected));
    // The list the query was written against has just been replaced, the same
    // reason switching clears the selected chat. Kept, it would answer a
    // project the user has left with "nothing matches".
    ref.listen(selectedProjectProvider, (_, _) => _search.clear());
    final pages = Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: const Icon(Icons.storefront_outlined),
          title: Text(context.tr.shell.marketplace),
          onTap: () => openMarketplace(context),
        ),
        ListTile(
          leading: const Icon(Icons.settings),
          title: Text(context.tr.common.settings),
          onTap: () => openSettings(context),
        ),
      ],
    );
    // Material, not Scaffold: the shell's Scaffold owns the drawer, and an
    // inner one would shadow it. Clear, so the desk beneath shows.
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Expanded(child: _ProjectMenu()),
                  ..._projectButtons(context, ref, project),
                ],
              ),
            ),
            Expanded(
              child: selected.device != null
                  ? _RemoteChatList(
                      scope: selected,
                      query: _query,
                      search: _search,
                    )
                  : _LocalChatList(
                      project: selected.project,
                      query: _query,
                      search: _search,
                    ),
            ),
            // The menu bar holds the app's pages where it is always on screen,
            // which leaves nothing at the bottom.
            if (!menuBarAlwaysShown) ...[const Divider(height: 1), pages],
          ],
        ),
      ),
    );
  }
}

final _noMatch = Phrase((tr) => tr.shell.noChatsTitleMatchesThat);

/// [list] under the search field, whose round button is new chat while the
/// field is empty and clear once it holds anything. With no [list] — no chats
/// to search — the field goes and the button stays, being where a new chat is
/// made, over [nothing].
class _Searchable extends ConsumerWidget {
  const _Searchable({required this.search, required this.nothing, this.list});

  final TextEditingController search;
  final Phrase nothing;
  final Widget? list;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget button(bool empty) => empty
        ? IconButton.filled(
            icon: const Icon(Icons.add),
            tooltip: context.tr.shell.newChatLabel,
            visualDensity: VisualDensity.standard,
            onPressed: () => openNewChat(context, ref),
          )
        : IconButton.filledTonal(
            icon: const Icon(Icons.close),
            tooltip: context.tr.shell.clearSearch,
            visualDensity: VisualDensity.standard,
            onPressed: search.clear,
          );
    final list = this.list;
    return Column(
      children: [
        if (list == null)
          Padding(
            padding: SearchField.inset,
            child: Align(alignment: Alignment.centerRight, child: button(true)),
          )
        else
          SearchField(
            controller: search,
            hint: context.tr.shell.searchChats,
            trailing: button,
          ),
        Expanded(child: list ?? Nothing(nothing.said(context.tr))),
      ],
    );
  }
}

/// This device's chats in the project being shown. Its own widget so that
/// [chatListProvider] — which re-reads every chat's `state.json` when it is
/// invalidated, and every local turn invalidates it — is watched only while
/// this is on screen, rather than behind a paired device's list as well.
class _LocalChatList extends ConsumerWidget {
  const _LocalChatList({
    required this.project,
    required this.query,
    required this.search,
  });

  final String? project;
  final ValueNotifier<String> query;
  final TextEditingController search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ref
        .watch(chatListProvider)
        .when(
          data: (all) {
            // Expired chats are hidden here and deleted by the sweep; showing
            // one in the list that is about to vanish reads as a deletion on
            // the next refresh.
            final chats = all
                .where((c) => c.project == project && !c.isExpired())
                .toList();
            return _Searchable(
              search: search,
              nothing: Phrase((tr) => tr.shell.noChatsInThisProject),
              list: chats.isEmpty
                  ? null
                  : _ChatList(chats: chats, query: query),
            );
          },
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (e, _) => Center(child: Text(context.tr.shell.errorE(e: e))),
        );
  }
}

/// One paired device's project, listed. Read-only by nature — the home device
/// owns the log — so the rows carry none of a local chat's menu that would
/// write to a disk this device does not have ([onPairedChat]).
///
/// With the device away, only what is kept of it here stays, and the chat
/// being read, whose row says it is offline.
class _RemoteChatList extends ConsumerWidget {
  const _RemoteChatList({
    required this.scope,
    required this.query,
    required this.search,
  });

  final ProjectRef scope;
  final ValueNotifier<String> query;
  final TextEditingController search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = {
      for (final entry in ref.watch(openableRemotesProvider))
        if (entry.project == scope) entry.chatId: entry,
    };
    final chats = [for (final entry in entries.values) entry.state];
    return _Searchable(
      search: search,
      nothing: Phrase((tr) => tr.shell.nothingMirroredFromThisDevice),
      list: chats.isEmpty
          ? null
          : _ChatList(
              chats: chats,
              query: query,
              tile: (chat) {
                final entry = entries[chat.id]!;
                final theme = Theme.of(context);
                return _ChatTile(
                  chat: chat,
                  mutable: entry.usable,
                  remote: true,
                  kept: entry.kept,
                  subtitle: entry.usable
                      ? null
                      : Text(
                          context.tr.shell.offline,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.error,
                          ),
                        ),
                );
              },
            ),
    );
  }
}

/// The chats of the project being shown, filtered by what is in the search
/// field and under a heading for the day, the week or the month they were last
/// touched in.
class _ChatList extends ConsumerWidget {
  const _ChatList({required this.chats, required this.query, this.tile});

  final List<ChatState> chats;
  final ValueNotifier<String> query;

  /// A row other than a local chat's own.
  final Widget Function(ChatState chat)? tile;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ValueListenableBuilder<String>(
      valueListenable: query,
      builder: (context, text, _) {
        final groups = groupChatsByDate(
          chats,
          now: DateTime.now(),
          tr: context.tr,
          query: text,
        );
        if (groups.isEmpty) return Nothing(_noMatch.said(context.tr));
        Widget row(ChatState chat) => tile?.call(chat) ?? _ChatTile(chat: chat);
        // A sliver per group rather than one list over headings and chats
        // flattened together: the flat form has to say which of the two each
        // row is, and there is no shape for that which is not two nullable
        // fields of which exactly one is ever set.
        return CustomScrollView(
          slivers: [
            for (final group in groups) ...[
              SliverToBoxAdapter(child: ListHeading(group.heading)),
              SliverList.builder(
                itemCount: group.families.length,
                itemBuilder: (context, i) =>
                    _FamilyRows(family: group.families[i], row: row),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// A chat's row, and where its agent started sub-sessions, theirs inside a
/// card with it, a step in: one piece of work and the pieces it handed off.
/// A hairline rather than a lift, since what is picked inside is the slip.
class _FamilyRows extends StatelessWidget {
  const _FamilyRows({required this.family, required this.row});

  final ChatFamily family;
  final Widget Function(ChatState chat) row;

  @override
  Widget build(BuildContext context) {
    if (family.sessions.isEmpty) return row(family.chat);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      child: Paper(
        radius: Corners.card,
        lifted: false,
        outlined: true,
        colour: Colors.transparent,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Column(
            children: [
              row(family.chat),
              for (final session in family.sessions)
                Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: row(session),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ChatTile extends ConsumerWidget {
  const _ChatTile({
    required this.chat,
    this.mutable = true,
    this.remote = false,
    this.kept = false,
    this.subtitle,
  });

  final ChatState chat;

  /// False for a mirror whose home device is away: its writes have nowhere
  /// to go until it is back.
  final bool mutable;

  /// A mirror: its writes go to the home device, and its projects are that
  /// device's, so there is nowhere here to move it to.
  final bool remote;

  /// A mirror a copy is kept of, for when its device is away.
  final bool kept;

  final Widget? subtitle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Its own, so a tap rebuilds the two rows that changed, not the list.
    final selected = ref.watch(
      selectedChatIdProvider.select((id) => id == chat.id),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: ContextMenuRegion<AppAction>(
        items: mutable ? _items(context) : null,
        onSelected: (command) => runOnChat(context, ref, chat, command),
        child: PaperSlip(
          raised: selected,
          child: ListTile(
            selected: selected,
            contentPadding: const EdgeInsets.only(left: 12, right: 12),
            minLeadingWidth: 16,
            horizontalTitleGap: 8,
            // The slot is there whether or not a turn is, so the title does not
            // move each time one starts or ends.
            leading: SizedBox.square(
              dimension: 16,
              child: ValueListenableBuilder<Set<String>>(
                valueListenable: ref.watch(busyChatsProvider),
                builder: (context, running, _) => running.contains(chat.id)
                    ? const CircularProgressIndicator(strokeWidth: 2)
                    : const SizedBox.shrink(),
              ),
            ),
            // The heading above says when, so the row is the title and nothing else.
            title: Text(
              chat.title.titled(context.tr),
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: subtitle,
            onTap: () => openChat(context, ref, chat.id),
            trailing: _badges(context),
          ),
        ),
      ),
    );
  }

  Widget? _badges(BuildContext context) {
    Icon icon(IconData data, {String? label}) => Icon(
      data,
      size: 14,
      semanticLabel: label,
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    );
    final badges = [
      if (kept)
        Tooltip(
          message: context.tr.shell.keptOffline,
          excludeFromSemantics: true,
          child: icon(Icons.sync, label: context.tr.shell.keptOffline),
        ),
      if (mutable && chat.tempTtlExpiresAt != null) icon(Icons.hourglass_empty),
    ];
    return badges.isEmpty
        ? null
        : Row(mainAxisSize: MainAxisSize.min, spacing: 4, children: badges);
  }

  /// The row's menu: the chat commands, in the row's own shorter words, less
  /// what a mirror cannot have here ([onPairedChat]).
  List<PopupMenuEntry<AppAction>> _items(BuildContext context) => [
    for (final command in chatCommands)
      if (!remote || onPairedChat(command).isAvailable)
        PopupMenuItem(
          value: command,
          child: Text(switch (command) {
            AppAction.pinChat =>
              chat.pinned ? context.tr.shell.unpin : context.tr.shell.pin,
            AppAction.renameChat => context.tr.common.rename,
            AppAction.moveChat => context.tr.shell.moveToProject,
            AppAction.shareChat => context.tr.view.share,
            _ => context.tr.common.delete,
          }),
        ),
  ];
}

/// The project being shown, and the way to the palette that changes it.
class _ProjectMenu extends ConsumerWidget {
  const _ProjectMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final selected = ref.watch(selectedProjectProvider);
    final project = ref.watch(projectProvider(selected));
    // The label alone, not the list behind it: watching the list redrew this
    // button on every state diff from every mirrored chat.
    final label = ref.watch(project.label);
    final omada = ref.watch(project.omada);
    return Tooltip(
      message: context.tr.shell.switchProject,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => showProjectPalette(context, ref),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          child: Row(
            children: [
              Icon(
                project.filesHere
                    ? projectGlyph(selected.project)
                    : remoteGlyph,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold)
                      .merge(projectLabelStyle(omada)),
                ),
              ),
              Icon(
                Icons.unfold_more,
                size: 20,
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
