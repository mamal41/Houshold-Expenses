// The financial assistant: a chat with Claude or Gemini inside the app. The
// model gets a summary of the person's data with every chat and looks up
// details with tools that run here on the device (assistant_data.dart);
// the person's own API key pays for it. Only in the versions outside Cafe
// Bazaar (GitHub Android and Windows).
//
// Requests go straight to Anthropic's Messages API or Google's Gemini API
// (there is no Dart SDK for either), streamed. A chat stays with the
// service it started with; its system prompt, tools and request options
// stay fixed and its history only ever grows - what both APIs need to keep
// the model's earlier reasoning valid (Claude's thinking blocks, Gemini's
// thought signatures), and what keeps the prompt cache warm.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'main.dart';

// ---------------------------------------------------------------- settings

/// The AI service the assistant talks to.
enum AssistantProvider {
  claude('Claude', 'Anthropic'),
  gemini('Gemini', 'Google');

  const AssistantProvider(this.label, this.company);
  final String label;

  /// Who runs it: where the data goes.
  final String company;
}

/// The assistant's settings. The keys (and Claude's address) are the same
/// as in the AI settings; the service, the models and web search are the
/// assistant's own.
class AssistantSettings {
  const AssistantSettings({
    this.provider = AssistantProvider.claude,
    this.claudeKey = '',
    this.model = AiConfig.defaultClaudeModel,
    this.baseUrl = AiConfig.defaultClaudeUrl,
    this.webSearch = true,
    this.geminiKey = '',
    this.geminiModel = '',
  });

  final AssistantProvider provider;
  final String claudeKey;

  /// The Claude model.
  final String model;
  final String baseUrl;

  /// Claude may search the web (current prices, rates and news).
  final bool webSearch;
  final String geminiKey;

  /// The Gemini model; empty: the best one the key can use.
  final String geminiModel;

  /// The key of service [p] (the chosen one without it).
  String keyFor([AssistantProvider? p]) => (p ?? provider) == AssistantProvider.claude ? claudeKey : geminiKey;

  static const _providerKey = 'assistant_provider';
  static const _modelKey = 'assistant_model';
  static const _webSearchKey = 'assistant_web_search';
  static const _geminiModelKey = 'assistant_gemini_model';

  static Future<AssistantSettings> load() async {
    final ai = await Store.loadAiConfig();
    final sp = await SharedPreferences.getInstance();
    final model = sp.getString(_modelKey)?.trim() ?? '';
    final chosen = AssistantProvider.values.where((p) => p.name == sp.getString(_providerKey)).firstOrNull;
    return AssistantSettings(
      // Not chosen yet: Claude with a key for it, otherwise Gemini (whose
      // key is free).
      provider: chosen ?? (ai.claudeKey.isNotEmpty ? AssistantProvider.claude : AssistantProvider.gemini),
      claudeKey: ai.claudeKey,
      model: model.isEmpty ? AiConfig.defaultClaudeModel : model,
      baseUrl: ai.claudeBaseUrl,
      webSearch: sp.getBool(_webSearchKey) ?? true,
      geminiKey: ai.geminiKey,
      geminiModel: sp.getString(_geminiModelKey)?.trim() ?? '',
    );
  }

  Future<void> save() async {
    final ai = await Store.loadAiConfig();
    await Store.saveAiConfig(AiConfig(
      provider: ai.provider,
      geminiKey: geminiKey.replaceAll(RegExp(r'\s'), ''),
      openAiKey: ai.openAiKey,
      openAiBaseUrl: ai.openAiBaseUrl,
      openAiModel: ai.openAiModel,
      claudeKey: claudeKey.replaceAll(RegExp(r'\s'), ''),
      claudeModel: ai.claudeModel,
      claudeBaseUrl: baseUrl.trim().isEmpty ? AiConfig.defaultClaudeUrl : baseUrl.trim(),
    ));
    final sp = await SharedPreferences.getInstance();
    await sp.setString(_providerKey, provider.name);
    await sp.setString(_modelKey, model.trim().isEmpty ? AiConfig.defaultClaudeModel : model.trim());
    await sp.setBool(_webSearchKey, webSearch);
    await sp.setString(_geminiModelKey, geminiModel.trim());
  }
}

// ---------------------------------------------------------------- models

/// What a Claude model takes, worked out from its name. A name that isn't
/// recognized gets none of the newer request options.
class ClaudeModelInfo {
  const ClaudeModelInfo(this.id, this.family, this.version);

  factory ClaudeModelInfo.of(String id) {
    final m = RegExp(r'^claude-(opus|sonnet|haiku|fable|mythos)-(\d+)(?:-(\d))?(?=$|[-@\[])').firstMatch(id.trim());
    if (m == null) return ClaudeModelInfo(id.trim(), '', 0);
    return ClaudeModelInfo(id.trim(), m[1]!, int.parse(m[2]!) + (m[3] == null ? 0 : int.parse(m[3]!) / 10));
  }

  final String id;

  /// opus, sonnet, haiku, fable or mythos ('' when not recognized).
  final String family;
  final double version;

  bool get known => family.isNotEmpty;

  /// Adaptive thinking, and the effort setting with it.
  bool get adaptiveThinking =>
      family == 'fable' || family == 'mythos' || ((family == 'opus' || family == 'sonnet') && version >= 4.6) || (family == 'haiku' && version >= 5);

  /// The web search tool that filters its results before reading them.
  bool get filteredWebSearch => family == 'fable' || family == 'mythos' || ((family == 'opus' || family == 'sonnet') && version >= 4.6);

  /// Another model answers when this one declines (a refusal).
  bool get serverFallbacks => const {'claude-fable-5-2', 'claude-fable-5-1', 'claude-opus-5-5', 'claude-opus-5', 'claude-sonnet-5-5'}.contains(id);
}

/// The request options of a chat, fixed when it starts.
class AssistantProfile {
  const AssistantProfile({
    required this.model,
    this.thinking = false,
    this.effort = false,
    this.fallbacks = false,
    this.eagerInput = false,
    this.webSearch,
    this.maxTokens = 8192,
  });

  factory AssistantProfile.forModel(String model, {required bool webSearch, required bool official}) {
    final info = ClaudeModelInfo.of(model);
    return AssistantProfile(
      model: info.id,
      thinking: info.adaptiveThinking,
      effort: info.adaptiveThinking,
      // A gateway in front of Claude may not take these.
      fallbacks: official && info.serverFallbacks,
      eagerInput: official,
      webSearch: webSearch ? (info.filteredWebSearch ? 'web_search_20260209' : 'web_search_20250305') : null,
      maxTokens: info.known ? 32000 : 8192,
    );
  }

  final String model;
  final bool thinking;
  final bool effort;
  final bool fallbacks;
  final bool eagerInput;

  /// The web search tool's type, null without web search.
  final String? webSearch;
  final int maxTokens;

  /// Whether any option beyond the basic request is used.
  bool get hasExtras => thinking || effort || fallbacks || eagerInput || webSearch != null;

  /// Only what every Claude model and gateway takes.
  AssistantProfile get basic => AssistantProfile(model: model);

  List<Map<String, dynamic>> tools() => [
        ...assistantToolDefinitions(eagerInput: eagerInput),
        if (webSearch != null) {'type': webSearch, 'name': 'web_search', 'max_uses': 5},
      ];

  Map<String, String> headers(String key) => {
        'x-api-key': key,
        'anthropic-version': kAnthropicVersion,
        'content-type': 'application/json',
        if (fallbacks) 'anthropic-beta': 'server-side-fallback-2026-07-01',
      };

  Map<String, dynamic> toJson() => {
        'model': model,
        'thinking': thinking,
        'effort': effort,
        'fallbacks': fallbacks,
        'eagerInput': eagerInput,
        'webSearch': webSearch,
        'maxTokens': maxTokens,
      };

  factory AssistantProfile.fromJson(Map<String, dynamic> j) => AssistantProfile(
        model: j['model'] as String,
        thinking: j['thinking'] == true,
        effort: j['effort'] == true,
        fallbacks: j['fallbacks'] == true,
        eagerInput: j['eagerInput'] == true,
        webSearch: j['webSearch'] as String?,
        maxTokens: (j['maxTokens'] as num?)?.toInt() ?? 8192,
      );
}

// ---------------------------------------------------------------- the chat

/// The instructions Claude gets at the start of every chat.
String assistantSystemPrompt({required String currency, required bool webSearch}) {
  final language = switch (currentLanguage.value) {
    AppLanguage.fa => 'Persian',
    AppLanguage.en => 'English',
    AppLanguage.de => 'German',
  };
  final calendar = currentCalendarSystem.value == CalendarSystem.jalali ? 'Jalali (Solar Hijri)' : 'Gregorian';
  final money = switch (currency) {
    'IRT' => 'Toman',
    'IRR' => 'Rial',
    _ => currency,
  };
  final market = webSearch
      ? 'Search the web for current prices, rates and news when the answer depends on them, and say what the figures are based on.'
      : 'You have no live market data, so say so when current prices or rates matter.';
  return 'You are the financial assistant built into a personal and household finance app. You are talking with the app\'s owner '
      'about their own money. Below is a summary of their data from the app; the tools look up anything more detailed (single '
      'transactions, totals by category, shop, account or period, upcoming payments). The tools run on their device and read the '
      'same data the app shows.\n\n'
      'Base what you say on their data: look things up with the tools instead of estimating, and say so when the data can\'t answer '
      'something (a short history, spending without categories, income that was never recorded). When it helps with the question, '
      'point out what stands out: an unusual month, a category that keeps growing, installments that end soon, a goal that is off pace.\n\n'
      'Write for a phone screen. Answer the question first and keep it short: short paragraphs or lists, key figures in bold, no '
      'tables. Reply in the language the person writes in ($language by default). Give amounts in $money with thousands separators, '
      'and dates in the $calendar calendar.\n\n'
      'For saving and investment questions, start from their situation: emergency savings, debts and installments, the monthly '
      'surplus, goals and time horizon. Then discuss the options that fit, with their risks and trade-offs, and give a clear, '
      'reasoned view of what suits them. Be honest about uncertainty: don\'t promise returns, and don\'t present guesses about '
      'prices, interest rates or inflation as facts. $market You are not a licensed financial adviser; mention it briefly when you '
      'give an investment view, without lecturing.';
}

String _hashOf(String text) => sha1.convert(utf8.encode(text)).toString();

