import '../../../core/relay/relay_events.dart';
import '../../../providers/chat_provider.dart';

typedef ActivityKey = (String, String);

enum BackgroundActivityOutcome { completed, ended, failed, stopped }

typedef FinishedBackgroundActivity = ({
  ActivityKey key,
  String title,
  BackgroundActivityOutcome outcome,
});

ActivityKey _agentKey(SubagentPart part) =>
    ('agent', part.childSessionId ?? part.rowIdKey);

/// Session-local view: disappearing work is not proof of completion.
class ChatActivityHistory {
  static const _maxEntries = 32;
  final _seenRunning = <ActivityKey>{};
  final _recent = <ActivityKey, FinishedBackgroundActivity>{};
  final _settled = <ActivityKey, FinishedBackgroundActivity>{};

  void clearRecent() => _recent.clear();

  ({
    List<FinishedBackgroundActivity> recent,
    List<FinishedBackgroundActivity> older,
    bool addedRecent,
  })
  observe({
    required List<SubagentPart> activeAgents,
    required List<V4BackgroundWork> backgroundWorks,
    required List<DisplayMessage> messages,
    Set<String> hiddenAgentIds = const {},
  }) {
    final active = <ActivityKey>{
      for (final part in activeAgents) _agentKey(part),
      for (final work in backgroundWorks)
        if (work.kind == 'bash' &&
            work.status == 'running' &&
            work.workId.isNotEmpty)
          ('bash', work.workId),
    };
    final finished = <ActivityKey, FinishedBackgroundActivity>{};
    for (final message in messages) {
      for (final part in message.parts.whereType<SubagentPart>()) {
        final key = _agentKey(part);
        if (hiddenAgentIds.contains(key.$2)) continue;
        final outcome = switch (part.status) {
          'success' => BackgroundActivityOutcome.completed,
          'failed' => BackgroundActivityOutcome.failed,
          'cancelled' => BackgroundActivityOutcome.stopped,
          _ => null,
        };
        if (!active.contains(key) && outcome != null && key.$2.isNotEmpty) {
          finished[key] = (
            key: key,
            title: part.subagentType.isEmpty ? '子智能体' : part.subagentType,
            outcome: outcome,
          );
        }
      }
    }
    for (final work in backgroundWorks) {
      final key = ('bash', work.workId);
      final outcome = switch (work.status) {
        'resultPending' => BackgroundActivityOutcome.ended,
        'failed' => BackgroundActivityOutcome.failed,
        'cancelled' => BackgroundActivityOutcome.stopped,
        _ => null,
      };
      if (work.kind == 'bash' &&
          work.workId.isNotEmpty &&
          !active.contains(key) &&
          outcome != null) {
        finished[key] = (
          key: key,
          title: work.title.isEmpty ? '后台终端' : work.title,
          outcome: outcome,
        );
      }
    }
    var addedRecent = false;
    for (final entry in finished.entries) {
      if (_seenRunning.remove(entry.key)) {
        addedRecent = true;
        _recent[entry.key] = entry.value;
        _settled[entry.key] = entry.value;
      }
    }
    _seenRunning.addAll(active);
    for (final key in active) {
      _recent.remove(key);
      _settled.remove(key);
    }
    while (_seenRunning.length > _maxEntries) {
      _seenRunning.remove(_seenRunning.first);
    }
    while (_recent.length > _maxEntries) {
      _recent.remove(_recent.keys.first);
    }
    while (_settled.length > _maxEntries) {
      _settled.remove(_settled.keys.first);
    }
    return (
      recent: _recent.values.toList().reversed.toList(),
      older: {..._settled, ...finished}.values
          .toList()
          .reversed
          .where((entry) => !_recent.containsKey(entry.key))
          .take(_maxEntries)
          .toList(),
      addedRecent: addedRecent,
    );
  }
}
