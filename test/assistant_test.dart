// The financial assistant: what Claude reads (the summary and the tools run
// on the device), how a streamed answer is put back together, and the chat
// itself against a stand-in for the Messages API - the history only grows,
// the instructions and tools stay the same for the whole chat, errors are
// said plainly and nothing half-answered is kept.
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:personal_finance/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

DateTime day(int inDays) {
  final n = DateTime.now();
  return DateTime(n.year, n.month, n.day + inDays);
}

Future<void> seed({String key = 'sk-test'}) async {
  SharedPreferences.setMockInitialValues({if (key.isNotEmpty) 'claude_api_key': key});
  Store.forgetLoadedTransactions();
  currentLanguage.value = AppLanguage.fa;
  currentCalendarSystem.value = CalendarSystem.jalali;
  await Store.saveAccounts(const [
    Account(id: 'default', name: 'حساب اصلی', type: AccountType.bank, currency: 'IRT', initialBalance: 5000000),
    Account(id: 'eur', name: 'Euro savings', type: AccountType.savings, currency: 'EUR', initialBalance: 100, exchangeRateToMain: 60000),
  ]);
  await Store.saveTransactions([
    // Salary every month, the first three months ago.
    Transaction(
      id: 'salary',
      type: TxType.income,
      amount: 30000000,
      categoryId: 'i_salary',
      accountId: 'default',
      date: calendarMonthOf(DateTime.now(), -3).start,
      recurrence: RecurrenceFrequency.monthly,
    ),
    // Groceries, with the receipt's items.
    Transaction(
      id: 'shop1',
      type: TxType.expense,
      amount: 1200000,
      categoryId: 'e_food_market',
      accountId: 'default',
      date: day(-1),
      merchant: 'هایپراستار',
      items: const [ReceiptItemEntry(name: 'شیر', price: 200000), ReceiptItemEntry(name: 'نان', price: 50000)],
    ),
    Transaction(id: 'rest', type: TxType.expense, amount: 800000, categoryId: 'e_food_restaurant', accountId: 'default', date: day(-40), note: 'شام تولد'),
    // A car loan: 12 installments, the first two months ago.
    Transaction(
      id: 'loan',
      type: TxType.expense,
      amount: 4000000,
      categoryId: 'e_loans_car',
      accountId: 'default',
      date: calendarMonthOf(DateTime.now(), -2).start,
      recurrence: RecurrenceFrequency.monthly,
      installments: 12,
    ),
    // Money moved to the euro account: neither income nor expense.
    Transaction(id: 'tr_out', type: TxType.expense, amount: 6000000, categoryId: '_transfer_out_', accountId: 'default', date: day(-3)),
    Transaction(id: 'tr_in', type: TxType.income, amount: 100, categoryId: '_transfer_in_', accountId: 'eur', date: day(-3)),
    Transaction(id: 'eur1', type: TxType.expense, amount: 10, categoryId: 'e_leisure', accountId: 'eur', date: day(-2), merchant: 'Netflix'),
  ]);
  await Store.saveBudgetGoals(const [BudgetGoal(categoryId: 'e_food', monthlyAmount: 5000000)]);
  await Store.saveSavingsGoals([SavingsGoal(id: 'g1', name: 'لپ‌تاپ', targetAmount: 60000000, targetDate: day(300))]);
  await Store.saveSavingsContributions([SavingsContribution(id: 'c1', goalId: 'g1', amount: 10000000, date: day(-60))]);
}

// ---- A stand-in for the Messages API ----

String sseText(List<Map<String, dynamic>> events) =>
    events.map((e) => 'event: ${e['type']}\ndata: ${jsonEncode(e)}\n\n').join(': ping comment\n\n');

/// [events] as a streamed response, cut into small pieces (a Persian
/// letter can be split between two of them).
http.StreamedResponse sse(List<Map<String, dynamic>> events, {int piece = 7}) {
  final bytes = utf8.encode(sseText(events));
  return http.StreamedResponse(
    Stream.fromIterable([for (var i = 0; i < bytes.length; i += piece) bytes.sublist(i, min(i + piece, bytes.length))]),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

http.StreamedResponse apiError(int status, String type, String message) => http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({
        'type': 'error',
        'error': {'type': type, 'message': message},
      }))),
      status,
    );

Map<String, dynamic> start() => {
      'type': 'message_start',
      'message': {
        'id': 'msg_1',
        'type': 'message',
        'role': 'assistant',
        'model': 'claude-opus-5-5',
        'content': [],
        'stop_reason': null,
        'usage': {'input_tokens': 100, 'output_tokens': 1},
      },
    };