/// One chat with Claude, as it is saved and sent.
class AssistantConversation {
  AssistantConversation({
    this.provider = AssistantProvider.claude,
    required this.profile,
    required this.system,
    required this.tools,
    required this.messages,
    required this.summaryHash,
    required this.started,
  });

  /// Starts a chat: the instructions, the data summary and the tools are
  /// fixed from here on.
  factory AssistantConversation.start(AssistantSettings settings, FinanceData data, String summary) {
    if (settings.provider == AssistantProvider.gemini) {
      return AssistantConversation(
        provider: AssistantProvider.gemini,
        // Left to the app, the model is settled by the first answer.
        profile: AssistantProfile(model: settings.geminiModel),
        system: [
          {'text': assistantSystemPrompt(currency: data.currency, webSearch: false)},
          {'text': summary},
        ],
        tools: [
          {'functionDeclarations': geminiFunctionDeclarations()},
        ],
        messages: [],
        summaryHash: _hashOf(summary),
        started: DateTime.now(),
      );
    }
    final profile = AssistantProfile.forModel(settings.model, webSearch: settings.webSearch, official: isOfficialClaudeUrl(settings.baseUrl));
    return AssistantConversation(
      profile: profile,
      system: [
        {'type': 'text', 'text': assistantSystemPrompt(currency: data.currency, webSearch: profile.webSearch != null)},
        {
          'type': 'text',
          'text': summary,
          'cache_control': {'type': 'ephemeral'},
        },
      ],
      tools: profile.tools(),
      messages: [],
      summaryHash: _hashOf(summary),
      started: DateTime.now(),
    );
  }

  static const formatVersion = 1;

  /// The service the chat is with (for good).
  final AssistantProvider provider;
  AssistantProfile profile;
  List<Map<String, dynamic>> system;
  List<Map<String, dynamic>> tools;

  /// The chat so far, as sent to the API: only ever added to.
  List<Map<String, dynamic>> messages;

  /// The data summary Claude knows (the first, or the last one an app note
  /// pointed it to).
  String summaryHash;
  final DateTime started;

  /// Falls back to the basic request options (a model or gateway that
  /// doesn't take the newer ones) - only before the first answer.
  void useBasicOptions(String currency) {
    assert(messages.isEmpty);
    profile = profile.basic;
    tools = profile.tools();
    system = [
      {'type': 'text', 'text': assistantSystemPrompt(currency: currency, webSearch: false)},
      system.last,
    ];
  }

  /// The request for the next answer after [history].
  Map<String, dynamic> request(List<Map<String, dynamic>> history) => {
        'model': profile.model,
        'max_tokens': profile.maxTokens,
        'stream': true,
        'system': system,
        'tools': tools,
        'messages': _withCacheMark(history),
        if (profile.thinking) 'thinking': {'type': 'adaptive'},
        if (profile.effort) 'output_config': {'effort': 'high'},
        if (profile.fallbacks) 'fallbacks': 'default',
      };

  /// The request for Gemini's next answer after [history].
  Map<String, dynamic> geminiRequest(List<Map<String, dynamic>> history) => {
        'systemInstruction': {'parts': system},
        'contents': history,
        'tools': tools,
      };

  Map<String, dynamic> toJson() => {
        'v': formatVersion,
        'provider': provider.name,
        'profile': profile.toJson(),
        'system': system,
        'tools': tools,
        'messages': messages,
        'summaryHash': summaryHash,
        'started': started.toIso8601String(),
      };

  factory AssistantConversation.fromJson(Map<String, dynamic> j) {
    if (j['v'] != formatVersion) throw const FormatException('another format');
    List<Map<String, dynamic>> maps(Object? v) => [for (final e in v as List) Map<String, dynamic>.from(e as Map)];
    return AssistantConversation(
      provider: AssistantProvider.values.where((p) => p.name == j['provider']).firstOrNull ?? AssistantProvider.claude,
      profile: AssistantProfile.fromJson(Map<String, dynamic>.from(j['profile'] as Map)),
      system: maps(j['system']),
      tools: maps(j['tools']),
      messages: maps(j['messages']),
      summaryHash: j['summaryHash'] as String? ?? '',
      started: DateTime.tryParse('${j['started']}') ?? DateTime.now(),
    );
  }
}

/// [history] with the prompt cache marked at its end, so the next request
/// reads everything before it from the cache.
List<Map<String, dynamic>> _withCacheMark(List<Map<String, dynamic>> history) {
  if (history.isEmpty || history.last['role'] != 'user') return history;
  final content = history.last['content'];
  if (content is! List || content.isEmpty) return history;
  final blocks = [...content];
  blocks[blocks.length - 1] = {
    ...Map<String, dynamic>.from(blocks.last as Map),
    'cache_control': {'type': 'ephemeral'},
  };
  return [
    ...history.take(history.length - 1),
    {...history.last, 'content': blocks},
  ];
}

/// The saved chat.
class AssistantStore {
  static const _key = 'assistant_chat_v1';

  static Future<AssistantConversation?> load() async {
    final sp = await SharedPreferences.getInstance();
    final raw = sp.getString(_key);
    if (raw == null) return null;
    try {
      final c = AssistantConversation.fromJson(jsonDecode(raw) as Map<String, dynamic>);
      return c.messages.isEmpty ? null : c;
    } catch (_) {
      return null;
    }
  }

  static Future<void> save(AssistantConversation? c) async {
    final sp = await SharedPreferences.getInstance();
    if (c == null || c.messages.isEmpty) {
      await sp.remove(_key);
    } else {
      await sp.setString(_key, jsonEncode(c.toJson()));
    }
  }
}

// ---------------------------------------------------------------- streaming

/// Something that went wrong, in plain words, with the details for "more".
class AssistantException implements Exception {
  AssistantException(this.message, [this.detail = '']);
  final String message;
  final String detail;
  @override
  String toString() => message;
}

/// The API answered with an error status.
class ClaudeHttpError implements Exception {
  ClaudeHttpError(this.status, this.body, [this.headers = const {}]);
  final int status;
  final String body;
  final Map<String, String> headers;

  Map<String, dynamic>? get _error {
    try {
      final e = (jsonDecode(body) as Map)['error'];
      return e is Map ? Map<String, dynamic>.from(e) : null;
    } catch (_) {
      return null;
    }
  }

  String get type => '${_error?['type'] ?? ''}';
  String get message => '${_error?['message'] ?? body}';

  /// Worth trying again after a pause (busy, a server error).
  bool get retryable => headers['x-should-retry'] != 'false' && const {408, 409, 429, 500, 502, 503, 504, 529}.contains(status);

  @override
  String toString() => 'HTTP $status: $message';
}

/// The stream reported an error, or ended before the answer was complete.
class ClaudeStreamError implements Exception {
  ClaudeStreamError(this.type, this.message);
  final String type;
  final String message;
  bool get retryable => const {'overloaded_error', 'api_error', 'rate_limit_error', 'incomplete'}.contains(type);
  @override
  String toString() => '$type: $message';
}

typedef SseEvent = ({String event, String data});

/// The server-sent events of a streamed response.
Stream<SseEvent> parseSse(Stream<List<int>> bytes) async* {
  var event = '';
  final data = StringBuffer();
  var hasData = false;
  await for (final line in bytes.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.isEmpty) {
      if (hasData) yield (event: event.isEmpty ? 'message' : event, data: data.toString());
      event = '';
      data.clear();
      hasData = false;
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'event') {
      event = value;
    } else if (field == 'data') {
      if (hasData) data.write('\n');
      data.write(value);
      hasData = true;
    }
  }
  if (hasData) yield (event: event.isEmpty ? 'message' : event, data: data.toString());
}

/// Puts a streamed message back together from its events.
class ClaudeMessageAccumulator {
  ClaudeMessageAccumulator({this.onText, this.onBlockStart, this.onBlockStop});

  final void Function(String text)? onText;
  final void Function(Map<String, dynamic> block)? onBlockStart;
  final void Function(Map<String, dynamic> block)? onBlockStop;

  Map<String, dynamic> message = {};
  final _blocks = <int, Map<String, dynamic>>{};
  final _json = <int, StringBuffer>{};

  /// Tool calls whose input wasn't valid JSON: id -> what came.
  final invalidInput = <String, String>{};
  bool done = false;

  void add(String event, String data) {
    if (event == 'ping') return;
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final j = Map<String, dynamic>.from(decoded);
    final index = j['index'] is int ? j['index'] as int : -1;
    switch (j['type'] ?? event) {
      case 'message_start':
        message = Map<String, dynamic>.from(j['message'] as Map? ?? const {});
      case 'content_block_start':
        final block = Map<String, dynamic>.from(j['content_block'] as Map);
        _blocks[index] = block;
        onBlockStart?.call(block);
      case 'content_block_delta':
        final block = _blocks[index];
        final delta = j['delta'];
        if (block == null || delta is! Map) return;
        switch (delta['type']) {
          case 'text_delta':
            final text = '${delta['text'] ?? ''}';
            block['text'] = '${block['text'] ?? ''}$text';
            onText?.call(text);
          case 'thinking_delta':
            block['thinking'] = '${block['thinking'] ?? ''}${delta['thinking'] ?? ''}';
          case 'signature_delta':
            block['signature'] = '${block['signature'] ?? ''}${delta['signature'] ?? ''}';
          case 'input_json_delta':
            (_json[index] ??= StringBuffer()).write(delta['partial_json'] ?? '');
          case 'citations_delta':
            block['citations'] = [...(block['citations'] as List? ?? const []), delta['citation']];
        }
      case 'content_block_stop':
        final block = _blocks[index];
        if (block == null) return;
        final raw = _json.remove(index)?.toString();
        if (raw != null) {
          Object? input;
          try {
            input = raw.trim().isEmpty ? <String, dynamic>{} : jsonDecode(raw);
          } catch (_) {
            input = null;
          }
          if (input is Map) {
            block['input'] = Map<String, dynamic>.from(input);
          } else {
            invalidInput['${block['id']}'] = raw;
            block['input'] = <String, dynamic>{};
          }
        }
        onBlockStop?.call(block);
      case 'message_delta':
        final delta = j['delta'];
        if (delta is Map) message.addAll(Map<String, dynamic>.from(delta));
        final usage = j['usage'];
        if (usage is Map) message['usage'] = {...?(message['usage'] as Map?), ...usage};
      case 'message_stop':
        done = true;
      case 'error':
        final e = j['error'];
        throw ClaudeStreamError('${e is Map ? e['type'] : 'error'}', '${e is Map ? e['message'] : data}');
    }
  }

