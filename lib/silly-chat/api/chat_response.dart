import 'api_error.dart';
import 'chat_message.dart';

enum RequestState {
  preparing,
  connecting,
  receiving,
  completed,
  cancelled,
  failed,
}

enum FinishReason { stop, toolCalls, length, contentFilter, refusal, other }

class TokenUsage {
  final int? inputTokens;
  final int? outputTokens;
  final int? totalTokens;
  final int? cachedInputTokens;
  final int? reasoningTokens;
  const TokenUsage({
    this.inputTokens,
    this.outputTokens,
    this.totalTokens,
    this.cachedInputTokens,
    this.reasoningTokens,
  });
}

class ChatResult {
  final RequestState state;
  final ChatMessage message;
  final String model;
  final String? responseId;
  final String? requestId;
  final FinishReason? finishReason;
  final String? rawFinishReason;
  final TokenUsage? usage;
  final ApiException? error;
  const ChatResult({
    required this.state,
    required this.message,
    required this.model,
    this.responseId,
    this.requestId,
    this.finishReason,
    this.rawFinishReason,
    this.usage,
    this.error,
  });

  String get text => message.text;
  List<ToolCallPart> get toolCalls =>
      state == RequestState.completed && finishReason == FinishReason.toolCalls
          ? List.unmodifiable(
            message.parts.whereType<ToolCallPart>().where(
              (call) => call.isComplete,
            ),
          )
          : const [];
}

sealed class ChatEvent {
  const ChatEvent();
}

class ChatStateChanged extends ChatEvent {
  final RequestState state;
  const ChatStateChanged(this.state);
}

class TextDelta extends ChatEvent {
  final String text;
  final int outputIndex;
  final int contentIndex;
  const TextDelta(this.text, {this.outputIndex = 0, this.contentIndex = 0});
}

class ReasoningDelta extends ChatEvent {
  final String text;
  final int outputIndex;
  const ReasoningDelta(this.text, {this.outputIndex = 0});
}

class RefusalDelta extends ChatEvent {
  final String text;
  final int outputIndex;
  const RefusalDelta(this.text, {this.outputIndex = 0});
}

class ToolCallDelta extends ChatEvent {
  final int index;
  final String? id;
  final String? name;
  final String arguments;
  const ToolCallDelta({
    required this.index,
    this.id,
    this.name,
    this.arguments = '',
  });
}

class UsageReceived extends ChatEvent {
  final TokenUsage usage;
  const UsageReceived(this.usage);
}

/// The only terminal event. Failures and cancellations preserve partial output.
class ChatFinished extends ChatEvent {
  final ChatResult result;
  const ChatFinished(this.result);
}
