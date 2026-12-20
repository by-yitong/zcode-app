Map<String, dynamic> workflowObject(Object? raw) =>
    raw is Map ? Map<String, dynamic>.from(raw) : const {};

List<Map<String, dynamic>> workflowRows(Object? raw) => raw is List
    ? raw.whereType<Map>().map(workflowObject).toList(growable: false)
    : const [];

String workflowText(Object? raw) => raw is String ? raw : '';
int workflowInt(Object? raw) => raw is int && raw >= 0 ? raw : 0;

class WorkflowRun {
  final Map<String, dynamic> data;
  const WorkflowRun(this.data);

  String get id => workflowText(data['runId']);
  String get status => workflowText(data['status']);
  bool get isActive => status == 'running' || status == 'pending';
  String get label {
    for (final key in ['label', 'title', 'currentPhase']) {
      final value = workflowText(data[key]);
      if (value.isNotEmpty) return value;
    }
    return '工作流';
  }

  String get currentPhase => workflowText(data['currentPhase']);
  List<Map<String, dynamic>> get phases => workflowRows(data['phases']);
  List<Map<String, dynamic>> get nodes => workflowRows(data['nodes']);
  List<Map<String, dynamic>> get actors => workflowRows(data['actors']);
  String get result => workflowText(data['resultPreview']);
  String get error => workflowText(data['error'] ?? data['failureMessage']);
  int get sequence => workflowInt(data['lastEventSequence']);
  int get settled =>
      nodes.where((n) => n['phase'] == 'settled').length +
      workflowInt(workflowObject(data['usage'])['nodesUnlistedSettled']);
  int get total =>
      nodes.length +
      workflowInt(workflowObject(data['usage'])['nodesUnlisted']);

  WorkflowRun withSummary(WorkflowRun summary) =>
      WorkflowRun({...summary.data, ...data});

  String get statusLabel => switch (status) {
    'pending' => '等待开始',
    'running' => '运行中',
    'completed' => '已完成',
    'errored' => '失败',
    'stopped' => '已停止',
    _ => '状态未知',
  };

  static List<WorkflowRun> parseList(Object? raw) => [
    for (final data in workflowRows(raw))
      if (workflowText(data['runId']).isNotEmpty) WorkflowRun(data),
  ];
}

class WorkflowRuns {
  final int revision;
  final Map<String, WorkflowRun> runs;
  const WorkflowRuns({this.revision = 0, this.runs = const {}});

  factory WorkflowRuns.fromJson(Object? raw) {
    final json = workflowObject(raw);
    return WorkflowRuns(
      revision: workflowInt(json['revision']),
      runs: {
        for (final run in WorkflowRun.parseList(json['runs'])) run.id: run,
      },
    );
  }

  WorkflowRuns apply(Map<String, dynamic> delta) {
    final id = workflowText(delta['runId']);
    final rev = workflowInt(delta['revision']);
    if (id.isEmpty || rev < revision) return this;
    final next = {...runs};
    if (delta['op'] == 'workflowRun.removed') {
      next.remove(id);
    } else {
      final patch = workflowObject(delta['run']);
      final prior = runs[id];
      // A patch without a header can't establish a new run.
      if (prior == null &&
          (patch['status'] is! String || patch['runId'] != id)) {
        return this;
      }
      final data = {...?prior?.data, ...patch};
      for (final key
          in (delta['cleared'] as List? ?? const []).whereType<String>()) {
        data.remove(key);
      }
      data['runId'] = id;
      for (final (name, removed) in [
        ('nodes', 'removedNodes'),
        ('actors', 'removedActors'),
      ]) {
        if (!delta.containsKey(name) && !delta.containsKey(removed)) continue;
        (Object?, Object?) key(Map<String, dynamic> item) =>
            (item['siteId'], item['ordinal']);
        final items = {
          for (final item in workflowRows(data[name])) key(item): item,
        };
        for (final item in workflowRows(delta[removed])) {
          items.remove(key(item));
        }
        for (final item in workflowRows(delta[name])) {
          items[key(item)] = item;
        }
        data[name] = items.values.toList();
      }
      next[id] = WorkflowRun(data);
    }
    return WorkflowRuns(revision: rev, runs: next);
  }
}

/// Journal actors are keyed by site and invocation ordinal, never by name.
/// A journal event carries actorSessionId outside the payload; the snapshot
/// projects it as sessionId.
List<Map<String, dynamic>> workflowActorsFor(
  WorkflowRun run,
  Iterable<Map<String, dynamic>> events,
) {
  (String, int)? key(Map<String, dynamic> actor) {
    final site = workflowText(actor['siteId']);
    final ordinal = actor['ordinal'];
    return site.isEmpty || ordinal is! int ? null : (site, ordinal);
  }

  final saved = <(String, int), Map<String, dynamic>>{};
  for (final event in events) {
    final type = workflowText(event['type'] ?? event['eventType']);
    if (type != 'actor-created' && !type.startsWith('node-')) continue;
    final payload = workflowObject(event['payload']);
    final actor = workflowObject(payload['actor']);
    final id = key(actor);
    if (id == null) continue;
    final name = workflowText(
      type == 'actor-created' ? payload['name'] : payload['actorName'],
    );
    final sessionId =
        (type == 'node-settled' &&
                    payload['cached'] == true &&
                    workflowText(payload['sourceSessionId']).isNotEmpty
                ? workflowText(payload['sourceSessionId'])
                : workflowText(event['actorSessionId']))
            .trim();
    final phase = workflowText(
      type == 'actor-created'
          ? payload['phaseName']
          : payload['actorPhaseName'],
    );
    final outcome = workflowText(payload['status'] ?? payload['outcome']);
    final status = switch (type) {
      'actor-created' => 'waiting',
      'node-dispatched' || 'node-executing' => 'running',
      'node-settled' => switch (outcome) {
        'failed' || 'error' => 'failed',
        'cancelled' || 'stopped' => 'stopped',
        _ => 'idle',
      },
      _ => '',
    };
    saved[id] = {
      ...?saved[id],
      ...actor,
      if (name.isNotEmpty) 'name': name,
      if (sessionId.isNotEmpty) 'sessionId': sessionId,
      if (phase.isNotEmpty) 'phaseName': phase,
      if (status.isNotEmpty) 'status': status,
    };
  }
  final unkeyed = <Map<String, dynamic>>[];
  for (final actor in run.actors) {
    final id = key(actor);
    if (id == null) {
      unkeyed.add(actor);
      continue;
    }
    final journalId = saved[id]?['sessionId'];
    saved[id] = {
      ...?saved[id],
      ...actor,
      if (workflowText(actor['sessionId']).trim().isEmpty && journalId != null)
        'sessionId': journalId,
    };
  }
  return [...saved.values, ...unkeyed];
}