  /// The answer's blocks, in order.
  List<Map<String, dynamic>> get content => [for (final i in _blocks.keys.toList()..sort()) _blocks[i]!];

  String? get stopReason => message['stop_reason'] as String?;
}

/// Sends one streamed request; returns the finished message.
Future<ClaudeMessageAccumulator> streamClaudeMessage(
  http.Client client,
  Uri url,
  Map<String, String> headers,
  Map<String, dynamic> body, {
  void Function(String text)? onText,
  void Function(Map<String, dynamic> block)? onBlockStart,
  void Function(Map<String, dynamic> block)? onBlockStop,
}) async {
  final request = http.Request('POST', url)
    ..headers.addAll(headers)
    ..body = jsonEncode(body);
  final response = await client.send(request).timeout(const Duration(seconds: 90));
  if (response.statusCode != 200) {
    final raw = await response.stream.bytesToString().timeout(const Duration(seconds: 30), onTimeout: () => '');
    throw ClaudeHttpError(response.statusCode, raw, response.headers);
  }
  final acc = ClaudeMessageAccumulator(onText: onText, onBlockStart: onBlockStart, onBlockStop: onBlockStop);
  // A stream that goes quiet for this long has stopped (the API sends a
  // ping now and then while Claude thinks).
  await for (final e in parseSse(response.stream.timeout(const Duration(seconds: 300)))) {
    acc.add(e.event, e.data);
    if (acc.done) break;
  }
  if (!acc.done || acc.stopReason == null) throw ClaudeStreamError('incomplete', 'The answer stopped before it was complete.');
  return acc;
}

/// An answer as it goes back with the next request: as it came, except
/// that when another model took over part-way (after a refusal), the
/// first model's thinking and tool calls before the switch are left out,
/// as the API asks.
List<Map<String, dynamic>> contentToEcho(List<Map<String, dynamic>> content) {
  final cut = content.lastIndexWhere((b) => b['type'] == 'fallback');
  if (cut <= 0) return content;
  final results = {for (final b in content) if (b['tool_use_id'] != null) b['tool_use_id']};
  final serverCalls = {for (final b in content) if (b['type'] == 'server_tool_use') b['id']};
  return [
    for (var i = 0; i < content.length; i++)
      if (i >= cut ||
          content[i]['type'] == 'text' ||
          (content[i]['type'] == 'server_tool_use' && results.contains(content[i]['id'])) ||
          ('${content[i]['type']}'.endsWith('_tool_result') && serverCalls.contains(content[i]['tool_use_id'])))
        content[i],
  ];
}

// ---------------------------------------------------------------- Gemini

const geminiApiBase = 'https://generativelanguage.googleapis.com/v1beta';

/// The assistant's tools as Gemini takes them: its schema dialect (upper
/// case types, enums marked as such) and no parameters at all for a tool
/// without any.
List<Map<String, dynamic>> geminiFunctionDeclarations() => [
      for (final t in assistantToolDefinitions())
        {
          'name': t['name'],
          'description': t['description'],
          if (((t['input_schema'] as Map)['properties'] as Map).isNotEmpty) 'parameters': _geminiSchema(t['input_schema'] as Map),
        },
    ];

Map<String, dynamic> _geminiSchema(Map schema) => {
      'type': '${schema['type']}'.toUpperCase(),
      if (schema['description'] != null) 'description': schema['description'],
      if (schema['enum'] != null) ...{'format': 'enum', 'enum': schema['enum']},
      if (schema['properties'] is Map)
        'properties': {for (final e in (schema['properties'] as Map).entries) '${e.key}': _geminiSchema(e.value as Map)},
      if (schema['required'] is List) 'required': schema['required'],
    };

/// The Gemini models for the chat, best first: Flash before Flash-Lite (a
/// chat needs reasoning more than a big quota), no Gemma (no tools).
Future<List<String>> geminiChatModels(String key) async {
  final all = (await geminiModelsFor(key)).where((m) => m.startsWith('gemini-')).toList();
  final ordered = [...all.where((m) => !m.contains('lite')), ...all.where((m) => m.contains('lite'))];
  return ordered.isEmpty ? const ['gemini-flash-latest'] : ordered;
}

/// Gemini answered with an error status (or an error in the stream).
class GeminiHttpError implements Exception {
  GeminiHttpError(this.status, this.body);
  final int status;
  final String body;

  String get message {
    try {
      return '${((jsonDecode(body) as Map)['error'] as Map)['message']}';
    } catch (_) {
      return body;
    }
  }

  @override
  String toString() => 'HTTP $status: $body';
}

/// A Gemini answer that stopped before it was complete (or came empty).
class GeminiStreamCut implements Exception {
  GeminiStreamCut(this.what);
  final String what;
  @override
  String toString() => 'The answer was $what.';
}

/// Puts a streamed Gemini answer back together. Its parts are kept as they
/// came (not joined): they carry the thought signatures Gemini needs back.
class GeminiStreamAccumulator {
  GeminiStreamAccumulator({this.onText, this.onCall});

  final void Function(String text)? onText;
  final void Function(Map<String, dynamic> call)? onCall;
  final parts = <Map<String, dynamic>>[];
  String? finishReason;

  /// Why the question itself was refused, if it was.
  String? blockReason;

  void add(String data) {
    final Object? decoded;
    try {
      decoded = jsonDecode(data);
    } catch (_) {
      return;
    }
    if (decoded is! Map) return;
    final error = decoded['error'];
    if (error is Map) throw GeminiHttpError((error['code'] as num?)?.toInt() ?? 500, jsonEncode({'error': error}));
    final feedback = decoded['promptFeedback'];
    if (feedback is Map && feedback['blockReason'] != null) blockReason = '${feedback['blockReason']}';
    final candidates = decoded['candidates'];
    if (candidates is! List || candidates.isEmpty || candidates.first is! Map) return;
    final candidate = candidates.first as Map;
    final content = candidate['content'];
    if (content is Map) {
      for (final p in content['parts'] as List? ?? const []) {
        if (p is! Map) continue;
        final part = Map<String, dynamic>.from(p);
        parts.add(part);
        final text = part['text'];
        if (text is String && text.isNotEmpty && part['thought'] != true) onText?.call(text);
        if (part['functionCall'] is Map) onCall?.call(Map<String, dynamic>.from(part['functionCall'] as Map));
      }
    }
    if (candidate['finishReason'] != null) finishReason = '${candidate['finishReason']}';
  }

  bool get done => finishReason != null || blockReason != null;

  /// The answer's text (without the model's thoughts).
  String get text => parts.where((p) => p['text'] is String && p['thought'] != true).map((p) => p['text'] as String).join();

  /// The tool calls it asks for.
  List<Map<String, dynamic>> get calls => [
        for (final p in parts)
          if (p['functionCall'] is Map) Map<String, dynamic>.from(p['functionCall'] as Map),
      ];
}

/// Sends one streamed request to Gemini [model]; returns the finished answer.
Future<GeminiStreamAccumulator> streamGeminiMessage(
  http.Client client,
  String key,
  String model,
  Map<String, dynamic> body, {
  void Function(String text)? onText,
  void Function(Map<String, dynamic> call)? onCall,
}) async {
  final request = http.Request('POST', Uri.parse('$geminiApiBase/models/$model:streamGenerateContent?alt=sse'))
    // The key in the x-goog-api-key header, as Google documents.
    ..headers.addAll({'content-type': 'application/json', 'x-goog-api-key': key})
    ..body = jsonEncode(body);
  final response = await client.send(request).timeout(const Duration(seconds: 90));
  if (response.statusCode != 200) {
    final raw = await response.stream.bytesToString().timeout(const Duration(seconds: 30), onTimeout: () => '');
    throw GeminiHttpError(response.statusCode, raw);
  }
  final acc = GeminiStreamAccumulator(onText: onText, onCall: onCall);
  await for (final e in parseSse(response.stream.timeout(const Duration(seconds: 300)))) {
    acc.add(e.data);
  }
  if (!acc.done) throw GeminiStreamCut('cut off');
  return acc;
}

/// Asks Gemini one tiny question; returns the model that answered, or
/// throws an [AssistantException] saying why none did.
Future<String> testGeminiConnection(String key, String model) async {
  final client = assistantHttpClient();
  var tried = model;
  try {
    final models = model.isNotEmpty ? [model] : await geminiChatModels(key);
    Object? failure;
    for (final m in models) {
      tried = m;
      try {
        await streamGeminiMessage(client, key, m, {
          'contents': [
            {
              'role': 'user',
              'parts': [
                {'text': 'Reply with the single word OK.'},
              ],
            },
          ],
        });
        return m;
      } on GeminiHttpError catch (e) {
        failure = e;
        // Gone, or out of today's quota: the next model may still answer.
        if (e.status == 404 || (e.status == 429 && parseGeminiQuota(e.body).daily)) continue;
        rethrow;
      }
    }
    throw failure ?? GeminiStreamCut('empty');
  } catch (e) {
    throw geminiAssistantError(e, tried);
  } finally {
    client.close();
  }
}

/// What went wrong with Gemini, in plain words.
AssistantException geminiAssistantError(Object e, String model) {
  if (e is AssistantException) return e;
  final detail = '$e';
  if (e is GeminiHttpError) {
    final b = e.body;
    if (e.status == 401 || b.contains('API_KEY_INVALID') || b.contains('API key not valid')) {
      return AssistantException(loc('کلید API جمنای نامعتبر است. آن را در تنظیمات بررسی کنید.'), detail);
    }
    if (b.contains('location is not supported')) {
      return AssistantException(loc('Gemini از کشوری که اینترنت شما از آن وصل است در دسترس نیست. با ابزار تغییر IP دوباره امتحان کنید.'), detail);
    }
    if (e.status == 403) return AssistantException(loc('کلید API جمنای اجازه‌ی دسترسی ندارد (HTTP 403). آن را در تنظیمات بررسی کنید.'), detail);
    if (e.status == 404) return AssistantException(locf('مدل «{0}» پیدا نشد. نام مدل را در تنظیمات دستیار بررسی کنید.', [model]), detail);
    if (e.status == 429) {
      return parseGeminiQuota(b).daily
          ? AssistantException(loc('سهمیه‌ی رایگان روزانه‌ی Gemini برای امروز تمام شده. فردا دوباره امتحان کنید.'), detail)
          : AssistantException(
              loc('تعداد درخواست‌ها به Gemini در یک دقیقه از حد مجاز رایگان گذشت. حدود یک دقیقه صبر کنید و دوباره امتحان کنید (سهمیه‌ی روزانه تمام نشده).'),
              detail,
            );
    }
    if (e.status >= 500) return AssistantException(locf('سرورهای {0} الان شلوغ‌اند. چند لحظه بعد دوباره امتحان کنید.', ['Gemini']), detail);
    if (RegExp('token count|too long|exceeds', caseSensitive: false).hasMatch(e.message)) {
      return AssistantException(loc('این گفتگو خیلی طولانی شده است. گفتگوی تازه‌ای شروع کنید.'), detail);
    }
    return AssistantException(locf('{0} درخواست را نپذیرفت: {1}', ['Gemini', e.message]), detail);
  }
  if (e is GeminiStreamCut) return AssistantException(locf('پاسخ {0} نیمه‌کاره ماند. دوباره امتحان کنید.', ['Gemini']), detail);
  return _connectionError(e, 'Gemini');
}

