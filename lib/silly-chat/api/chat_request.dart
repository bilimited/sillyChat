import 'chat_message.dart';
import 'model_descriptor.dart';

class ToolDefinition {
  final String name;
  final String description;
  final Map<String, dynamic> parameters;
  final bool strict;
  ToolDefinition({
    required this.name,
    this.description = '',
    required Map<String, dynamic> parameters,
    this.strict = false,
  }) : parameters = freezeJson(parameters) as Map<String, dynamic>;
}

enum ToolChoiceMode { auto, none, required, function }

class ToolChoice {
  final ToolChoiceMode mode;
  final String? functionName;
  const ToolChoice(this.mode) : functionName = null;
  const ToolChoice.function(String name)
    : mode = ToolChoiceMode.function,
      functionName = name;
}

/// Only wire-level generation options. Context construction belongs to callers.
class ChatRequest {
  final List<ChatMessage> messages;
  final String? model;
  final int? maxOutputTokens;

  /// null leaves the provider default; 'none' explicitly disables reasoning.
  final String? reasoningEffort;
  final List<ToolDefinition> tools;
  final ToolChoice? toolChoice;
  final bool stream;
  final ModelDescriptor? modelOverride;

  ChatRequest({
    required List<ChatMessage> messages,
    this.model,
    this.maxOutputTokens,
    this.reasoningEffort,
    List<ToolDefinition> tools = const [],
    this.toolChoice,
    this.stream = true,
    this.modelOverride,
  }) : messages = List.unmodifiable(messages),
       tools = List.unmodifiable(tools);
}
