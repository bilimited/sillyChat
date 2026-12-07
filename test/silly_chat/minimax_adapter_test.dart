import 'package:flutter_example/silly-chat/api/adapters/minimax_adapter.dart';
import 'package:flutter_example/silly-chat/api/api_error.dart';
import 'package:flutter_example/silly-chat/api/chat_message.dart';
import 'package:flutter_example/silly-chat/api/chat_request.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final adapter = MinimaxAdapter();
  final tool = ToolDefinition(
    name: 'get_weather',
    parameters: {'type': 'object', 'properties': {}},
  );

  ChatRequest request({
    List<ChatMessage>? messages,
    String? effort,
    int? maxOutputTokens,
    List<ToolDefinition> tools = const [],
    ToolChoice? toolChoice,
  }) => ChatRequest(
    messages: messages ?? [ChatMessage.text(ChatRole.user, '你好')],
    model: 'MiniMax-M4',
    reasoningEffort: effort,
    maxOutputTokens: maxOutputTokens,
    tools: tools,
    toolChoice: toolChoice,
  );

  test('发送自适应思考、输出上限与工具', () {
    final body = adapter.encode(
      request(
        effort: 'high',
        maxOutputTokens: 2048,
        tools: [tool],
        toolChoice: const ToolChoice(ToolChoiceMode.auto),
      ),
      'MiniMax-M4',
    );

    expect(body['thinking'], {'type': 'adaptive'});
    expect(body['reasoning_effort'], 'high');
    expect(body['reasoning_split'], isTrue);
    expect(body['max_completion_tokens'], 2048);
    expect(body['stream_options'], {'include_usage': true});
    expect((body['tools'] as List).single['function']['name'], 'get_weather');
    expect(body.containsKey('max_tokens'), isFalse);
  });

  test('工具轮次回传 reasoning_content', () {
    final body = adapter.encode(
      request(
        tools: [tool],
        messages: [
          ChatMessage.text(ChatRole.user, '北京天气？'),
          ChatMessage(
            role: ChatRole.assistant,
            parts: [
              const ReasoningPart('需要天气工具', replay: null),
              const ToolCallPart(
                id: 'call-1',
                name: 'get_weather',
                arguments: '{"city":"北京"}',
              ),
            ],
          ),
          ChatMessage(
            role: ChatRole.tool,
            parts: [const ToolResultPart('call-1', '{"temp":20}')],
          ),
        ],
      ),
      'MiniMax-M4',
    );
    final messages = body['messages'] as List;
    expect(messages[1]['reasoning_content'], '需要天气工具');
    expect(messages[2]['role'], 'tool');
    expect(messages[2]['tool_call_id'], 'call-1');
  });

  test('关闭思考映射为 disabled，none 工具选择不下发工具', () {
    final body = adapter.encode(
      request(
        effort: 'none',
        tools: [tool],
        toolChoice: const ToolChoice(ToolChoiceMode.none),
      ),
      'MiniMax-M3',
    );
    expect(body['thinking'], {'type': 'disabled'});
    expect(body.containsKey('reasoning_effort'), isFalse);
    expect(body.containsKey('tools'), isFalse);
  });

  test('图片使用 image_url 内容块', () {
    final body = adapter.encode(
      request(
        messages: [
          ChatMessage(
            role: ChatRole.user,
            parts: [
              const TextPart('看图'),
              const ImagePart.url('data:image/png;base64,AAAA'),
            ],
          ),
        ],
      ),
      'MiniMax-M4',
    );
    final content = (body['messages'] as List).single['content'] as List;
    expect(content.first, {'type': 'text', 'text': '看图'});
    expect(content.last['type'], 'image_url');
    expect(content.last['image_url']['url'], 'data:image/png;base64,AAAA');
  });

  test('拒绝强制工具选择', () {
    expect(
      () => adapter.encode(
        request(
          tools: [tool],
          toolChoice: const ToolChoice(ToolChoiceMode.required),
        ),
        'MiniMax-M4',
      ),
      throwsA(
        isA<ApiException>().having(
          (error) => error.type,
          'type',
          ApiErrorType.unsupported,
        ),
      ),
    );
  });
}