/// A failure on the way (no answer, no connection), in plain words.
AssistantException _connectionError(Object e, String service) {
  final detail = '$e';
  if (e is TimeoutException) return AssistantException(locf('پاسخ {0} خیلی طول کشید. دوباره امتحان کنید.', [service]), detail);
  if (e is SocketException || e is http.ClientException || e is HandshakeException) {
    return AssistantException(
      locf('اتصال به {0} برقرار نشد. اینترنت (و اگر لازم است، ابزار تغییر IP) را بررسی کنید و دوباره امتحان کنید.', [service]),
      detail,
    );
  }
  return AssistantException(loc('خطایی پیش آمد. دوباره امتحان کنید.'), detail);
}

/// Makes the HTTP client for the assistant's requests (tests replace it).
http.Client Function() assistantHttpClient = http.Client.new;

/// Pauses before trying a busy or failed request again (tests shorten them).
List<Duration> assistantRetryPauses = const [Duration(seconds: 2), Duration(seconds: 6)];

// ---------------------------------------------------------------- what is shown

/// One message on the screen: a question, or an answer with what Claude
/// looked up for it and the web pages it used.
typedef AssistantChatItem = ({bool fromUser, String text, List<String> steps, List<String> sources});

const _appNoteStart = '<app_note>';

/// What a tool call is doing, for the screen (null for the steps the
/// server takes on its own, such as sorting search results).
String? assistantStepLabel(String tool, [Map<String, dynamic>? input]) => switch (tool) {
      'find_transactions' => loc('جستجوی تراکنش‌ها'),
      'get_totals' => loc('جمع‌زدن درآمد و هزینه‌ها'),
      'get_upcoming_payments' => loc('بررسی پرداخت‌های پیش رو'),
      'get_financial_overview' => loc('خواندن دوباره‌ی خلاصه‌ی اطلاعات'),
      'web_search' => input?['query'] is String ? locf('جستجو در اینترنت: {0}', ['${input!['query']}']) : loc('جستجو در اینترنت'),
      _ => null,
    };

/// The chat as it is shown: questions and answers (tool results, notes of
/// the app and the model's own thinking left out). Claude's messages have
/// content blocks, Gemini's have parts.
List<AssistantChatItem> assistantChatItems(List<Map<String, dynamic>> messages) {
  final items = <AssistantChatItem>[];
  final answer = <String>[];
  final steps = <String>[];
  final sources = <String>[];
  void flush() {
    final text = answer.where((t) => t.trim().isNotEmpty).join('\n\n').trim();
    if (text.isNotEmpty || steps.isNotEmpty) {
      items.add((fromUser: false, text: text, steps: [...steps], sources: [...sources]));
    }
    answer.clear();
    steps.clear();
    sources.clear();
  }

  bool isText(Map b) => b['type'] == 'text' || (b['type'] == null && b['text'] is String && b['thought'] != true);
  for (final m in messages) {
    final content = m['content'] ?? m['parts'];
    final blocks = content is List ? content.whereType<Map>().toList() : <Map>[];
    if (m['role'] == 'user') {
      final text = content is String
          ? content
          : blocks.where((b) => isText(b) && !'${b['text']}'.startsWith(_appNoteStart)).map((b) => '${b['text']}').join('\n');
      if (text.trim().isEmpty) continue; // tool results
      flush();
      items.add((fromUser: true, text: text.trim(), steps: const [], sources: const []));
      continue;
    }
    final parts = StringBuffer();
    for (final b in blocks) {
      final call = b['functionCall'];
      if (call is Map) {
        final label = assistantStepLabel('${call['name']}', call['args'] is Map ? Map<String, dynamic>.from(call['args'] as Map) : null);
        if (label != null && !steps.contains(label)) steps.add(label);
        continue;
      }
      if (b['type'] == null) {
        if (isText(b)) parts.write(b['text']);
        continue;
      }
      switch (b['type']) {
        case 'text':
          parts.write(b['text'] ?? '');
          for (final c in b['citations'] as List? ?? const []) {
            final host = c is Map ? Uri.tryParse('${c['url'] ?? ''}')?.host ?? '' : '';
            if (host.isNotEmpty && !sources.contains(host)) sources.add(host.replaceFirst(RegExp(r'^www\.'), ''));
          }
        case 'tool_use':
        case 'server_tool_use':
          final label = assistantStepLabel('${b['name']}', b['input'] is Map ? Map<String, dynamic>.from(b['input'] as Map) : null);
          if (label != null && !steps.contains(label)) steps.add(label);
      }
    }
    answer.add(parts.toString());
  }
  flush();
  return items;
}

// ---------------------------------------------------------------- the conversation's logic

/// The chat screen's state: the saved chat, and the answer being written.
class AssistantChat extends ChangeNotifier {
  AssistantConversation? conversation;
  bool loading = true;
  bool busy = false;

  /// Asked but not answered yet (or not answered because of [error]).
  String? question;

  /// The answer as it comes in.
  String live = '';

  /// What Claude is looking up for the answer being written.
  final steps = <String>[];
  AssistantException? error;

  /// The person stopped the answer being written.
  bool stopped = false;

  /// The last answer was cut off at the length limit.
  bool cutOff = false;

  /// What the answer is waiting for (Gemini's per-minute quota).
  String? waiting;

  http.Client? _client;
  bool _stopping = false;
  bool _disposed = false;
  Timer? _notifyTimer;
  List<AssistantChatItem>? _items;
  int _itemsFor = -1;

  List<AssistantChatItem> get items {
    final c = conversation;
    if (c == null) return const [];
    if (_items == null || _itemsFor != c.messages.length) {
      _items = assistantChatItems(c.messages);
      _itemsFor = c.messages.length;
    }
    return _items!;
  }

  /// Whether the chat has grown long (slower and dearer answers).
  bool get long => (conversation?.messages.length ?? 0) > 60;

  Future<void> load() async {
    conversation = await AssistantStore.load();
    loading = false;
    _changed();
  }

  /// Forgets the chat; the next question starts a new one.
  Future<void> startOver() async {
    stop();
    conversation = null;
    question = null;
    live = '';
    steps.clear();
    error = null;
    stopped = false;
    cutOff = false;
    await AssistantStore.save(null);
    _changed();
  }

  /// Stops the answer being written.
  void stop() {
    if (!busy) return;
    _stopping = true;
    _client?.close();
  }

  Future<void> send(String text) async {
    final asked = text.trim();
    if (asked.isEmpty || busy) return;
    busy = true;
    question = asked;
    live = '';
    steps.clear();
    error = null;
    waiting = null;
    stopped = false;
    cutOff = false;
    _stopping = false;
    _changed();
    final client = _client = assistantHttpClient();
    var settings = const AssistantSettings();
    var provider = AssistantProvider.claude;
    try {
      settings = await AssistantSettings.load();
      final data = await FinanceData.load();
      final summary = financialSummary(data);
      final current = conversation;
      // A chat stays with the service it started with.
      final chat = current == null || current.messages.isEmpty ? AssistantConversation.start(settings, data, summary) : current;
      provider = chat.provider;
      final key = settings.keyFor(provider);
      if (key.isEmpty) throw AssistantException(locf('کلید API سرویس {0} وارد نشده است.', [provider.label]));
      // The data or the day changed since the summary the model has: say
      // so, instead of changing what was sent before.
      final summaryHash = _hashOf(summary);
      final note = chat.messages.isNotEmpty && chat.summaryHash != summaryHash;
      final noteText = '$_appNoteStart The data in the app or the date has changed since the summary at the start of this chat '
          '(today is ${assistantDay(data.today)}). Call get_financial_overview for the current figures before relying '
          'on the summary.</app_note>';
      final history = [
        ...chat.messages,
        if (provider == AssistantProvider.gemini)
          {
            'role': 'user',
            'parts': [
              if (note) {'text': noteText},
              {'text': asked},
            ],
          }
        else
          {
            'role': 'user',
            'content': [
              if (note) {'type': 'text', 'text': noteText},
              {'type': 'text', 'text': asked},
            ],
          },
      ];
      if (provider == AssistantProvider.gemini) {
        cutOff = await _answerGemini(client, key, chat, history, data);
      } else {
        final url = Uri.tryParse(claudeMessagesUrlOf(settings.baseUrl));
        if (url == null || !url.hasScheme || url.host.isEmpty) throw AssistantException(loc('آدرس سرویس هوش مصنوعی در تنظیمات درست نیست.'), settings.baseUrl);
        cutOff = await _answer(client, settings, url, chat, history, data);
      }
      chat.messages = history;
      chat.summaryHash = summaryHash;
      conversation = chat;
      await AssistantStore.save(chat);
      question = null;
      live = '';
      steps.clear();
    } catch (e) {
      if (_stopping) {
        stopped = true;
      } else {
        error = e is AssistantException
            ? e
            : provider == AssistantProvider.gemini
                ? geminiAssistantError(e, _geminiModel)
                : _friendly(e, settings);
      }
    } finally {
      client.close();
      _client = null;
      waiting = null;
      busy = false;
      _changed(now: true);
    }
  }

