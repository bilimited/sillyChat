import 'package:flutter_example/silly-chat/api/adapters/kimi_adapter.dart';
import 'package:flutter_example/silly-chat/api/api_error.dart';
import 'package:flutter_example/silly-chat/api/chat_message.dart';
import 'package:flutter_example/silly-chat/api/chat_request.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final adapter = KimiAdapter();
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
    model: 'kimi-k3.1-pro',
    reasoningEffort: effort,
    maxOutputTokens: maxOutputTokens,
    tools: tools,
    toolChoice: toolChoice,
  );

  test('发送推理档位、输出上限与工具，不发送固定采样参数', () {
    final body = adapter.encode(
      request(
        effort: 'high',
        maxOutputTokens: 4096,
        tools: [tool],
        toolChoice: const ToolChoice(ToolChoiceMode.required),
      ),
      'kimi-k3.1-pro',
    );

    expect(body['reasoning_effort'], 'high');
    expect(body['max_completion_tokens'], 4096);
    expect(body['stream_options'], {'include_usage': true});
    expect(body['tool_choice'], 'required');
    expect((body['tools'] as List).single['function']['name'], 'get_weather');
    // K3 采样参数固定，发送其他取值会被拒绝。
    for (final key in [
      'temperature',
      'top_p',
      'n',
      'presence_penalty',
      'frequency_penalty',
      'max_tokens',
      'thinking',
    ]) {
      expect(body.containsKey(key), isFalse, reason: '不应发送 $key');
    }
  });

  test('多轮与工具轮次回传 reasoning_content', () {
    final body = adapter.encode(
      request(
        tools: [tool],
        messages: [
          ChatMessage.text(ChatRole.user, '北京天气？'),
          ChatMessage(
            role: ChatRole.assistant,
            parts: [
              const ReasoningPart('需要天气工具'),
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
          ChatMessage(
            role: ChatRole.assistant,
            parts: [const ReasoningPart('已有工具结果'), const TextPart('北京 20 度。')],
          ),
        ],
      ),
      'kimi-k3.1-pro',
    );
    final messages = body['messages'] as List;
    expect(messages[1]['reasoning_content'], '需要天气工具');
    expect(messages[2]['role'], 'tool');
    expect(messages[2]['tool_call_id'], 'call-1');
    // 非工具轮次的助手消息同样回传推理内容（保留式思考）。
    expect(messages[3]['reasoning_content'], '已有工具结果');
  });

  test('none 工具选择正常下发，auto 省略', () {
    final none = adapter.encode(
      request(tools: [tool], toolChoice: const ToolChoice(ToolChoiceMode.none)),
      'kimi-k3.1-pro',
    );
    expect(none['tool_choice'], 'none');
    expect((none['tools'] as List), hasLength(1));

    final auto = adapter.encode(
      request(tools: [tool], toolChoice: const ToolChoice(ToolChoiceMode.auto)),
      'kimi-k3.1-pro',
    );
    expect(auto.containsKey('tool_choice'), isFalse);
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
      'kimi-k3.1-pro',
    );
    final content = (body['messages'] as List).single['content'] as List;
    expect(content.first, {'type': 'text', 'text': '看图'});
    expect(content.last['type'], 'image_url');
    expect(content.last['image_url']['url'], 'data:image/png;base64,AAAA');
  });

  test('拒绝指定函数的工具选择', () {
    expect(
      () => adapter.encode(
        request(
          tools: [tool],
          toolChoice: const ToolChoice.function('get_weather'),
        ),
        'kimi-k3.1-pro',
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

  test('模型列表补齐上下文与能力', () {
    final models = adapter.decodeModels({
      'data': [
        {
          'id': 'kimi-k3.1-pro',
          'context_length': 1048576,
          'supports_image_in': true,
          'supports_video_in': true,
          'supports_reasoning': true,
        },
      ],
    });
    expect(models.single.id, 'kimi-k3.1-pro');
    expect(models.single.contextWindow, 1048576);
    expect(models.single.supportsImages, isTrue);
    expect(models.single.supportsReasoning, isTrue);
    expect(models.single.supportsTools, isNull);
  });
}
