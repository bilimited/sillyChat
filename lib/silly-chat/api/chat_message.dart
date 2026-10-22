import 'dart:convert';

import 'api_config.dart';

/// Recursively freeze JSON so callers cannot mutate an in-flight request.
dynamic freezeJson(dynamic value) => switch (value) {
  Map value => Map<String, dynamic>.unmodifiable(
    value.map((key, value) => MapEntry(key as String, freezeJson(value))),
  ),
  List value => List<dynamic>.unmodifiable(value.map(freezeJson)),
  null || String() || num() || bool() => value,
  _ => throw ArgumentError('Expected JSON-compatible data'),
};

enum ChatRole { system, developer, user, assistant, tool }

class ProviderPayload {
  final ApiAdapterType provider;
  final Map<String, dynamic> data;

  ProviderPayload(this.provider, Map<String, dynamic> data)
    : data = freezeJson(data) as Map<String, dynamic>;

  factory ProviderPayload.fromJson(Map<String, dynamic> json) =>
      ProviderPayload(
        ApiAdapterType.values.byName(json['provider'] as String),
        json['data'] as Map<String, dynamic>,
      );

  Map<String, dynamic> toJson() => {'provider': provider.name, 'data': data};
}

sealed class ChatPart {
  const ChatPart();
  Map<String, dynamic> toJson();

  factory ChatPart.fromJson(Map<String, dynamic> json) =>
      switch (json['type']) {
        'text' => TextPart(json['text'] as String),
        'image' => ImagePart.url(json['url'] as String),
        'reasoning' => ReasoningPart(
          json['text'] as String,
          replay:
              json['replay'] == null
                  ? null
                  : ProviderPayload.fromJson(
                    json['replay'] as Map<String, dynamic>,
                  ),
        ),
        'refusal' => RefusalPart(json['text'] as String),
        'tool_call' => ToolCallPart(
          id: json['id'] as String,
          name: json['name'] as String,
          arguments: json['arguments'] as String,
          isComplete: json['isComplete'] as bool? ?? true,
        ),
        'tool_result' => ToolResultPart(
          json['callId'] as String,
          json['output'] as String,
        ),
        _ => throw FormatException('Unknown chat content type'),
      };
}

class TextPart extends ChatPart {
  final String text;
  const TextPart(this.text);
  @override
  Map<String, dynamic> toJson() => {'type': 'text', 'text': text};
}

class ImagePart extends ChatPart {
  final String url;
  const ImagePart.url(this.url);
  factory ImagePart.bytes(List<int> bytes, {required String mimeType}) {
    if (![
          'image/jpeg',
          'image/png',
          'image/gif',
          'image/webp',
        ].contains(mimeType) ||
        bytes.isEmpty) {
      throw ArgumentError('Expected a non-empty JPEG, PNG, GIF or WebP image');
    }
    return ImagePart.url('data:$mimeType;base64,${base64Encode(bytes)}');
  }
  @override
  Map<String, dynamic> toJson() => {'type': 'image', 'url': url};
}

/// Display text and protocol replay data are deliberately distinct.
class ReasoningPart extends ChatPart {
  final String text;
  final ProviderPayload? replay;
  const ReasoningPart(this.text, {this.replay});
  @override
  Map<String, dynamic> toJson() => {
    'type': 'reasoning',
    'text': text,
    if (replay != null) 'replay': replay!.toJson(),
  };
}

class RefusalPart extends ChatPart {
  final String text;
  const RefusalPart(this.text);
  @override
  Map<String, dynamic> toJson() => {'type': 'refusal', 'text': text};
}

class ToolCallPart extends ChatPart {
  final String id;
  final String name;
  final String arguments;

  /// False only in partial results. Such calls must never be executed/replayed.
  final bool isComplete;
  const ToolCallPart({
    required this.id,
    required this.name,
    required this.arguments,
    this.isComplete = true,
  });
  @override
  Map<String, dynamic> toJson() => {
    'type': 'tool_call',
    'id': id,
    'name': name,
    'arguments': arguments,
    'isComplete': isComplete,
  };
}

class ToolResultPart extends ChatPart {
  final String callId;
  final String output;
  const ToolResultPart(this.callId, this.output);
  @override
  Map<String, dynamic> toJson() => {
    'type': 'tool_result',
    'callId': callId,
    'output': output,
  };
}

class ChatMessage {
  final ChatRole role;
  final List<ChatPart> parts;
  ChatMessage({required this.role, required List<ChatPart> parts})
    : parts = List.unmodifiable(parts);
  factory ChatMessage.text(ChatRole role, String text) =>
      ChatMessage(role: role, parts: [TextPart(text)]);

  String get text =>
      parts.whereType<TextPart>().map((part) => part.text).join();

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    role: ChatRole.values.byName(json['role'] as String),
    parts:
        (json['parts'] as List)
            .map((part) => ChatPart.fromJson(part as Map<String, dynamic>))
            .toList(),
  );

  Map<String, dynamic> toJson() => {
    'role': role.name,
    'parts': parts.map((part) => part.toJson()).toList(),
  };
}