  /// Gets Claude's answer to the end of [history], running the tools it
  /// asks for; adds the answer to [history]. True if it was cut off.
  Future<bool> _answer(
    http.Client client,
    AssistantSettings settings,
    Uri url,
    AssistantConversation chat,
    List<Map<String, dynamic>> history,
    FinanceData data,
  ) async {
    var continuations = 0;
    for (var round = 0; round < 14; round++) {
      final message = await _stream(client, settings, url, chat, history, data.currency);
      final content = contentToEcho(message.content);
      switch (message.stopReason) {
        case 'refusal':
          throw AssistantException(locf('{0} به این پرسش پاسخ نداد. آن را طور دیگری بپرسید.', ['Claude']), jsonEncode(message.message));
        case 'model_context_window_exceeded':
          throw AssistantException(loc('این گفتگو خیلی طولانی شده است. گفتگوی تازه‌ای شروع کنید.'));
        case 'pause_turn':
          history.add({'role': 'assistant', 'content': content});
          if (++continuations > 5) throw AssistantException(locf('{0} نتوانست پاسخ را کامل کند. دوباره بپرسید یا پرسش را ساده‌تر کنید.', ['Claude']));
          continue;
        case 'tool_use':
          history.add({'role': 'assistant', 'content': content});
          final results = <Map<String, dynamic>>[];
          for (final call in content.where((b) => b['type'] == 'tool_use')) {
            final id = '${call['id']}';
            final bad = message.invalidInput[id];
            String out;
            var failed = false;
            if (bad != null) {
              out = jsonEncode({'INVALID_JSON': bad});
              failed = true;
            } else {
              try {
                out = runAssistantTool('${call['name']}', Map<String, dynamic>.from(call['input'] as Map? ?? const {}), data);
              } on AssistantToolError catch (e) {
                out = e.message;
                failed = true;
              } catch (e) {
                // A fault of the tool itself: Claude hears of it and goes on.
                out = 'The tool failed: $e';
                failed = true;
              }
            }
            results.add({'type': 'tool_result', 'tool_use_id': id, 'content': out, if (failed) 'is_error': true});
          }
          if (results.isEmpty) throw AssistantException(locf('پاسخ {0} قابل خواندن نبود. دوباره امتحان کنید.', ['Claude']), jsonEncode(message.message));
          history.add({'role': 'user', 'content': results});
          continue;
        case 'max_tokens':
          // A tool call cut off in the middle can't be run.
          if (content.any((b) => b['type'] == 'tool_use')) {
            throw AssistantException(locf('پاسخ {0} از حد طول گذشت. پرسش را کوتاه‌تر کنید.', ['Claude']));
          }
          history.add({'role': 'assistant', 'content': content});
          return true;
        default:
          history.add({'role': 'assistant', 'content': content});
          return false;
      }
    }
    throw AssistantException(locf('{0} نتوانست پاسخ را کامل کند. دوباره بپرسید یا پرسش را ساده‌تر کنید.', ['Claude']));
  }

  /// One request, tried again after a pause when Claude is busy or the
  /// connection drops; a first request a gateway or model rejects for
  /// one of the newer options is sent again without them.
  Future<ClaudeMessageAccumulator> _stream(
    http.Client client,
    AssistantSettings settings,
    Uri url,
    AssistantConversation chat,
    List<Map<String, dynamic>> history,
    String currency,
  ) async {
    final textBefore = live;
    final stepsBefore = steps.length;
    var attempt = 0;
    while (true) {
      var firstText = true;
      try {
        return await streamClaudeMessage(
          client,
          url,
          chat.profile.headers(settings.claudeKey),
          chat.request(history),
          onText: (t) {
            if (firstText && live.isNotEmpty && !live.endsWith('\n\n')) live += '\n\n';
            firstText = false;
            live += t;
            _changed();
          },
          onBlockStart: (b) {
            final label = b['type'] == 'tool_use' || b['type'] == 'server_tool_use' ? assistantStepLabel('${b['name']}') : null;
            if (label != null) {
              steps.add(label);
              _changed();
            }
          },
          onBlockStop: (b) {
            // A web search says what it searched for once its input is in.
            if (b['type'] == 'server_tool_use' && b['name'] == 'web_search' && b['input'] is Map && steps.isNotEmpty) {
              steps[steps.length - 1] = assistantStepLabel('web_search', Map<String, dynamic>.from(b['input'] as Map))!;
              _changed();
            }
          },
        );
      } catch (e) {
        if (_stopping) rethrow;
        // Whatever this attempt showed goes; the next one writes it again.
        live = textBefore;
        steps.removeRange(stepsBefore, steps.length);
        if (e is ClaudeHttpError && e.status == 400 && chat.messages.isEmpty && chat.profile.hasExtras && _optionRejected(e)) {
          chat.useBasicOptions(currency);
          continue;
        }
        final retry = switch (e) {
          final ClaudeHttpError h => h.retryable,
          final ClaudeStreamError s => s.retryable,
          TimeoutException() || SocketException() || http.ClientException() || HandshakeException() => true,
          _ => false,
        };
        if (!retry || attempt >= assistantRetryPauses.length) rethrow;
        var pause = assistantRetryPauses[attempt++];
        final after = e is ClaudeHttpError ? int.tryParse(e.headers['retry-after'] ?? '') : null;
        if (after != null && after > pause.inSeconds) pause = Duration(seconds: after.clamp(0, 30));
        _changed(now: true);
        await Future.delayed(pause);
        if (_stopping) throw AssistantException(loc('متوقف شد.'));
      }
    }
  }

  /// A 400 that is about one of the newer request options (not about the
  /// key, the account's credit or the question itself).
  static bool _optionRejected(ClaudeHttpError e) {
    final m = e.message.toLowerCase();
    if (RegExp('credit|balance|billing|prompt is too long|too long').hasMatch(m)) return false;
    return RegExp('fallback|eager_input_streaming|web_search|thinking|effort|output_config|max_tokens|tools|beta|extra inputs|not supported|unexpected')
        .hasMatch(m);
  }

  AssistantException _friendly(Object e, AssistantSettings s) {
    final detail = '$e';
    if (e is ClaudeHttpError) {
      final m = e.message.toLowerCase();
      if (e.status == 401) return AssistantException(loc('کلید API نادرست است یا باطل شده است. آن را در تنظیمات دستیار بررسی کنید.'), detail);
      if (e.status == 403) {
        return AssistantException(
          loc('دسترسی به Claude رد شد (HTTP 403). ممکن است کلید اجازه‌ی این کار را نداشته باشد، یا اینترنت شما از کشوری وصل باشد که Anthropic پشتیبانی نمی‌کند.'),
          detail,
        );
      }
      if (m.contains('credit balance') || e.status == 402) {
        return AssistantException(loc('اعتبار حساب Anthropic کافی نیست. حساب را در console.anthropic.com شارژ کنید.'), detail);
      }
      if (e.status == 404 || e.type == 'not_found_error') {
        return AssistantException(locf('مدل «{0}» پیدا نشد. نام مدل را در تنظیمات دستیار بررسی کنید.', [s.model]), detail);
      }
      if (e.status == 413 || m.contains('too long')) return AssistantException(loc('این گفتگو خیلی طولانی شده است. گفتگوی تازه‌ای شروع کنید.'), detail);
      if (e.status == 429) return AssistantException(loc('تعداد درخواست‌ها از حد مجاز گذشت. کمی بعد دوباره امتحان کنید.'), detail);
      if (e.status >= 500) return AssistantException(locf('سرورهای {0} الان شلوغ‌اند. چند لحظه بعد دوباره امتحان کنید.', ['Claude']), detail);
      return AssistantException(locf('{0} درخواست را نپذیرفت: {1}', ['Claude', e.message]), detail);
    }
    if (e is ClaudeStreamError) {
      return e.type == 'overloaded_error'
          ? AssistantException(locf('سرورهای {0} الان شلوغ‌اند. چند لحظه بعد دوباره امتحان کنید.', ['Claude']), detail)
          : AssistantException(locf('پاسخ {0} نیمه‌کاره ماند. دوباره امتحان کنید.', ['Claude']), detail);
    }
    return _connectionError(e, 'Claude');
  }

  // ---- Gemini

  /// The Gemini model of the request being sent (for error messages).
  String _geminiModel = '';

  static const _geminiRefusals = {'SAFETY', 'RECITATION', 'BLOCKLIST', 'PROHIBITED_CONTENT', 'SPII', 'IMAGE_SAFETY'};

  /// Gets Gemini's answer to the end of [history], running the tools it
  /// asks for; adds the answer to [history]. True if it was cut off.
  Future<bool> _answerGemini(
    http.Client client,
    String key,
    AssistantConversation chat,
    List<Map<String, dynamic>> history,
    FinanceData data,
  ) async {
    // The chat's model; on its first question (left to the app) the first
    // model that answers.
    final models = chat.profile.model.isNotEmpty ? [chat.profile.model] : await geminiChatModels(key);
    for (var round = 0; round < 14; round++) {
      final reply = await _streamGemini(client, key, chat, history, models);
      if (reply.blockReason != null || _geminiRefusals.contains(reply.finishReason)) {
        throw AssistantException(
          locf('{0} به این پرسش پاسخ نداد. آن را طور دیگری بپرسید.', ['Gemini']),
          'blockReason: ${reply.blockReason}, finishReason: ${reply.finishReason}',
        );
      }
      if (reply.finishReason == 'MALFORMED_FUNCTION_CALL') {
        throw AssistantException(locf('پاسخ {0} قابل خواندن نبود. دوباره امتحان کنید.', ['Gemini']), 'finishReason: MALFORMED_FUNCTION_CALL');
      }
      final calls = reply.calls;
      // A tool call cut off in the middle can't be run.
      if (reply.finishReason == 'MAX_TOKENS' && calls.isNotEmpty) {
        throw AssistantException(locf('پاسخ {0} از حد طول گذشت. پرسش را کوتاه‌تر کنید.', ['Gemini']));
      }
      // As it came: the parts carry the thought signatures Gemini needs
      // back with the next request.
      history.add({'role': 'model', 'parts': reply.parts});
      if (calls.isEmpty) return reply.finishReason == 'MAX_TOKENS';
      history.add({
        'role': 'user',
        'parts': [
          for (final call in calls)
            {
              'functionResponse': {
                if (call['id'] != null) 'id': call['id'],
                'name': call['name'],
                'response': _geminiToolResult('${call['name']}', call['args'], data),
              },
            },
        ],
      });
    }
    throw AssistantException(locf('{0} نتوانست پاسخ را کامل کند. دوباره بپرسید یا پرسش را ساده‌تر کنید.', ['Gemini']));
  }

  /// A tool's answer for Gemini: {result: ...}, or {error: ...} for a call
  /// it got wrong.
  static Map<String, dynamic> _geminiToolResult(String name, Object? args, FinanceData data) {
    try {
      return {'result': runAssistantTool(name, args is Map ? Map<String, dynamic>.from(args) : <String, dynamic>{}, data)};
    } on AssistantToolError catch (e) {
      return {'error': e.message};
    } catch (e) {
      return {'error': 'The tool failed: $e'};
    }
  }

