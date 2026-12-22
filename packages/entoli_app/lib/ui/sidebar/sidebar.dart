import "package:entoli_core/model/l10n/translation.dart";
import "package:flutter/material.dart";
import "package:flutter_riverpod/flutter_riverpod.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/model/project.dart";
import "package:entoli_core/view/translation.dart";

import "../../app/devices/project.dart";
import "../../app/project_groups.dart";
import "../../core/l10n/translation.dart";
import "../../data/sync/sync_hub.dart" show RemoteChatEntry;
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
import "pull_requests.dart";
import "sliding_list.dart";

const sidebarWidth = 300.0;

class Sidebar extends ConsumerStatefulWidget {
  const Sidebar({super.key});

  @override
  ConsumerState<Sidebar> createState() => _SidebarState();
}

class _SidebarState extends ConsumerState<Sidebar> {
  final TextEditingController _search = TextEditingController();

  /// A notifier rather than `setState`: the list is what a keystroke changes,
  /// and the switcher above it has no business rebuilding to answer one. It
  /// holds the text alone, not `_search`'s value, so moving the caret does not
  /// rebuild and regroup the whole list.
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
    List<Project> everywhere,
  ) => [
    if (project.hasWorkspace)
      IconButton(
        icon: const Icon(Icons.folder_outlined),
        tooltip: context.tr.shell.projectWorkspace(
          project: projectName(context.tr, project.name),
        ),
        onPressed: () => openProjectWorkspace(context, ref, project.at),
      ),
    if (ref.watch(project.hasMemories))
      _ProjectPageButton(
        icon: Icons.psychology_outlined,
        tooltip: context.tr.shell.memories,
        places: everywhere,
        open: openProjectMemories,
      ),
    if (project.hasSettings)
      _ProjectPageButton(
        icon: Icons.settings,
        tooltip: context.tr.shell.projectSettings,
        places: everywhere,
        open: openProjectSettings,
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final selected = ref.watch(selectedProjectProvider);
    final project = ref.watch(projectProvider(selected));
    final everywhere = [
      for (final at in ref.watch(shownProjectProvider).places)
        ref.watch(projectProvider(at)),
    ];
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
                  ..._projectButtons(context, ref, project, everywhere),
                ],
              ),
            ),
            Expanded(
              child: _ProjectChatList(query: _query, search: _search),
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

/// A button for a page the shown project has on each of [places]: the page
/// where there is one, else a menu of the devices to open it on.
class _ProjectPageButton extends ConsumerWidget {
  const _ProjectPageButton({
    required this.icon,
    required this.tooltip,
    required this.places,
    required this.open,
  });

  final IconData icon;
  final String tooltip;
  final List<Project> places;
  final void Function(BuildContext context, ProjectRef at) open;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (places.length == 1) {
      return IconButton(
        icon: Icon(icon),
        tooltip: tooltip,
        onPressed: () => open(context, places.single.at),
      );
    }
    return PopupMenuButton<ProjectRef>(
      icon: Icon(icon),
      tooltip: tooltip,
      onSelected: (at) => open(context, at),
      itemBuilder: (context) => [
        for (final place in places)
          PopupMenuItem(
            value: place.at,
            child: Text(
              ref.read(place.device.name) ?? context.tr.devices.thisDevice,
            ),
          ),
      ],
    );
  }
}

final _noMatch = Phrase((tr) => tr.shell.noChatsTitleMatchesThat);

/// [list] under the search field, whose round button is new chat while the
/// field is empty and clear once it holds anything.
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

/// The chats of the project being shown: this device's where it is here, and
/// the paired devices' it holds. [chatListProvider] is watched only where the
/// project is here: it re-reads every chat's `state.json` when invalidated, and
/// every local turn invalidates it.
class _ProjectChatList extends ConsumerWidget {
  const _ProjectChatList({required this.query, required this.search});

