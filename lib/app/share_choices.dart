import "dart:async";

import "package:flutter/foundation.dart";
import "package:entoli_core/model/chat_share.dart";
import "package:entoli_core/model/chat_store.dart" show attachmentFilename;
import "package:entoli_core/model/l10n/translation.dart";
import "package:entoli_core/model/link_bytes.dart" show appLinkMaxLength;
import "package:entoli_core/model/log.dart";
import "package:entoli_core/model/models.dart";
import "package:entoli_core/store/chat_share.dart"
    show ChatShareSource, ShareFile;

import "../core/l10n/phrases.dart";
import "chat_shares.dart";

/// One file the share dialog can tick, and what its line says.
class ShareRow {
  const ShareRow(this.file, {required this.section, required this.label});

  final ShareFile file;
  final ShareSection section;
  final String label;

  SharePiece get piece => (section, file.path);
}

/// What the share dialog has ticked of [chat], and what that costs. Both of
/// its tabs read one, so switching tab keeps the ticks.
///
/// Each ticked piece is measured once, everything ticked meanwhile together.
/// The link tab needs only to know a piece is past the room a link has, which
/// a lower bound says unread; the file tab needs the real size, so turning
/// [exact] on measures those again.
class ShareChoices extends ChangeNotifier {
  ShareChoices(this._shares, this.chat, this._tr);

  final ChatShares _shares;
  final ChatState chat;
  final Translation _tr;

  ChatShareSource? _source;
  Map<ShareSection, List<ShareRow>>? _rows;
  final SharePicks picks = {
    for (final section in ShareSection.values) section: <String>{},
  };

  /// What the zip costs bare, and what each ticked piece adds.
  int? _base;
  final Map<SharePiece, int> _costs = {};
  final Set<SharePiece> _toMeasure = {};
  bool _measuring = false;
  bool _exact = false;
  bool _disposed = false;

  /// Why the chat could not be read, where it could not.
  String? error;

  /// Whether the list is ready to draw: listed, and the bare zip measured
  /// or failed, so the dialog knows which tab to open on.
  bool get loaded => _rows != null && (_base != null || error != null);

  List<ShareRow> rowsIn(ShareSection section) => _rows?[section] ?? const [];

  /// Whether the conversation alone fits a link; null until measured.
  bool? get linkPossible {
    final base = _base;
    return base == null ? null : shareLinkLength(base) <= appLinkMaxLength;
  }

  Future<void> load() async {
    final ChatShareSource source;
    final Map<ShareSection, List<ShareRow>> rows;
    try {
      source = await _shares.source(chat);
      final candidates = await source.candidates();
      final titles = await _shares.artifactTitles(chat);
      String label(ShareSection section, ShareFile file) => switch (section) {
        ShareSection.attachments => attachmentFilename(file.path),
        ShareSection.artifacts => titles[file.path] ?? file.path,
        ShareSection.workspace => file.folder ? "${file.path}/" : file.path,
        ShareSection.cards => _tr(ChatPhrase.whereItsCardsWereMoved),
      };
      rows = {
        for (final MapEntry(key: section, value: files) in candidates.entries)
          section: [
            for (final file in files)
              ShareRow(file, section: section, label: label(section, file)),
          ],
      };
    } catch (e) {
      logFailure("share", "listing a chat's files failed", e);
      _rows = {for (final s in ShareSection.values) s: []};
      error = _tr(ChatPhrase.couldNotReadThisChat, {"error": e});
      _notify();
      return;
    }
    if (_disposed) return;
    _source = source;
    _rows = rows;
    for (final row in rows.values.expand((r) => r)) {
      if (row.file.suggested) _pick(row);
    }
    _notify();
    try {
      _base = await source.base();
    } catch (e) {
      logFailure("share", "measuring a chat failed", e);
      error = _tr(ChatPhrase.couldNotReadThisChat, {"error": e});
    }
    _notify();
  }