  /// One request to Gemini, tried again when it's busy, over its
  /// per-minute quota, empty or cut off. On a chat's first answer a model
  /// that's gone or out of today's quota makes way for the next one; after
  /// that the chat stays with its model (its thought signatures are that
  /// model's).
  Future<GeminiStreamAccumulator> _streamGemini(
    http.Client client,
    String key,
    AssistantConversation chat,
    List<Map<String, dynamic>> history,
    List<String> models,
  ) async {
    final textBefore = live;
    final stepsBefore = steps.length;
    var attempt = 0;
    var next = 0;
    while (true) {
      final model = chat.profile.model.isNotEmpty ? chat.profile.model : models[next];
      _geminiModel = model;
      var firstText = true;
      try {
        final reply = await streamGeminiMessage(
          client,
          key,
          model,
          chat.geminiRequest(history),
          onText: (t) {
            if (firstText && live.isNotEmpty && !live.endsWith('\n\n')) live += '\n\n';
            firstText = false;
            live += t;
            _changed();
          },
          onCall: (call) {
            final label = assistantStepLabel('${call['name']}');
            if (label != null) {
              steps.add(label);
              _changed();
            }
          },
        );
        // An answer with nothing in it happens now and then: asked again.
        if (reply.blockReason == null && reply.calls.isEmpty && reply.text.trim().isEmpty && reply.finishReason == 'STOP') {
          throw GeminiStreamCut('empty');
        }
        if (chat.profile.model.isEmpty) chat.profile = AssistantProfile(model: model);
        return reply;
      } catch (e) {
        if (_stopping) rethrow;
        // Whatever this attempt showed goes; the next one writes it again.
        live = textBefore;
        steps.removeRange(stepsBefore, steps.length);
        final firstAnswer = chat.profile.model.isEmpty;
        if (e is GeminiHttpError &&
            firstAnswer &&
            next + 1 < models.length &&
            (e.status == 404 || (e.status == 429 && parseGeminiQuota(e.body).daily))) {
          next++;
          continue;
        }
        Duration? pause;
        if (e is GeminiHttpError && e.status == 429) {
          final quota = parseGeminiQuota(e.body);
          final wait = quota.retryAfter ?? const Duration(seconds: 20);
          if (!quota.daily && attempt < 2 && wait <= const Duration(seconds: 60)) {
            pause = wait;
            waiting = loc('سهمیه‌ی دقیقه‌ای Gemini پر شده؛ کمی صبر می‌کنم و دوباره می‌پرسم…');
          }
        } else if ((e is GeminiHttpError && e.status >= 500) ||
            e is GeminiStreamCut ||
            e is TimeoutException ||
            e is SocketException ||
            e is http.ClientException ||
            e is HandshakeException) {
          if (attempt < assistantRetryPauses.length) pause = assistantRetryPauses[attempt];
        }
        if (pause == null) rethrow;
        attempt++;
        _changed(now: true);
        await Future.delayed(pause);
        waiting = null;
        if (_stopping) throw AssistantException(loc('متوقف شد.'));
      }
    }
  }

  void _changed({bool now = false}) {
    if (_disposed) return;
    if (now) {
      _notifyTimer?.cancel();
      _notifyTimer = null;
      notifyListeners();
      return;
    }
    _notifyTimer ??= Timer(const Duration(milliseconds: 60), () {
      _notifyTimer = null;
      if (!_disposed) notifyListeners();
    });
  }

  @override
  void dispose() {
    stop();
    _disposed = true;
    _notifyTimer?.cancel();
    super.dispose();
  }
}

// ---------------------------------------------------------------- the screen

/// Questions to start with, in the app language.
List<String> get _suggestions => [
      loc('هزینه‌های این ماهم را تحلیل کن'),
      loc('کجا می‌توانم صرفه‌جویی کنم؟'),
      loc('با پس‌اندازم چه سرمایه‌گذاری‌ای منطقی است؟'),
      loc('وضعیت اقساط و پرداخت‌های پیش رو چطور است؟'),
      loc('تا آخر ماه چقدر می‌توانم خرج کنم؟'),
      loc('درآمد و هزینه‌ی ۶ ماه اخیرم را مقایسه کن'),
    ];

class FinanceAssistantScreen extends StatefulWidget {
  const FinanceAssistantScreen({super.key});
  @override
  State<FinanceAssistantScreen> createState() => _FinanceAssistantScreenState();
}

class _FinanceAssistantScreenState extends State<FinanceAssistantScreen> {
  final chat = AssistantChat();
  final input = TextEditingController();
  final scroll = ScrollController();
  final focus = FocusNode();
  AssistantSettings? settings;

  /// The service of the chat (or of the next one).
  AssistantProvider get provider => chat.conversation?.provider ?? settings?.provider ?? AssistantProvider.claude;

  /// Whether there is a key for it (null until the settings are read).
  bool? get hasKey => settings?.keyFor(provider).isNotEmpty;

  @override
  void initState() {
    super.initState();
    chat.addListener(_onChange);
    chat.load();
    _checkKey();
  }

  @override
  void dispose() {
    chat.removeListener(_onChange);
    chat.dispose();
    input.dispose();
    scroll.dispose();
    focus.dispose();
    super.dispose();
  }

  Future<void> _checkKey() async {
    final s = await AssistantSettings.load();
    if (mounted) setState(() => settings = s);
  }

  void _onChange() {
    if (!mounted) return;
    // Follows the answer as it grows, unless the person scrolled up.
    final follow = !scroll.hasClients || scroll.position.extentAfter < 80;
    setState(() {});
    if (follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
      });
    }
  }

  void _send([String? text]) {
    final t = (text ?? input.text).trim();
    if (t.isEmpty || chat.busy) return;
    if (text == null) input.clear();
    chat.send(t);
  }

  Future<void> _settings() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const AssistantSettingsScreen()));
    await _checkKey();
  }

  Future<void> _startOver() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(loc('گفتگوی تازه')),
        content: Text(loc('گفتگوی فعلی پاک شود و گفتگوی تازه‌ای شروع شود؟')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(loc('گفتگوی تازه'))),
        ],
      ),
    );
    if (ok == true) await chat.startOver();
  }

  @override
  Widget build(BuildContext context) {
    final items = chat.items;
    final empty = items.isEmpty && chat.question == null;
    return Scaffold(
      appBar: AppBar(
        title: Text(loc('دستیار مالی')),
        actions: [
          if (!empty)
            IconButton(icon: const Icon(Icons.add_comment_outlined), tooltip: loc('گفتگوی تازه'), onPressed: chat.busy ? null : _startOver),
          IconButton(icon: const Icon(Icons.tune), tooltip: loc('تنظیمات دستیار'), onPressed: _settings),
        ],
      ),
      drawer: AppDrawer.of(context, 25),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 860),
            child: Column(
              children: [
                Expanded(
                  child: chat.loading
                      ? const Center(child: CircularProgressIndicator())
                      : empty
                          ? _intro(context)
                          : SelectionArea(
                              child: ListView(
                                controller: scroll,
                                padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                children: [
                                  for (final item in items) _message(context, item),
                                  if (chat.question != null) ...[
                                    _message(context, (fromUser: true, text: chat.question!, steps: const [], sources: const [])),
                                    _pending(context),
                                  ],
                                  if (chat.cutOff && chat.question == null) _notice(context, loc('پاسخ به حد طول رسید و کامل نشد.')),
                                ],
                              ),
                            ),
                ),
                if (chat.long && !chat.busy)
                  _notice(
                    context,
                    loc('این گفتگو طولانی شده است؛ برای پاسخ سریع‌تر و کم‌هزینه‌تر، گفتگوی تازه‌ای شروع کنید.'),
                    action: TextButton(onPressed: _startOver, child: Text(loc('گفتگوی تازه'))),
                  ),
                _inputBar(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _intro(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(
          children: [
            IconChip(icon: Icons.auto_awesome, color: scheme.primary, size: 48),
            const SizedBox(width: 14),
            Expanded(
              child: Text(locf('از {0} درباره‌ی پول‌تان بپرسید', [provider.label]),
                  style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          locf('{0} خلاصه‌ای از اطلاعات مالی شما را می‌بیند و برای جزئیات، تراکنش‌ها را در همین دستگاه جستجو می‌کند؛ بعد تحلیل و پیشنهاد می‌دهد: هزینه‌ها، پس‌انداز، اقساط و سرمایه‌گذاری.', [provider.label]),
          style: const TextStyle(height: 1.7),
        ),
        const SizedBox(height: 18),
        if (hasKey == false) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(locf('برای شروع، کلید API سرویس {0} را وارد کنید.', [provider.label]), style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Text(
                    provider == AssistantProvider.gemini
                        ? loc('کلید Gemini رایگان است (با سهمیه‌ی روزانه) و از aistudio.google.com گرفته می‌شود.')
                        : loc('کلید را از console.anthropic.com بگیرید (سرویس پولی است؛ هر پرسش معمولاً چند سنت هزینه دارد).'),
                    style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant, height: 1.6),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(icon: const Icon(Icons.key), label: Text(loc('وارد کردن کلید')), onPressed: _settings),
                      if (provider == AssistantProvider.gemini)
                        TextButton.icon(
                          icon: const Icon(Icons.help_outline, size: 18),
                          label: Text(loc('راهنمای گرفتن کلید رایگان Gemini')),
                          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GeminiKeyGuideScreen())),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 18),
        ],
        Text(loc('برای شروع:'), style: TextStyle(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final s in _suggestions) ActionChip(label: Text(s), onPressed: hasKey == false ? null : () => _send(s)),
          ],
        ),
        const SizedBox(height: 22),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.lock_outline, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  [
                    locf('با هر پرسش، خلاصه‌ای از اطلاعات مالی شما (حساب‌ها، جمع هر ماه، دسته‌ها، اقساط و اهداف) و تراکنش‌هایی که {0} جستجو می‌کند، با کلید API خودتان مستقیم برای {1} فرستاده می‌شود. پاسخ‌ها جای مشاور مالی را نمی‌گیرند.',
                        [provider.label, provider.company]),
                    if (provider == AssistantProvider.gemini)
                      loc('با کلید رایگان Gemini، گوگل ممکن است پرسش‌ها و پاسخ‌ها را برای بهبود محصولاتش به کار ببرد و افرادی آن‌ها را بخوانند.'),
                  ].join(' '),
                  style: TextStyle(fontSize: 12, height: 1.6, color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _message(BuildContext context, AssistantChatItem item) {
    final scheme = Theme.of(context).colorScheme;
    if (item.fromUser) {
      return Align(
        alignment: AlignmentDirectional.centerEnd,
        child: Container(
          margin: const EdgeInsetsDirectional.only(start: 48, top: 6, bottom: 10),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(16)),
          child: Text(item.text, textDirection: _directionOf(item.text), style: TextStyle(color: scheme.onPrimaryContainer, height: 1.6)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _answerHeader(context, provider.label),
          if (item.steps.isNotEmpty) _stepsLine(context, item.steps),
          if (item.text.isNotEmpty) AssistantMarkdown(item.text),
          if (item.sources.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(locf('منابع: {0}', [item.sources.take(6).join('، ')]), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
            ),
          if (item.text.isNotEmpty)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: IconButton(
                icon: const Icon(Icons.copy_outlined, size: 18),
                tooltip: loc('کپی پاسخ'),
                visualDensity: VisualDensity.compact,
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: plainAnswerText(item.text)));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(loc('پاسخ کپی شد.'))));
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _answerHeader(BuildContext context, String service) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Row(
        children: [
          Icon(Icons.auto_awesome, size: 16, color: scheme.primary),
          const SizedBox(width: 6),
          Text(service, style: TextStyle(fontWeight: FontWeight.w600, color: scheme.primary)),
        ],
      ),
    );
  }

  Widget _stepsLine(BuildContext context, List<String> steps) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          locf('بررسی شد: {0}', [steps.join('، ')]),
          style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      );

  /// The answer being written, or why there is none.
  Widget _pending(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final error = chat.error;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _answerHeader(context, provider.label),
          for (final s in chat.steps)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Icon(Icons.manage_search, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(child: Text(s, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))),
                ],
              ),
            ),
          if (chat.waiting != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Icon(Icons.hourglass_top, size: 16, color: scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Expanded(child: Text(chat.waiting!, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant))),
                ],
              ),
            ),
          if (chat.live.isNotEmpty) AssistantMarkdown(chat.live),
          if (chat.busy && chat.live.isEmpty)
            Row(
              children: [
                const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                const SizedBox(width: 10),
                Text(loc('در حال فکر کردن…'), style: TextStyle(color: scheme.onSurfaceVariant)),
              ],
            ),
          if (chat.stopped) Text(loc('متوقف شد.'), style: TextStyle(color: scheme.onSurfaceVariant)),
          if (error != null)
            Card(
              color: Color.alphaBlend(scheme.error.withValues(alpha: 0.08), scheme.surface),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(Icons.error_outline, color: scheme.error, size: 20),
                        const SizedBox(width: 8),
                        Expanded(child: Text(error.message, style: const TextStyle(height: 1.6))),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton.tonalIcon(
                          icon: const Icon(Icons.refresh, size: 18),
                          label: Text(loc('تلاش دوباره')),
                          onPressed: () => _send(chat.question),
                        ),
                        if (error.detail.isNotEmpty)
                          TextButton(onPressed: () => _showDetail(error), child: Text(loc('جزئیات'))),
                        TextButton(onPressed: _settings, child: Text(loc('تنظیمات دستیار'))),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (chat.stopped)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(icon: const Icon(Icons.refresh, size: 18), label: Text(loc('تلاش دوباره')), onPressed: () => _send(chat.question)),
            ),
        ],
      ),
    );
  }

  Future<void> _showDetail(AssistantException e) => showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(loc('جزئیات')),
          content: SingleChildScrollView(child: SelectableText(e.detail, textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12))),
          actions: [
            TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: e.detail)), child: Text(loc('کپی'))),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('confirm'))),
          ],
        ),
      );

  Widget _notice(BuildContext context, String text, {Widget? action}) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: scheme.surfaceContainerHighest.withValues(alpha: 0.6), borderRadius: BorderRadius.circular(10)),
      child: Row(
        children: [
          Icon(Icons.info_outline, size: 18, color: scheme.onSurfaceVariant),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.5))),
          if (action != null) action,
        ],
      ),
    );
  }

  Widget _inputBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final enabled = hasKey != false;
    Widget field = TextField(
      controller: input,
      focusNode: focus,
      enabled: enabled,
      minLines: 1,
      maxLines: 6,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      decoration: InputDecoration(
        hintText: enabled ? loc('پرسش خود را بنویسید…') : loc('اول کلید API را وارد کنید'),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(24)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        isDense: true,
      ),
    );
    // On a computer Enter sends (Shift+Enter starts a new line).
    if (defaultTargetPlatform == TargetPlatform.windows) {
      field = CallbackShortcuts(bindings: {const SingleActivator(LogicalKeyboardKey.enter): _send}, child: field);
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)))),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(child: field),
          const SizedBox(width: 8),
          chat.busy
              ? IconButton.filledTonal(icon: const Icon(Icons.stop_rounded), tooltip: loc('توقف'), onPressed: chat.stop)
              : IconButton.filled(icon: const Icon(Icons.arrow_upward), tooltip: loc('فرستادن'), onPressed: enabled ? _send : null),
        ],
      ),
    );
  }
}

