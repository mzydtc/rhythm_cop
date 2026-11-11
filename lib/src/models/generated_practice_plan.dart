import 'practice_plan.dart';

enum PracticeTaskPurpose {
  assessment('基准测评'),
  correction('纠错'),
  consolidation('巩固'),
  challenge('挑战'),
  retest('复测');

  const PracticeTaskPurpose(this.label);
  final String label;
  bool get isAssessment => this == assessment || this == retest;
}

class PlannedPracticeTask {
  const PlannedPracticeTask({
    required this.projectId,
    required this.itemId,
    required this.plan,
    required this.purpose,
    required this.recommendedBpm,
    required this.recommendedMinutes,
    required this.reason,
    this.evidence = const [],
    this.fallbackBpm,
    this.followUpOn,
    this.retestOf,
  });

  final String projectId;
  final String? itemId;
  final PracticePlan plan;
  final PracticeTaskPurpose purpose;
  final int recommendedBpm, recommendedMinutes;
  final String reason;
  final List<String> evidence;
  final int? fallbackBpm;
  final DateTime? followUpOn;
  final String? retestOf;

  String get id => plan.taskId!;
  bool get edited =>
      plan.bpm != recommendedBpm || plan.dailyMinutes != recommendedMinutes;

  PlannedPracticeTask edit({
    DateTime? date,
    int? minutes,
    int? bpm,
    String? explanation,
  }) => PlannedPracticeTask(
    projectId: projectId,
    itemId: itemId,
    plan: PracticePlan(
      period: PracticePeriod.day,
      date: date ?? plan.start,
      dailyMinutes: minutes ?? plan.dailyMinutes,
      bpm: bpm ?? plan.bpm,
      method: plan.method,
      targetBpm: plan.targetBpm,
      accuracyGoal: plan.accuracyGoal,
      taskId: id,
      assessment: plan.assessment,
      firstBar: plan.firstBar,
      lastBar: plan.lastBar,
      scoreRevision: plan.scoreRevision,
    ),
    purpose: purpose,
    recommendedBpm: recommendedBpm,
    recommendedMinutes: recommendedMinutes,
    reason: explanation ?? reason,
    evidence: evidence,
    fallbackBpm: fallbackBpm,
    followUpOn: followUpOn,
    retestOf: retestOf,
  );

  Map<String, dynamic> toJson() => {
    'projectId': projectId,
    'itemId': itemId,
    'plan': plan.toJson(),
    'purpose': purpose.name,
    'recommendedBpm': recommendedBpm,
    'recommendedMinutes': recommendedMinutes,
    'reason': reason,
    'evidence': evidence,
    if (fallbackBpm != null) 'fallbackBpm': fallbackBpm,
    if (followUpOn != null) 'followUpOn': practiceDateKey(followUpOn!),
    if (retestOf != null) 'retestOf': retestOf,
  };

  factory PlannedPracticeTask.fromJson(Map<String, dynamic> json) =>
      PlannedPracticeTask(
        projectId: json['projectId'] as String,
        itemId: json['itemId'] as String?,
        plan: PracticePlan.fromJson(json['plan'] as Map<String, dynamic>),
        purpose: PracticeTaskPurpose.values.byName(json['purpose'] as String),
        recommendedBpm: json['recommendedBpm'] as int,
        recommendedMinutes: json['recommendedMinutes'] as int,
        reason: json['reason'] as String,
        evidence: (json['evidence'] as List<dynamic>).cast<String>(),
        fallbackBpm: json['fallbackBpm'] as int?,
        followUpOn: switch (json['followUpOn']) {
          final String date => DateTime.parse(date),
          _ => null,
        },
        retestOf: json['retestOf'] as String?,
      );
}

class GeneratedPracticePlan {
  const GeneratedPracticePlan({
    required this.id,
    required this.dailyMinutes,
    required this.tasks,
    this.aiArranged = false,
    this.proposed = const [],
    this.revisions = const [],
  });

  final String id;
  final int dailyMinutes;
  final List<PlannedPracticeTask> tasks;
  final bool aiArranged;
  final List<PlannedPracticeTask> revisions;
  final List<({String projectId, String? itemId, String taskId, DateTime date})>
  proposed;