  final ValueNotifier<String> query;
  final TextEditingController search;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final group = ref.watch(shownProjectProvider);
    final mirrored = {
      if (group.elsewhere.isNotEmpty)
        for (final entry in ref.watch(openableRemotesProvider))
          if (group.holds(entry.project)) entry.chatId: entry,
    };
    final local = group.here
        ? ref.watch(chatListProvider)
        : const AsyncData(<ChatState>[]);
    final all = local.value;
    final failed = all == null && local.hasError
        ? Text(context.tr.shell.errorE(e: local.error!))
        : null;
    if (all == null && mirrored.isEmpty) {
      return Center(child: failed ?? const CircularProgressIndicator());
    }
    // Expired chats are hidden here and deleted by the sweep; showing one in
    // the list that is about to vanish reads as a deletion on the next
    // refresh.
    final chats = [
      for (final chat in all ?? const <ChatState>[])
        if (chat.project == group.name && !chat.isExpired()) chat,
      for (final entry in mirrored.values) entry.state,
    ];
    final list = _Searchable(
      search: search,
      nothing: group.here
          ? Phrase((tr) => tr.shell.noChatsInThisProject)
          : Phrase((tr) => tr.shell.nothingMirroredFromThisDevice),
      list: chats.isEmpty
          ? null
          : _ChatList(
              // A project of its own, so switching projects starts a fresh
              // list rather than sliding this project's rows from the last
              // one's places.
              key: ValueKey(group.name),
              chats: chats,
              query: query,
              tile: (chat) => switch (mirrored[chat.id]) {
                null => _ChatTile(chat: chat),
                final entry => _MirroredChatTile(entry),
              },
            ),
    );
    if (failed == null) return list;
    return Column(
      children: [
        Padding(padding: const EdgeInsets.all(16), child: failed),
        Expanded(child: list),
      ],
    );
  }
}

/// A paired device's chat, read-only by nature: the home device owns the log,
/// so the row carries none of a local chat's menu ([onPairedChat]).
class _MirroredChatTile extends StatelessWidget {
  const _MirroredChatTile(this.entry);

  final RemoteChatEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return _ChatTile(
      chat: entry.state,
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
  }
}

/// One row of the sidebar's flat list: a date's heading, or the chats a family
/// holds.
sealed class _ChatEntry {
  const _ChatEntry();

  /// What the list matches this row by across a reorder.
  Key get key;

  Widget build(Widget Function(ChatState) row);
}

class _HeadingEntry extends _ChatEntry {
  const _HeadingEntry(this.heading);

  final String heading;

  @override
  Key get key => ValueKey(("heading", heading));

  @override
  Widget build(Widget Function(ChatState) row) => ListHeading(heading);
}

class _FamilyEntry extends _ChatEntry {
  const _FamilyEntry(this.family);

  final ChatFamily family;

  @override
  Key get key => ValueKey(("family", family.chat.id));

  @override
  Widget build(Widget Function(ChatState) row) =>
      _FamilyRows(family: family, row: row);
}

/// The chats of the project being shown, filtered by the search field and
/// headed by when they were last touched.
class _ChatList extends StatefulWidget {
  const _ChatList({
    super.key,
    required this.chats,
    required this.query,
    this.tile,
  });

  final List<ChatState> chats;
  final ValueNotifier<String> query;

  /// A row other than a local chat's own.
  final Widget Function(ChatState chat)? tile;

  @override
  State<_ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<_ChatList> {
  String? _query;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: widget.query,
      builder: (context, text, _) {
        final typed = _query != null && text != _query;
        _query = text;
        final groups = groupChatsByDate(
          widget.chats,
          now: DateTime.now(),
          tr: context.tr,
          query: text,
        );
        if (groups.isEmpty) return Nothing(_noMatch.said(context.tr));
        Widget row(ChatState chat) =>
            widget.tile?.call(chat) ?? _ChatTile(chat: chat);
        final entries = [
          for (final group in groups) ...[
            _HeadingEntry(group.heading),
            for (final family in group.families) _FamilyEntry(family),
          ],
        ];
        // One flat sliver over headings and chats, rather than one per group:
        // a chat that moves to another date's group keeps its element, and so
        // can slide from where it was.
        return CustomScrollView(
          slivers: [
            SlidingList(
              sliding: !typed,
              items: [
                for (final entry in entries)
                  SlidingItem(key: entry.key, builder: (_) => entry.build(row)),
              ],
            ),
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
        items: mutable ? _items(context, ref) : null,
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
      if (chat.pullRequests.isNotEmpty) PullRequestsBadge(chat.pullRequests),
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

  /// The row's menu: the chat's pull requests, then the chat commands, in the
  /// row's own shorter words, less what a mirror cannot have here
  /// ([onPairedChat]).
  List<PopupMenuEntry<AppAction>> _items(BuildContext context, WidgetRef ref) =>
      [
        ...PullRequestMenuItem.section(
          chat.pullRequests,
          onOpen: (page) => ref.read(linkOpenerProvider).open(context, page),
        ),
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

class _ProjectMenu extends ConsumerWidget {
  const _ProjectMenu();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    // The group stands still while a mirrored chat changes, which watching
    // the lists behind it would not.
    final group = ref.watch(shownProjectProvider);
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
                group.deviceName == null
                    ? projectGlyph(group.name)
                    : remoteGlyph,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  group.label(context.tr),
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold)
                      .merge(projectLabelStyle(group.omada)),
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