/// Right to left for text that starts in Persian (or Arabic) letters.
TextDirection _directionOf(String text) {
  for (final r in text.runes) {
    if ((r >= 0x0600 && r <= 0x06FF) || (r >= 0x0750 && r <= 0x077F) || (r >= 0xFB50 && r <= 0xFEFF)) return TextDirection.rtl;
    if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A) || (r >= 0xC0 && r <= 0x24F)) return TextDirection.ltr;
  }
  return currentLanguage.value == AppLanguage.fa ? TextDirection.rtl : TextDirection.ltr;
}

/// An answer without its Markdown marks, for copying.
String plainAnswerText(String markdown) => markdown
    .replaceAll(RegExp(r'\*\*|__|`'), '')
    .replaceAllMapped(RegExp(r'^\s{0,3}#{1,6}\s+', multiLine: true), (_) => '')
    .replaceAllMapped(RegExp(r'\[([^\]]+)\]\(([^)\s]+)\)'), (m) => '${m[1]} (${m[2]})')
    .trim();

/// Claude's answer on screen: as much of Markdown as a chat answer needs
/// (paragraphs, headings, lists, bold, code); a table comes out as plain
/// lines.
class AssistantMarkdown extends StatelessWidget {
  const AssistantMarkdown(this.text, {super.key});
  final String text;

  static final _heading = RegExp(r'^\s{0,3}(#{1,6})\s+(.*)$');
  static final _rule = RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$');
  static final _bullet = RegExp(r'^(\s*)[-*•+]\s+(.*)$');
  static final _numbered = RegExp(r'^(\s*)(\d{1,3})[.)]\s+(.*)$');
  static final _quote = RegExp(r'^\s*>\s?(.*)$');
  static final _tableRule = RegExp(r'^\s*\|?\s*:?-{2,}:?\s*(\|\s*:?-{2,}:?\s*)*\|?\s*$');
  static final _inlineMarks = RegExp(r'\*\*(.+?)\*\*|__(.+?)__|`([^`]+)`|\[([^\]]+)\]\(([^)\s]+)\)|(?<![\w*])\*(?![\s*])([^*\n]+?)(?<![\s*])\*(?![\w*])');

  List<InlineSpan> _inline(String s, ColorScheme scheme) {
    final spans = <InlineSpan>[];
    var i = 0;
    for (final m in _inlineMarks.allMatches(s)) {
      if (m.start > i) spans.add(TextSpan(text: s.substring(i, m.start)));
      if (m[1] != null || m[2] != null) {
        spans.add(TextSpan(text: m[1] ?? m[2], style: const TextStyle(fontWeight: FontWeight.w700)));
      } else if (m[3] != null) {
        spans.add(TextSpan(
          text: m[3],
          style: TextStyle(fontFamily: 'monospace', backgroundColor: scheme.surfaceContainerHighest, fontSize: 13),
        ));
      } else if (m[4] != null) {
        spans.add(TextSpan(text: m[4], style: TextStyle(color: scheme.primary)));
      } else {
        spans.add(TextSpan(text: m[6], style: const TextStyle(fontStyle: FontStyle.italic)));
      }
      i = m.end;
    }
    if (i < s.length) spans.add(TextSpan(text: s.substring(i)));
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = (theme.textTheme.bodyMedium ?? const TextStyle()).copyWith(fontSize: 15, height: 1.75);
    final children = <Widget>[];
    var blank = false;
    var inCode = false;
    final code = StringBuffer();

    void gap() {
      if (children.isNotEmpty && !blank) children.add(const SizedBox(height: 8));
      blank = true;
    }

    void add(Widget w) {
      children.add(w);
      blank = false;
    }

    Widget rich(String s, [TextStyle? style]) => Text.rich(TextSpan(style: style ?? base, children: _inline(s, scheme)));

    for (final raw in text.replaceAll('\r', '').split('\n')) {
      if (raw.trimLeft().startsWith('```')) {
        if (inCode) {
          add(Container(
            width: double.infinity,
            padding: const EdgeInsets.all(10),
            margin: const EdgeInsets.symmetric(vertical: 4),
            decoration: BoxDecoration(color: scheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
            child: Text(code.toString().trimRight(), textDirection: TextDirection.ltr, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
          ));
          code.clear();
        }
        inCode = !inCode;
        continue;
      }
      if (inCode) {
        code.writeln(raw);
        continue;
      }
      final line = raw.trimRight();
      if (line.trim().isEmpty) {
        gap();
        continue;
      }
      if (_tableRule.hasMatch(line) && line.contains('-')) continue;
      final h = _heading.firstMatch(line);
      if (h != null) {
        gap();
        add(rich(h[2]!, base.copyWith(fontWeight: FontWeight.w700, fontSize: h[1]!.length <= 2 ? 17 : 16)));
        continue;
      }
      if (_rule.hasMatch(line)) {
        add(const Divider(height: 20));
        continue;
      }
      if (line.trimLeft().startsWith('|')) {
        final cells = line.trim().split('|').map((c) => c.trim()).where((c) => c.isNotEmpty);
        add(rich(cells.join('  ·  ')));
        continue;
      }
      final bullet = _bullet.firstMatch(line);
      final numbered = bullet == null ? _numbered.firstMatch(line) : null;
      if (bullet != null || numbered != null) {
        final indent = ((bullet ?? numbered)![1]!.length ~/ 2).clamp(0, 3) * 16.0;
        add(Padding(
          padding: EdgeInsetsDirectional.only(start: indent, top: 2, bottom: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 22,
                child: Text(bullet != null ? '•' : '${persianDigits(numbered![2]!)}.', style: base.copyWith(color: scheme.primary)),
              ),
              Expanded(child: rich(bullet != null ? bullet[2]! : numbered![3]!)),
            ],
          ),
        ));
        continue;
      }
      final quote = _quote.firstMatch(line);
      if (quote != null) {
        add(Container(
          padding: const EdgeInsetsDirectional.only(start: 10),
          decoration: BoxDecoration(border: BorderDirectional(start: BorderSide(color: scheme.outlineVariant, width: 3))),
          child: rich(quote[1]!, base.copyWith(color: scheme.onSurfaceVariant)),
        ));
        continue;
      }
      add(rich(line));
    }
    if (inCode && code.isNotEmpty) add(Text(code.toString(), textDirection: TextDirection.ltr));
    while (children.isNotEmpty && children.last is SizedBox) {
      children.removeLast();
    }
    return Directionality(
      textDirection: _directionOf(text),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );
  }
}

