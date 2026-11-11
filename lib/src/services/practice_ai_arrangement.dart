import 'dart:convert';
import 'dart:io';

import '../models/generated_practice_plan.dart';

class PracticeAiArrangement {
  PracticeAiArrangement(this.draft, Iterable<DateTime> availableDays)
    : days = List.unmodifiable(availableDays.toSet().toList()..sort());

  final GeneratedPracticePlan draft;
  final List<DateTime> days;

  Map<String, dynamic> get summary => {
    'daily_budget_minutes': draft.dailyMinutes,
    'day_options': List.generate(days.length, (index) => index),
    'tasks': [
      for (final (index, task) in draft.tasks.indexed)
        {
          'task': index,
          'day': days.indexOf(task.plan.start),
          'minutes': task.plan.dailyMinutes,
          'bpm': task.plan.bpm,
          'goal_percent': task.plan.accuracyGoal,
          'purpose': task.purpose.name,
          'method': task.plan.method.name,
          'evidence_rounds': task.evidence.length,
          if (task.retestOf case final prior?)
            'retest_of': draft.tasks.indexWhere((task) => task.id == prior),
        },
    ],
  };

  GeneratedPracticePlan validateResponse(Object? output) {
    if (output case {
      'tasks': final List<dynamic> rows,
    } when rows.length == draft.tasks.length) {
      final seen = <int>{};
      final tasks = <PlannedPracticeTask>[];
      for (final row in rows) {
        if (row
            case {
              'task': final int index,
              'day': final int day,
              'minutes': final int minutes,
              'reason': final String explanation,
            }
            when index >= 0 &&
                index < draft.tasks.length &&
                day >= 0 &&
                day < days.length &&
                minutes >= 1 &&
                minutes <= 60 &&
                explanation.trim().isNotEmpty &&
                explanation.length <= 160 &&
                seen.add(index)) {
          final task = draft.tasks[index];
          tasks.add(
            task.edit(
              date: days[day],
              minutes: minutes,
              explanation: explanation.trim(),
            ),
          );
        } else {
          throw const FormatException('AI 草案包含未知任务、无效日期或时长。');
        }
      }
      final arranged = draft.edit(tasks, aiArranged: true);
      arranged.validate();
      return arranged;
    }
    throw const FormatException('AI 草案未包含全部原始任务。');
  }

  Future<GeneratedPracticePlan> request({
    required String apiKey,
    required String model,
  }) async {
    if (apiKey.trim().isEmpty ||
        !RegExp(r'^[A-Za-z0-9._:-]{1,100}$').hasMatch(model)) {
      throw const FormatException('请输入 API 密钥和支持结构化输出的模型名称。');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12);
    try {
      final output = await _post(
        client,
        apiKey.trim(),
        model,
      ).timeout(const Duration(seconds: 45));
      return validateResponse(output);
    } finally {
      client.close(force: true);
    }
  }

  Future<Object?> _post(HttpClient client, String key, String model) async {
    final request = await client.postUrl(
      Uri.https('api.openai.com', '/v1/responses'),
    );
    request.followRedirects = false;
    request.headers.contentType = ContentType.json;
    request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
    request.write(
      jsonEncode({
        'model': model,
        'store': false,
        'max_output_tokens': 5000,
        'instructions':
            '为节奏练习草案安排日期、顺序和分钟数。仅使用摘要中的任务和日期，'
            '每项任务恰好出现一次，任何一天不超过预算，复测必须在前置任务之后。'
            '不改动 BPM、练法和目标准确率。理由使用中文，最多 160 字，只依据已有摘要。',
        'input': jsonEncode(summary),
        'text': {
          'format': {
            'type': 'json_schema',
            'name': 'practice_arrangement',
            'strict': true,
            'schema': {
              'type': 'object',
              'additionalProperties': false,
              'required': ['tasks'],
              'properties': {
                'tasks': {
                  'type': 'array',
                  'items': {
                    'type': 'object',
                    'additionalProperties': false,
                    'required': ['task', 'day', 'minutes', 'reason'],
                    'properties': {
                      'task': {'type': 'integer'},
                      'day': {'type': 'integer'},
                      'minutes': {'type': 'integer'},
                      'reason': {'type': 'string'},
                    },
                  },
                },
              },
            },
          },
        },
      }),
    );
    final response = await request.close();
    if (response.statusCode != 200) {
      throw StateError('AI 服务返回 HTTP ${response.statusCode}。');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 262144) {
        throw const FormatException('AI 响应超过可处理大小。');
      }
      bytes.addAll(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes));
    if (data case {'status': 'completed', 'output': final List<dynamic> rows}) {
      for (final row in rows) {
        if (row case {
          'type': 'message',
          'content': final List<dynamic> content,
        }) {
          for (final part in content) {
            if (part case {'type': 'output_text', 'text': final String text}) {
              return jsonDecode(text);
            }
          }
        }
      }
    }
    throw const FormatException('AI 服务未返回完整的计划草案。');
  }
}