  /// Whether sizes are measured whole rather than only as far as a link
  /// needs. Only ever turned on: what was measured whole stays so.
  set exact(bool exact) {
    if (!exact || _exact) return;
    _exact = true;
    _measureBounds();
    _notify();
  }

  bool isPicked(ShareRow row) => picks[row.section]!.contains(row.file.path);

  void toggle(ShareRow row) {
    isPicked(row) ? picks[row.section]!.remove(row.file.path) : _pick(row);
    _notify();
  }

  /// Every attachment ticked, none, or some: the all-attachments line's box.
  bool? get attachmentsTicked {
    final all = rowsIn(ShareSection.attachments);
    final ticked = all.where(isPicked).length;
    return ticked == 0 ? false : (ticked == all.length ? true : null);
  }

  void toggleAttachments() {
    if (attachmentsTicked ?? false) {
      picks[ShareSection.attachments]!.clear();
    } else {
      rowsIn(ShareSection.attachments).forEach(_pick);
    }
    _notify();
  }

  /// How the ticks fit a link, or null while something ticked is still
  /// measured. Worked out on each change, not each read.
  ShareFit? get linkFit => _linkFit;
  ShareFit? _linkFit;

  /// How big the file of the ticks is, or null while it is measured.
  int? get zipSize => _zipSize;
  int? _zipSize;

  void _total() {
    final base = _base;
    final source = _source;
    final picked = piecesOf(picks);
    if (base == null || source == null || !picked.every(_costs.containsKey)) {
      _linkFit = null;
      _zipSize = null;
      return;
    }
    _linkFit = shareFit(
      base: base,
      picks: picks,
      cost: (section, id) => _costs[(section, id)]!,
    );
    _zipSize = picked.every(source.isExact)
        ? picked.fold<int>(base, (size, piece) => size + _costs[piece]!)
        : null;
  }

  /// The link for the ticks, less what [linkFit] leaves out. Null where a
  /// file grew since it was measured and the link no longer fits.
  Future<String?> link() => _source!.pack(linkFit!.kept(picks));

  /// The file of the ticks, however big.
  Future<Uint8List> zip() => _source!.zip(picks);

  /// Ticks [row], measuring it the first time it is ticked. The measure
  /// waits a microtask, so whatever else is ticked meanwhile goes with it.
  void _pick(ShareRow row) {
    picks[row.section]!.add(row.file.path);
    _queue(row.piece);
  }

  void _queue(SharePiece piece) {
    if (!_costs.containsKey(piece) && _toMeasure.add(piece)) {
      scheduleMicrotask(_measureNext);
    }
  }

  /// Every ticked piece answered a lower bound, measured again whole.
  void _measureBounds() {
    final source = _source;
    if (source == null) return;
    for (final piece in piecesOf(picks)) {
      if (_costs.containsKey(piece) && !source.isExact(piece)) {
        _costs.remove(piece);
        _queue(piece);
      }
    }
  }

  /// Measures everything ticked since the last measure, in one go.
  Future<void> _measureNext() async {
    final source = _source;
    if (_measuring || _toMeasure.isEmpty || source == null) return;
    _measuring = true;
    final batch = [..._toMeasure];
    try {
      final costs = await source.measure(batch, exact: _exact);
      if (_disposed) return;
      _costs.addAll(costs);
      // Unmeasurable is unpackable: untick it rather than wait on it.
      for (final (section, id) in batch) {
        if (!costs.containsKey((section, id))) picks[section]!.remove(id);
      }
    } catch (e) {
      logFailure("share", "measuring shared files failed", e);
      for (final (section, id) in batch) {
        picks[section]!.remove(id);
      }
    } finally {
      _toMeasure.removeAll(batch);
      _measuring = false;
    }
    if (_disposed) return;
    // A batch measured for a link before [exact] was turned on.
    if (_exact) _measureBounds();
    _notify();
    _measureNext();
  }

  void _notify() {
    if (_disposed) return;
    _total();
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