// ---------------------------------------------------------------- its settings

class AssistantSettingsScreen extends StatefulWidget {
  const AssistantSettingsScreen({super.key});
  @override
  State<AssistantSettingsScreen> createState() => _AssistantSettingsScreenState();
}

class _AssistantSettingsScreenState extends State<AssistantSettingsScreen> {
  final claudeKeyCtrl = TextEditingController();
  final modelCtrl = TextEditingController();
  final urlCtrl = TextEditingController();
  final geminiKeyCtrl = TextEditingController();
  final geminiModelCtrl = TextEditingController();
  AssistantProvider provider = AssistantProvider.claude;
  bool webSearch = true;
  bool loading = true;
  bool obscure = true;
  bool testing = false;

  static const _claudeModels = [
    ('claude-opus-5-5', 'Opus 5.5'),
    ('claude-sonnet-5-5', 'Sonnet 5.5'),
    ('claude-haiku-5-5', 'Haiku 5.5'),
  ];

  static const _geminiModels = [
    ('gemini-flash-latest', 'Flash'),
    ('gemini-flash-lite-latest', 'Flash-Lite'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final c in [claudeKeyCtrl, modelCtrl, urlCtrl, geminiKeyCtrl, geminiModelCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final s = await AssistantSettings.load();
    provider = s.provider;
    claudeKeyCtrl.text = s.claudeKey;
    modelCtrl.text = s.model;
    urlCtrl.text = s.baseUrl;
    webSearch = s.webSearch;
    geminiKeyCtrl.text = s.geminiKey;
    geminiModelCtrl.text = s.geminiModel;
    if (mounted) setState(() => loading = false);
  }

  AssistantSettings get _settings => AssistantSettings(
        provider: provider,
        claudeKey: claudeKeyCtrl.text.trim(),
        model: modelCtrl.text.trim().isEmpty ? AiConfig.defaultClaudeModel : modelCtrl.text.trim(),
        baseUrl: urlCtrl.text.trim().isEmpty ? AiConfig.defaultClaudeUrl : urlCtrl.text.trim(),
        webSearch: webSearch,
        geminiKey: geminiKeyCtrl.text.trim(),
        geminiModel: geminiModelCtrl.text.trim(),
      );

  Future<void> _save() async {
    await _settings.save();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(loc('ذخیره شد.'))));
  }

  /// Saves, then sends one tiny request with these settings.
  Future<void> _test() async {
    final s = _settings;
    if (s.keyFor().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(loc('کلید API وارد نشده است.'))));
      return;
    }
    await s.save();
    setState(() => testing = true);
    String message;
    try {
      if (s.provider == AssistantProvider.gemini) {
        final model = await testGeminiConnection(s.geminiKey, s.geminiModel);
        message = locf('اتصال به {0} برقرار است و کلید کار می‌کند.', ['Gemini ($model)']);
      } else {
        await aiChat(AiConfig(provider: AiProvider.claude, claudeKey: s.claudeKey, claudeModel: s.model, claudeBaseUrl: s.baseUrl), 'Reply with the single word OK.');
        message = locf('اتصال به {0} برقرار است و کلید کار می‌کند.', ['Claude']);
      }
    } on GeminiException catch (e) {
      message = e.friendlyMessage;
    } on AssistantException catch (e) {
      message = e.message;
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() => testing = false);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 6)));
  }

  Widget _note(String text, Color color) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Text(text, style: const TextStyle(fontSize: 12.5, height: 1.7)),
      );

  Widget _keyField(TextEditingController ctrl, String label) => TextField(
        controller: ctrl,
        obscureText: obscure,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(
          labelText: label,
          border: const OutlineInputBorder(),
          suffixIcon: IconButton(
            icon: Icon(obscure ? Icons.visibility_off : Icons.visibility),
            onPressed: () => setState(() => obscure = !obscure),
          ),
        ),
      );

  Widget _modelChips(TextEditingController ctrl, List<(String, String)> models, {String? automatic}) => Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          if (automatic != null)
            ChoiceChip(label: Text(automatic), selected: ctrl.text.trim().isEmpty, onSelected: (_) => setState(() => ctrl.clear())),
          for (final (id, name) in models)
            ChoiceChip(label: Text(name), selected: ctrl.text.trim() == id, onSelected: (_) => setState(() => ctrl.text = id)),
        ],
      );

  List<Widget> _claude(ColorScheme scheme) {
    const gap = SizedBox(height: 14);
    return [
      _note(
        loc('دستیار مالی با Claude، هوش مصنوعی شرکت Anthropic، کار می‌کند و به کلید API خودتان نیاز دارد (سرویس پولی است؛ هر پرسش معمولاً چند سنت هزینه دارد). Claude در ایران مستقیم در دسترس نیست: یا با ابزار تغییر IP وصل شوید، یا آدرس سرویس واسطی را بدهید که همان رابط رسمی Anthropic را ارائه می‌کند.'),
        Colors.blue,
      ),
      gap,
      _keyField(claudeKeyCtrl, 'Claude API Key'),
      gap,
      TextField(
        controller: modelCtrl,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: loc('نام مدل'), hintText: AiConfig.defaultClaudeModel, border: const OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      _modelChips(modelCtrl, _claudeModels),
      const SizedBox(height: 4),
      Text(loc('Opus دقیق‌ترین تحلیل را می‌دهد؛ Sonnet و Haiku سریع‌تر و ارزان‌ترند.'), style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant)),
      gap,
      TextField(
        controller: urlCtrl,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: loc('آدرس API (اختیاری)'), hintText: AiConfig.defaultClaudeUrl, border: const OutlineInputBorder()),
      ),
      const SizedBox(height: 6),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        value: webSearch,
        onChanged: (v) => setState(() => webSearch = v),
        title: Text(loc('جستجو در اینترنت')),
        subtitle: Text(
          loc('برای قیمت‌ها و نرخ‌های روز (طلا، ارز، سود بانکی، بورس) در اینترنت جستجو می‌کند. هر جستجو حدود یک سنت هزینه دارد.'),
          style: const TextStyle(fontSize: 12, height: 1.5),
        ),
      ),
      Text(
        loc('کلید و آدرس با تنظیمات هوش مصنوعی (خواندن رسید با Claude) یکی است و فقط روی همین دستگاه ذخیره می‌شود.'),
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
    ];
  }

  List<Widget> _gemini(ColorScheme scheme) {
    const gap = SizedBox(height: 14);
    return [
      _note(
        loc('Gemini، هوش مصنوعی گوگل، کلید رایگان دارد (با سهمیه‌ی روزانه). در ایران مستقیم در دسترس نیست و باید با ابزار تغییر IP وصل شوید. جستجوی اینترنت برای قیمت‌های روز فقط با Claude ممکن است.'),
        Colors.blue,
      ),
      const SizedBox(height: 10),
      _note(
        loc('با کلید رایگان، گوگل ممکن است پرسش‌ها و پاسخ‌ها (از جمله اطلاعات مالی‌ای که برای Gemini فرستاده می‌شود) را برای بهبود محصولاتش به کار ببرد و افرادی آن‌ها را بخوانند. اگر این را نمی‌خواهید، برای پروژه‌ی کلید صورت‌حساب (پرداخت) فعال کنید یا از Claude استفاده کنید.'),
        Colors.amber,
      ),
      gap,
      _keyField(geminiKeyCtrl, 'Gemini API Key'),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          icon: const Icon(Icons.help_outline, size: 18),
          label: Text(loc('راهنمای گرفتن کلید رایگان Gemini')),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const GeminiKeyGuideScreen())),
        ),
      ),
      const SizedBox(height: 6),
      TextField(
        controller: geminiModelCtrl,
        textDirection: TextDirection.ltr,
        decoration: InputDecoration(labelText: loc('نام مدل'), hintText: loc('خودکار'), border: const OutlineInputBorder()),
        onChanged: (_) => setState(() {}),
      ),
      const SizedBox(height: 8),
      _modelChips(geminiModelCtrl, _geminiModels, automatic: loc('خودکار')),
      const SizedBox(height: 4),
      Text(
        loc('خودکار: بهترین مدل Flash که کلید شما به آن دسترسی دارد. نام هر مدل Gemini را هم می‌توانید بنویسید؛ مدل‌های Pro دقیق‌ترند ولی سهمیه‌ی رایگان کمتری دارند.'),
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant, height: 1.5),
      ),
      gap,
      Text(
        loc('کلید با تنظیمات هوش مصنوعی (خواندن رسید با Gemini) یکی است و فقط روی همین دستگاه ذخیره می‌شود.'),
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(loc('تنظیمات دستیار'))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(loc('سرویس هوش مصنوعی'), style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          SegmentedButton<AssistantProvider>(
            segments: [for (final p in AssistantProvider.values) ButtonSegment(value: p, label: Text(p.label))],
            selected: {provider},
            showSelectedIcon: false,
            onSelectionChanged: (v) => setState(() => provider = v.first),
          ),
          const SizedBox(height: 16),
          ...(provider == AssistantProvider.gemini ? _gemini(scheme) : _claude(scheme)),
          const SizedBox(height: 8),
          Text(
            loc('تغییر سرویس، مدل و جستجوی اینترنت از گفتگوی تازه‌ی بعدی اعمال می‌شود.'),
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(child: FilledButton(onPressed: _save, child: Text(tr('save')))),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: testing ? null : _test,
                  icon: testing
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.network_check, size: 18),
                  label: Text(loc('آزمایش اتصال')),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