  GeneratedPracticePlan edit(
    List<PlannedPracticeTask> tasks, {
    bool? aiArranged,
    PlannedPracticeTask? previousTask,
  }) => GeneratedPracticePlan(
    id: id,
    dailyMinutes: dailyMinutes,
    tasks: List.unmodifiable(tasks),
    aiArranged: aiArranged ?? this.aiArranged,
    revisions: previousTask == null ? revisions : [...revisions, previousTask],
    proposed: proposed.isEmpty
        ? [
            for (final task in this.tasks)
              (
                projectId: task.projectId,
                itemId: task.itemId,
                taskId: task.id,
                date: task.plan.start,
              ),
          ]
        : proposed,
  );

  void validate() {
    if (!RegExp(r'^[a-f0-9]{24}$').hasMatch(id) ||
        dailyMinutes < 1 ||
        dailyMinutes > 180 ||
        tasks.isEmpty ||
        tasks.length > 50) {
      throw const FormatException('计划预算或任务数超出范围。');
    }
    final ids = <String>{};
    final minutes = <DateTime, int>{};
    for (final task in tasks) {
      final plan = task.plan;
      final firstBar = plan.firstBar;
      final lastBar = plan.lastBar;
      if (!RegExp('^$id-[0-9]+\$').hasMatch(task.id) ||
          !ids.add(task.id) ||
          plan.period != PracticePeriod.day ||
          plan.dailyMinutes < 1 ||
          plan.dailyMinutes > 60 ||
          plan.bpm < 40 ||
          plan.bpm > 220 ||
          plan.accuracyGoal < 1 ||
          plan.accuracyGoal > 100 ||
          plan.assessment != task.purpose.isAssessment ||
          (plan.assessment && plan.method != PracticeMethod.steady) ||
          (plan.method == PracticeMethod.ramp &&
              (plan.targetBpm <= plan.bpm || plan.targetBpm > 220)) ||
          ((firstBar == null) != (lastBar == null)) ||
          (firstBar != null && (firstBar < 1 || lastBar! < firstBar))) {
        throw const FormatException('任务时间、速度、测评条件或谱面范围无效。');
      }
      final total = minutes.update(
        plan.start,
        (value) => value + plan.dailyMinutes,
        ifAbsent: () => plan.dailyMinutes,
      );
      if (total > dailyMinutes) throw const FormatException('单日任务超过可用时长。');
    }
    final byId = {for (final task in tasks) task.id: task};
    for (final task in tasks) {
      if (task.retestOf case final priorId?) {
        final prior = byId[priorId];
        if (prior == null ||
            prior.projectId != task.projectId ||
            prior.itemId != task.itemId ||
            !task.plan.start.isAfter(prior.plan.start)) {
          throw const FormatException('复测必须安排在同条目的前置任务之后。');
        }
      }
    }
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'id': id,
    'dailyMinutes': dailyMinutes,
    'aiArranged': aiArranged,
    'tasks': [for (final task in tasks) task.toJson()],
    if (revisions.isNotEmpty)
      'revisions': [for (final task in revisions) task.toJson()],
    if (proposed.isNotEmpty)
      'proposed': [
        for (final task in proposed)
          [
            task.projectId,
            task.itemId,
            task.taskId,
            practiceDateKey(task.date),
          ],
      ],
  };

  factory GeneratedPracticePlan.fromJson(Map<String, dynamic> json) {
    if (json['version'] != 1) throw const FormatException('计划版本无法读取。');
    return GeneratedPracticePlan(
      id: json['id'] as String,
      dailyMinutes: json['dailyMinutes'] as int,
      aiArranged: json['aiArranged'] == true,
      revisions: [
        for (final revision in json['revisions'] as List<dynamic>? ?? const [])
          PlannedPracticeTask.fromJson(revision as Map<String, dynamic>),
      ],
      proposed: [
        for (final proposal in json['proposed'] as List<dynamic>? ?? const [])
          (
            projectId: proposal[0] as String,
            itemId: proposal[1] as String?,
            taskId: proposal[2] as String,
            date: DateTime.parse(proposal[3] as String),
          ),
      ],
      tasks: [
        for (final task in json['tasks'] as List<dynamic>)
          PlannedPracticeTask.fromJson(task as Map<String, dynamic>),
      ],
    );
  }
}