List<Map<String, dynamic>> thinking(int index) => [
      {
        'type': 'content_block_start',
        'index': index,
        'content_block': {'type': 'thinking', 'thinking': '', 'signature': ''},
      },
      {'type': 'ping'},
      {
        'type': 'content_block_delta',
        'index': index,
        'delta': {'type': 'signature_delta', 'signature': 'sig'},
      },
      {'type': 'content_block_stop', 'index': index},
    ];

List<Map<String, dynamic>> end(String reason) => [
      {
        'type': 'message_delta',
        'delta': {'stop_reason': reason, 'stop_sequence': null},
        'usage': {'output_tokens': 12},
      },
      {'type': 'message_stop'},
    ];

List<Map<String, dynamic>> answer(String text, {String reason = 'end_turn'}) => [
      start(),
      ...thinking(0),
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'text', 'text': ''},
      },
      for (var i = 0; i < text.length; i += 5)
        {
          'type': 'content_block_delta',
          'index': 1,
          'delta': {'type': 'text_delta', 'text': text.substring(i, min(i + 5, text.length))},
        },
      {'type': 'content_block_stop', 'index': 1},
      ...end(reason),
    ];

List<Map<String, dynamic>> toolCall(String id, String name, String inputJson) => [
      start(),
      ...thinking(0),
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'tool_use', 'id': id, 'name': name, 'input': <String, dynamic>{}},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': inputJson.substring(0, inputJson.length ~/ 2)},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'input_json_delta', 'partial_json': inputJson.substring(inputJson.length ~/ 2)},
      },
      {'type': 'content_block_stop', 'index': 1},
      ...end('tool_use'),
    ];

typedef SeenRequest = ({Uri url, Map<String, String> headers, Map<String, dynamic> body});

class FakeClaude {
  final requests = <SeenRequest>[];
  final replies = <http.StreamedResponse Function()>[];

  http.Client client() => MockClient.streaming((request, body) async {
        requests.add((url: request.url, headers: request.headers, body: jsonDecode(await body.bytesToString()) as Map<String, dynamic>));
        if (replies.isEmpty) return apiError(500, 'api_error', 'no reply prepared');
        return replies.removeAt(0)();
      });
}

// ---- A stand-in for the Gemini API ----

/// One streamed chunk of a Gemini answer.
Map<String, dynamic> chunk(List<Map<String, dynamic>> parts, {String? finish}) => {
      'candidates': [
        {
          'content': {'role': 'model', 'parts': parts},
          if (finish != null) 'finishReason': finish,
          'index': 0,
        },
      ],
      'modelVersion': 'gemini-test',
    };

http.StreamedResponse geminiSse(List<Map<String, dynamic>> chunks, {int piece = 9}) {
  final bytes = utf8.encode(chunks.map((c) => 'data: ${jsonEncode(c)}\r\n\r\n').join());
  return http.StreamedResponse(
    Stream.fromIterable([for (var i = 0; i < bytes.length; i += piece) bytes.sublist(i, min(i + piece, bytes.length))]),
    200,
    headers: {'content-type': 'text/event-stream'},
  );
}

http.StreamedResponse geminiError(int code, String status, String message, [List<Map<String, dynamic>> details = const []]) =>
    http.StreamedResponse(
      Stream.value(utf8.encode(jsonEncode({
        'error': {'code': code, 'message': message, 'status': status, 'details': details},
      }))),
      code,
    );

/// Over the free per-minute quota, or today's.
http.StreamedResponse geminiQuota({required bool perDay}) => geminiError(429, 'RESOURCE_EXHAUSTED', 'You exceeded your current quota.', [
      {
        '@type': 'type.googleapis.com/google.rpc.QuotaFailure',
        'violations': [
          {'quotaId': perDay ? 'GenerateRequestsPerDayPerProjectPerModel-FreeTier' : 'GenerateRequestsPerMinutePerProjectPerModel-FreeTier'},
        ],
      },
      {'@type': 'type.googleapis.com/google.rpc.RetryInfo', 'retryDelay': '0s'},
    ]);

/// The assistant with Gemini ([model] empty: left to the app).
Future<void> useGemini({String model = 'gemini-test'}) async {
  final sp = await SharedPreferences.getInstance();
  await sp.setString('gemini_api_key', 'g-key');
  await sp.setString('assistant_provider', 'gemini');
  await sp.setString('assistant_gemini_model', model);
}

Future<void> pumpFor(WidgetTester tester, [int steps = 10]) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 150));
    // (Some of the request's steps finish only in real time.)
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }
}

