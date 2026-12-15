import "dart:async";

import "package:entoli_core/model/chat_log.dart";
import "package:entoli_core/model/chat_repository.dart";
import "package:entoli_core/model/sub_agent_log.dart";

import "../data/sync/sync_hub.dart";

/// One sub-agent's records — its whole transcript, every exchange — for as
/// long as it is followed, from its chat's device.
abstract class SubAgentRecords {
  /// What is held of them now.
  List<ChatRecord> get records;

  /// Runs [changed] as they change, until [stop].
  void follow(void Function() changed);

  void stop();
}

/// Read whole, then grown by each append.
class LocalSubAgentRecords implements SubAgentRecords {
  LocalSubAgentRecords(this._repo, this._chatId, this._agentId);

  final ChatRepository _repo;
  final String _chatId;
  final String _agentId;

  StreamSubscription<SubAgentAppend>? _appends;

  @override
  List<ChatRecord> records = const [];

  @override
  void follow(void Function() changed) {
    void set(List<ChatRecord> to) {
      records = to;
      changed();
    }

    // A read is a snapshot from when it was asked, so one that lands behind
    // appends already applied is older than what is held and is dropped.
    Future<void> read() async {
      final read = await _repo.subAgentRecords(_chatId, _agentId);
      if (_appends != null && read.length >= records.length) set(read);
    }

    _appends = _repo.subAgentAppends
        .where((a) => a.chatId == _chatId && a.agentId == _agentId)
        .listen((a) {
          final grown = growTranscript(records, a.from, a.records);
          grown == null ? unawaited(read()) : set(grown);
        });
    unawaited(read());
  }

  @override
  void stop() {
    _appends?.cancel();
    _appends = null;
  }
}

/// Off the hub, which keeps them.
class MirroredSubAgentRecords implements SubAgentRecords {
  MirroredSubAgentRecords(this._hub, this._chatId, this._agentId);

  final SyncHub _hub;
  final String _chatId;
  final String _agentId;

  StreamSubscription<Object>? _updates;

  @override
  List<ChatRecord> get records =>
      _hub.subAgentRecords(_chatId, _agentId) ?? const [];

  @override
  void follow(void Function() changed) {
    _hub.followSubAgent(_chatId, _agentId);
    _updates = _hub.subAgentUpdates
        .where((u) => u == (chatId: _chatId, agentId: _agentId))
        .listen((_) => changed());
  }

  @override
  void stop() {
    _updates?.cancel();
    _hub.unfollowSubAgent(_chatId, _agentId);
  }
}