void main() {
  late FakeClaude fake;
  setUp(() async {
    await seed();
    fake = FakeClaude();
    assistantHttpClient = fake.client;
    assistantRetryPauses = const [Duration.zero, Duration.zero];
  });

  test('which request options a model takes', () {
    final opus = ClaudeModelInfo.of('claude-opus-5-5');
    expect([opus.known, opus.adaptiveThinking, opus.filteredWebSearch, opus.serverFallbacks], everyElement(isTrue));
    expect(opus.version, 5.5);
    expect(ClaudeModelInfo.of('claude-haiku-4-5').adaptiveThinking, isFalse);
    expect(ClaudeModelInfo.of('claude-haiku-5-5').adaptiveThinking, isTrue);
    expect(ClaudeModelInfo.of('claude-haiku-5-5').filteredWebSearch, isFalse);
    expect(ClaudeModelInfo.of('claude-sonnet-4-20250514').version, 4.0);
    expect(ClaudeModelInfo.of('claude-sonnet-4-6').adaptiveThinking, isTrue);
    expect(ClaudeModelInfo.of('claude-3-5-sonnet-latest').known, isFalse);
    final gateway = AssistantProfile.forModel('claude-opus-5-5', webSearch: true, official: false);
    expect([gateway.fallbacks, gateway.eagerInput], everyElement(isFalse));
    expect(gateway.webSearch, 'web_search_20260209');
    expect(AssistantProfile.forModel('claude-haiku-5-5', webSearch: true, official: true).webSearch, 'web_search_20250305');
    expect(AssistantProfile.forModel('my-model', webSearch: false, official: true).maxTokens, 8192);
    // Claude's address: Anthropic's, or a gateway's.
    expect(claudeMessagesUrlOf(''), 'https://api.anthropic.com/v1/messages');
    expect(claudeMessagesUrlOf('https://gw.example/anthropic/'), 'https://gw.example/anthropic/v1/messages');
    expect(claudeMessagesUrlOf('https://gw.example/v1'), 'https://gw.example/v1/messages');
    expect(isOfficialClaudeUrl('https://api.anthropic.com'), isTrue);
    expect(isOfficialClaudeUrl('https://gw.example'), isFalse);
  });

  test('a streamed answer is put back together', () async {
    final events = [
      start(),
      ...thinking(0),
      {
        'type': 'content_block_start',
        'index': 1,
        'content_block': {'type': 'text', 'text': ''},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'text_delta', 'text': 'سلام '},
      },
      {
        'type': 'content_block_delta',
        'index': 1,
        'delta': {'type': 'text_delta', 'text': 'دنیا'},
      },
      {'type': 'content_block_stop', 'index': 1},
      {
        'type': 'content_block_start',
        'index': 2,
        'content_block': {'type': 'tool_use', 'id': 't1', 'name': 'get_upcoming_payments', 'input': <String, dynamic>{}},
      },
      {
        'type': 'content_block_delta',
        'index': 2,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"da'},
      },
      {
        'type': 'content_block_delta',
        'index': 2,
        'delta': {'type': 'input_json_delta', 'partial_json': 'ys": 30}'},
      },
      {'type': 'content_block_stop', 'index': 2},
      {
        'type': 'content_block_start',
        'index': 3,
        'content_block': {'type': 'tool_use', 'id': 't2', 'name': 'get_totals', 'input': <String, dynamic>{}},
      },
      {
        'type': 'content_block_delta',
        'index': 3,
        'delta': {'type': 'input_json_delta', 'partial_json': '{"group_by": "cat'},
      },
      {'type': 'content_block_stop', 'index': 3},
      ...end('tool_use'),
    ];
    final bytes = utf8.encode(sseText(events));
    final acc = ClaudeMessageAccumulator();
    await for (final e in parseSse(Stream.fromIterable([for (var i = 0; i < bytes.length; i += 3) bytes.sublist(i, min(i + 3, bytes.length))]))) {
      acc.add(e.event, e.data);
    }
    expect(acc.done, isTrue);
    expect(acc.stopReason, 'tool_use');
    expect(acc.content[0], {'type': 'thinking', 'thinking': '', 'signature': 'sig'});
    expect(acc.content[1]['text'], 'سلام دنیا');
    expect(acc.content[2]['input'], {'days': 30});
    // Input cut off in the middle: not run, sent back as an error.
    expect(acc.invalidInput, {'t2': '{"group_by": "cat'});
    expect(acc.message['usage'], {'input_tokens': 100, 'output_tokens': 12});
  });

  test("after another model took over, the first one's thinking and tool calls before the switch are left out", () {
    final content = <Map<String, dynamic>>[
      {'type': 'thinking', 'thinking': '', 'signature': 'a'},
      {'type': 'text', 'text': 'Part'},
      {'type': 'server_tool_use', 'id': 's1', 'name': 'web_search', 'input': <String, dynamic>{}},
      {'type': 'web_search_tool_result', 'tool_use_id': 's1', 'content': <dynamic>[]},
      {'type': 'server_tool_use', 'id': 's2', 'name': 'web_search', 'input': <String, dynamic>{}},
      {'type': 'tool_use', 'id': 't1', 'name': 'get_totals', 'input': <String, dynamic>{}},
      {
        'type': 'fallback',
        'from': {'model': 'claude-opus-5-5'},
        'to': {'model': 'claude-opus-4-8'},
      },
      {'type': 'thinking', 'thinking': '', 'signature': 'b'},
      {'type': 'text', 'text': 'rest'},
    ];
    expect(contentToEcho(content).map((b) => b['type']), ['text', 'server_tool_use', 'web_search_tool_result', 'fallback', 'thinking', 'text']);
    final plain = <Map<String, dynamic>>[
      {'type': 'text', 'text': 'x'},
    ];
    expect(identical(contentToEcho(plain), plain), isTrue);
  });

  test('the summary: accounts, months, budgets, goals and installments', () async {
    final s = financialSummary(await FinanceData.load());
    expect(s, contains('The app uses the Jalali (Solar Hijri) calendar'));
    expect(s, contains('Totals are in IRT (Toman; 1 Toman = 10 Rial)'));
    // 5M + 4 salaries - groceries - dinner - 3 installments - the transfer.
    expect(s, contains('- حساب اصلی (bank account): 105,000,000 IRT'));
    expect(s, contains('- Euro savings (savings): 190.00 EUR ≈ 11,400,000 IRT'));
    expect(s, contains('All accounts together: 116,400,000 IRT'));
    expect(s, contains('Month by month'));
    expect(RegExp(r'^- \d{4}-\d{2} \w+ \(\S+\)', multiLine: true).allMatches(s).length, greaterThanOrEqualTo(4));
    expect(s, contains('Monthly budget goals'));
    expect(s, contains('- لپ‌تاپ: saved 10,000,000 of 60,000,000 (17%)'));
    expect(s, contains('payment 3 of 12 made, 9 left (36,000,000 IRT still to pay)'));
    expect(s, isNot(contains('انتقال بین حساب‌ها')));
  });

  test('the tools: shops, receipt items, either calendar, totals and what is coming', () async {
    final d = await FinanceData.load();
    // Arabic Yeh for the Persian one, a word from the receipt.
    expect(runAssistantTool('find_transactions', {'text': 'هايپراستار'}, d), allOf(contains('1 transaction matches'), contains('shop: هایپراستار')));
    expect(runAssistantTool('find_transactions', {'text': 'شير', 'include_items': true}, d), contains('items: شیر 200,000, نان 50,000'));
    // A Jalali day, in Persian digits.
    final j = gregorianToJalali(day(-1).year, day(-1).month, day(-1).day);
    final jalali = persianDigitsFa('${j[0]}/${j[1]}/${j[2]}');
    expect(runAssistantTool('find_transactions', {'from': jalali, 'to': jalali}, d), contains('هایپراستار'));
    // A category takes in its subcategories.
    expect(runAssistantTool('find_transactions', {'category': 'خوراک و خواربار'}, d), contains('2 transactions match'));
    // Money moved between own accounts isn't income.
    final transferDay = {'from': isoDay(day(-3)), 'to': isoDay(day(-3)), 'account': 'Euro savings'};
    expect(runAssistantTool('find_transactions', transferDay, d), contains('0 transactions match'));
    expect(runAssistantTool('find_transactions', {...transferDay, 'include_transfers': true}, d), contains('1 transaction matches'));

    final from = isoDay(calendarMonthOf(DateTime.now(), -3).start);
    final byCategory = runAssistantTool('get_totals', {'group_by': 'category', 'from': from}, d);
    expect(byCategory, contains('- اقساط و وام: 12,000,000'));
    expect(byCategory, contains('- خوراک و خواربار: 2,000,000'));
    expect(byCategory, contains('- تفریح: 600,000')); // 10 euros at the account's rate
    expect(byCategory, isNot(contains('انتقال')));
    final byMonth = runAssistantTool('get_totals', {'group_by': 'month', 'type': 'income', 'from': from}, d);
    expect(RegExp(r'^- \d{4}-\d{2} .*: 30,000,000', multiLine: true).allMatches(byMonth), hasLength(4));

    final coming = runAssistantTool('get_upcoming_payments', {'days': 70}, d);
    expect(coming, contains('payment 4 of 12'));
    expect(coming, contains('حقوق'));

    // Calls it got wrong come back saying what there is.
    expect(
      () => runAssistantTool('find_transactions', {'category': 'xyz'}, d),
      throwsA(isA<AssistantToolError>().having((e) => e.message, 'message', contains('خوراک و خواربار'))),
    );
    expect(() => runAssistantTool('find_transactions', {'from': 'yesterday'}, d), throwsA(isA<AssistantToolError>()));
    expect(() => runAssistantTool('get_totals', {'group_by': 'year'}, d), throwsA(isA<AssistantToolError>()));
    expect(() => runAssistantTool('nope', {}, d), throwsA(isA<AssistantToolError>()));
  });

  test('a question: the tools run here, the chat is kept and only ever grows', () async {
    fake.replies.addAll([
      () => sse(toolCall('toolu_1', 'get_totals', '{"group_by": "category"}')),
      () => sse(answer('**خوراک** بیشترین هزینه‌ی شماست.')),
    ]);
    final chat = AssistantChat();
    await chat.load();
    await chat.send('هزینه‌هایم را تحلیل کن');
    expect(chat.error, isNull);
    expect(fake.requests, hasLength(2));

    final first = fake.requests[0];
    expect(first.headers['x-api-key'], 'sk-test');
    expect(first.headers['anthropic-version'], kAnthropicVersion);
    expect(first.headers['anthropic-beta'], 'server-side-fallback-2026-07-01');
    final b1 = first.body;
    expect(b1['model'], 'claude-opus-5-5');
    expect(b1['stream'], isTrue);
    expect(b1['thinking'], {'type': 'adaptive'});
    expect(b1['output_config'], {'effort': 'high'});
    expect(b1['fallbacks'], 'default');
    expect(b1.containsKey('temperature'), isFalse);
    final tools = (b1['tools'] as List).cast<Map>();
    expect(tools.map((t) => t['name']), ['find_transactions', 'get_totals', 'get_upcoming_payments', 'get_financial_overview', 'web_search']);
    expect(tools.where((t) => t['name'] != 'web_search').every((t) => t['eager_input_streaming'] == true), isTrue);
    expect(tools.last['type'], 'web_search_20260209');
    final system = (b1['system'] as List).cast<Map>();
    expect(system.first['text'], contains('Reply in the language the person writes in (Persian by default)'));
    expect(system.last['text'], contains('Data summary'));
    expect(system.last['cache_control'], {'type': 'ephemeral'});
    expect(((b1['messages'] as List).last['content'] as List).last['cache_control'], {'type': 'ephemeral'});

    // The second request: the same instructions and tools; the history grew
    // by the tool call (with Claude's thinking) and its result.
    final b2 = fake.requests[1].body;
    expect(jsonEncode(b2['system']), jsonEncode(b1['system']));
    expect(jsonEncode(b2['tools']), jsonEncode(b1['tools']));
    final m2 = b2['messages'] as List;
    expect(m2, hasLength(3));
    expect(m2[1]['content'][0], {'type': 'thinking', 'thinking': '', 'signature': 'sig'});
    expect(m2[1]['content'][1]['input'], {'group_by': 'category'});
    expect(m2[2]['content'][0]['tool_use_id'], 'toolu_1');
    expect(m2[2]['content'][0]['content'], contains('Totals of expenses'));
    expect(m2[2]['content'][0].containsKey('is_error'), isFalse);

    expect(chat.items.last.text, contains('بیشترین هزینه'));
    expect(chat.items.last.steps, [loc('جمع‌زدن درآمد و هزینه‌ها')]);
    final saved = await AssistantStore.load();
    expect(saved!.messages, hasLength(4));

    // New data, then a second question in the same chat (after a restart).
    await Store.saveTransactions([
      ...await Store.loadTransactions(),
      Transaction(id: 'new', type: TxType.expense, amount: 300000, categoryId: 'e_health', accountId: 'default', date: day(0)),
    ]);
    fake.replies.add(() => sse(answer('بله.')));
    final again = AssistantChat();
    await again.load();
    await again.send('و بعد؟');
    final b3 = fake.requests[2].body;
    expect(jsonEncode(b3['system']), jsonEncode(b1['system']));
    expect(jsonEncode(b3['tools']), jsonEncode(b1['tools']));
    final m3 = b3['messages'] as List;
    // What was sent before goes again unchanged (only the cache mark moved).
    expect(jsonEncode(m3.take(4).toList()), jsonEncode(saved.messages));
    final note = (m3[4]['content'] as List).first['text'] as String;
    expect(note, startsWith('<app_note>'));
    expect(note, contains('get_financial_overview'));
    expect((m3[4]['content'] as List).last['text'], 'و بعد؟');
    expect(again.items.where((i) => i.fromUser).map((i) => i.text), ['هزینه‌هایم را تحلیل کن', 'و بعد؟']);
    expect((await AssistantStore.load())!.messages, hasLength(6));
  });

  test('a tool call with broken input is not run; Claude hears why', () async {
    fake.replies.addAll([
      () => sse(toolCall('toolu_1', 'get_totals', '{"group_by": "categ')),
      () => sse(answer('ببخشید.')),
    ]);
    final chat = AssistantChat();
    await chat.send('سلام');
    final result = (fake.requests[1].body['messages'] as List)[2]['content'][0] as Map;
    expect(result['is_error'], isTrue);
    expect(jsonDecode(result['content'] as String), {'INVALID_JSON': '{"group_by": "categ'});
  });

  test('a gateway or model that rejects the newer options: asked again with the basic ones', () async {
    fake.replies.addAll([
      () => apiError(400, 'invalid_request_error', 'fallbacks: Extra inputs are not permitted'),
      () => sse(answer('سلام')),
    ]);
    final chat = AssistantChat();
    await chat.send('سلام');
    expect(chat.error, isNull);
    final again = fake.requests[1];
    expect(again.body.containsKey('fallbacks'), isFalse);
    expect(again.body.containsKey('thinking'), isFalse);
    expect(again.body.containsKey('output_config'), isFalse);
    expect(again.headers.containsKey('anthropic-beta'), isFalse);
    final tools = (again.body['tools'] as List).cast<Map>();
    expect(tools.any((t) => t['name'] == 'web_search' || t.containsKey('eager_input_streaming')), isFalse);
    expect((again.body['system'] as List).first['text'], contains('no live market data'));
    // The chat goes on with them.
    expect((await AssistantStore.load())!.profile.hasExtras, isFalse);
  });

  test('errors are said plainly; the question stays, nothing half-answered is kept', () async {
    final chat = AssistantChat();
    fake.replies.add(() => apiError(401, 'authentication_error', 'invalid x-api-key'));
    await chat.send('سلام');
    expect(chat.error!.message, contains('کلید API'));
    expect(chat.question, 'سلام');
    expect(await AssistantStore.load(), isNull);

    // Busy: tried again after a pause.
    fake.replies.addAll([() => apiError(529, 'overloaded_error', 'Overloaded'), () => sse(answer('سلام!'))]);
    await chat.send('سلام');
    expect(chat.error, isNull);
    expect(chat.question, isNull);
    expect(chat.items.last.text, 'سلام!');

    // Declined: said so, and not kept.
    fake.replies.add(() => sse([
          start(),
          {
            'type': 'content_block_start',
            'index': 0,
            'content_block': {'type': 'text', 'text': ''},
          },
          ...end('refusal'),
        ]));
    await chat.send('؟');
    expect(chat.error!.message, contains('پاسخ نداد'));
    expect((await AssistantStore.load())!.messages, hasLength(2));

    // The connection drops in the middle of every try.
    fake.replies.addAll([for (var i = 0; i < 3; i++) () => sse([start(), ...thinking(0)])]);
    await chat.send('؟');
    expect(chat.error!.message, contains('نیمه‌کاره'));
    expect((await AssistantStore.load())!.messages, hasLength(2));
  });

  test('without a key nothing is sent', () async {
    await seed(key: '');
    final chat = AssistantChat();
    await chat.send('سلام');
    expect(chat.error!.message, contains('کلید API'));
    expect(fake.requests, isEmpty);
  });

  test('the menu has the assistant outside Cafe Bazaar only', () {
    expect(appMenuEntries().any((m) => m.index == 25), !kBazaar);
  });

  testWidgets('the screen: suggestions, then the answer as Markdown', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    fake.replies.add(() => sse(answer('## خلاصه\n- **خوراک**: بیشترین هزینه\n1. صرفه‌جویی در رستوران')));
    await tester.pumpWidget(const MaterialApp(home: FinanceAssistantScreen()));
    await pumpFor(tester);
    expect(find.text(loc('از Claude درباره‌ی پول‌تان بپرسید')), findsOneWidget);
    await tester.tap(find.text(loc('کجا می‌توانم صرفه‌جویی کنم؟')));
    await pumpFor(tester);
    expect(fake.requests, hasLength(1));
    expect(find.text(loc('کجا می‌توانم صرفه‌جویی کنم؟')), findsOneWidget); // the question
    expect(find.textContaining('خلاصه', findRichText: true), findsOneWidget);
    expect(find.textContaining('بیشترین هزینه', findRichText: true), findsOneWidget);
    expect(find.text('•'), findsOneWidget);
    expect(find.byTooltip(loc('کپی پاسخ')), findsOneWidget);
    expect(find.byTooltip(loc('گفتگوی تازه')), findsOneWidget);
  });

  testWidgets('the screen without a key asks for one', (tester) async {
    await seed(key: '');
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const MaterialApp(home: FinanceAssistantScreen()));
    await pumpFor(tester);
    expect(find.text(loc('وارد کردن کلید')), findsOneWidget);
    await tester.tap(find.text(loc('وارد کردن کلید')));
    await pumpFor(tester);
    expect(find.byType(AssistantSettingsScreen), findsOneWidget);
    // Without any key, Gemini (whose key is free) comes first.
    await tester.enterText(find.widgetWithText(TextField, 'Gemini API Key'), 'g-new');
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    var saved = await AssistantSettings.load();
    expect([saved.provider, saved.geminiKey], [AssistantProvider.gemini, 'g-new']);
    // Or Claude.
    await tester.tap(find.text('Claude').first);
    await pumpFor(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Claude API Key'), 'sk-new');
    await tester.tap(find.text(tr('save')));
    await pumpFor(tester);
    saved = await AssistantSettings.load();
    expect([saved.provider, saved.claudeKey, saved.geminiKey], [AssistantProvider.claude, 'sk-new', 'g-new']);
  });

  test("the tools in Gemini's schema dialect", () {
    final declarations = geminiFunctionDeclarations();
    expect(declarations.map((d) => d['name']), ['find_transactions', 'get_totals', 'get_upcoming_payments', 'get_financial_overview']);
    final totals = declarations[1]['parameters'] as Map;
    expect(totals['type'], 'OBJECT');
    expect(totals['required'], ['group_by']);
    expect(totals['properties']['group_by'], allOf(containsPair('type', 'STRING'), containsPair('format', 'enum')));
    expect(totals['properties']['limit']['type'], 'INTEGER');
    expect(declarations[3].containsKey('parameters'), isFalse);
  });

  test('Gemini: a tool call runs here; its thought signatures go back as they came', () async {
    await useGemini();
    fake.replies.addAll([
      () => geminiSse([
            chunk([
              {
                'functionCall': {
                  'name': 'get_totals',
                  'args': {'group_by': 'category'},
                },
                'thoughtSignature': 'sig-1',
              },
            ], finish: 'STOP'),
          ]),
      () => geminiSse([
            chunk([
              {'text': 'خوراک '},
            ]),
            chunk([
              {'text': 'بیشترین است.'},
            ]),
            chunk([
              {'text': '', 'thoughtSignature': 'sig-2'},
            ], finish: 'STOP'),
          ]),
    ]);
    final chat = AssistantChat();
    await chat.send('هزینه‌هایم کجا می‌رود؟');
    expect(chat.error, isNull);
    final first = fake.requests[0];
    expect(first.url.path, '/v1beta/models/gemini-test:streamGenerateContent');
    expect(first.url.queryParameters['alt'], 'sse');
    expect(first.headers['x-goog-api-key'], 'g-key');
    final b1 = first.body;
    final system = (b1['systemInstruction'] as Map)['parts'] as List;
    expect(system.first['text'], contains('no live market data'));
    expect(system.last['text'], contains('Data summary'));
    expect(((b1['tools'] as List).single as Map)['functionDeclarations'], hasLength(4));
    expect(b1['contents'], [
      {
        'role': 'user',
        'parts': [
          {'text': 'هزینه‌هایم کجا می‌رود؟'},
        ],
      },
    ]);
    final b2 = fake.requests[1].body;
    expect(jsonEncode(b2['systemInstruction']), jsonEncode(b1['systemInstruction']));
    final contents = b2['contents'] as List;
    expect(contents[1], {
      'role': 'model',
      'parts': [
        {
          'functionCall': {
            'name': 'get_totals',
            'args': {'group_by': 'category'},
          },
          'thoughtSignature': 'sig-1',
        },
      ],
    });
    final response = ((contents[2]['parts'] as List).single as Map)['functionResponse'] as Map;
    expect(response['name'], 'get_totals');
    expect(response['response']['result'], contains('Totals of expenses'));
    expect(chat.items.last.text, 'خوراک بیشترین است.');
    expect(chat.items.last.steps, [loc('جمع‌زدن درآمد و هزینه‌ها')]);
    final saved = (await AssistantStore.load())!;
    expect(saved.provider, AssistantProvider.gemini);
    expect(saved.messages, hasLength(4));
    expect((saved.messages[3]['parts'] as List).last, {'text': '', 'thoughtSignature': 'sig-2'});
  });

  test('Gemini: the app picks the model; one that is gone makes way, then the chat keeps its model', () async {
    await useGemini(model: '');
    // The models this key can use, as remembered from Google's list.
    final sp = await SharedPreferences.getInstance();
    await sp.setString(
      'gemini_models_cache',
      jsonEncode({
        'key': sha256.convert(utf8.encode('g-key')).toString().substring(0, 16),
        'at': DateTime.now().toIso8601String(),
        'models': ['gemini-9-flash-lite', 'gemini-9-flash', 'gemma-3-27b-it'],
      }),
    );
    fake.replies.addAll([
      () => geminiError(404, 'NOT_FOUND', 'models/gemini-9-flash is not found'),
      () => geminiSse([
            chunk([
              {'text': 'سلام'},
            ], finish: 'STOP'),
          ]),
      () => geminiSse([
            chunk([
              {'text': 'دوباره سلام'},
            ], finish: 'STOP'),
          ]),
    ]);
    final chat = AssistantChat();
    await chat.send('سلام');
    expect(chat.error, isNull);
    // Flash before Flash-Lite, no Gemma.
    expect(fake.requests.map((r) => r.url.pathSegments.last), ['gemini-9-flash:streamGenerateContent', 'gemini-9-flash-lite:streamGenerateContent']);
    expect((await AssistantStore.load())!.profile.model, 'gemini-9-flash-lite');
    await chat.send('باز هم');
    expect(fake.requests.last.url.pathSegments.last, 'gemini-9-flash-lite:streamGenerateContent');
  });

  test('Gemini: errors are said plainly; a full minute is waited out', () async {
    await useGemini();
    final chat = AssistantChat();
    fake.replies.add(() => geminiError(400, 'FAILED_PRECONDITION', 'User location is not supported for the API use.'));
    await chat.send('سلام');
    expect(chat.error!.message, contains('تغییر IP'));

    fake.replies.addAll([
      () => geminiQuota(perDay: false),
      () => geminiSse([
            chunk([
              {'text': 'سلام!'},
            ], finish: 'STOP'),
          ]),
    ]);
    await chat.send('سلام');
    expect(chat.error, isNull);
    expect(chat.items.last.text, 'سلام!');

    fake.replies.add(() => geminiQuota(perDay: true));
    await chat.send('؟');
    expect(chat.error!.message, contains('روزانه'));

    fake.replies.add(() => geminiSse([
          {
            'promptFeedback': {'blockReason': 'SAFETY'},
          },
        ]));
    await chat.send('؟');
    expect(chat.error!.message, contains('پاسخ نداد'));
    expect((await AssistantStore.load())!.messages, hasLength(2));
  });

  test("Gemini's messages are shown like Claude's", () {
    final items = assistantChatItems([
      {
        'role': 'user',
        'parts': [
          {'text': '<app_note> the data changed </app_note>'},
          {'text': 'سوال'},
        ],
      },
      {
        'role': 'model',
        'parts': [
          {
            'functionCall': {'name': 'find_transactions', 'args': <String, dynamic>{}},
            'thoughtSignature': 's',
          },
        ],
      },
      {
        'role': 'user',
        'parts': [
          {
            'functionResponse': {
              'name': 'find_transactions',
              'response': {'result': '...'},
            },
          },
        ],
      },
      {
        'role': 'model',
        'parts': [
          {'text': 'thinking it over', 'thought': true},
          {'text': 'جواب '},
          {'text': 'کامل'},
        ],
      },
    ]);
    expect(items.map((i) => (i.fromUser, i.text)), [(true, 'سوال'), (false, 'جواب کامل')]);
    expect(items.last.steps, [loc('جستجوی تراکنش‌ها')]);
  });
}

/// [s] in Persian digits (whatever the app language).
String persianDigitsFa(String s) => s.replaceAllMapped(RegExp('[0-9]'), (m) => '۰۱۲۳۴۵۶۷۸۹'[int.parse(m[0]!)]);
