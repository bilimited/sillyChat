import 'package:flutter_example/silly-chat/api/adapters/zhipu_adapter.dart';
import 'package:flutter_example/silly-chat/api/api_error.dart';
import 'package:flutter_example/silly-chat/api/chat_message.dart';
import 'package:flutter_example/silly-chat/api/chat_request.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final adapter = ZhipuAdapter();

  ChatRequest request({
    List<ChatMessage>? messages,
    String? effort,
    int? maxOutputTokens,
    List<ToolDefinition> tools = const [],
    ToolChoice? toolChoice,
    bool stream = true,
  }) => ChatRequest(
    messages: messages ?? [ChatMessage.text(ChatRole.user, '你好')],
    model: 'glm-5.4',
    reasoningEffort: effort,
    maxOutputTokens: maxOutputTokens,
    tools: tools,
    toolChoice: toolChoice,
    stream: stream,
  );

  test('发送 thinking、max_tokens 与工具，且不回传历史推理', () {
    final body = adapter.encode(
      request(
        effort: 'high',
        maxOutputTokens: 1024,
        tools: [
          ToolDefinition(
            name: 'get_weather',
            parameters: {'type': 'object', 'properties': {}},
          ),
        ],
        toolChoice: const ToolChoice(ToolChoiceMode.auto),
        messages: [
          ChatMessage(role: ChatRole.system, parts: [const TextPart('设定')]),
          ChatMessage.text(ChatRole.user, '北京天气？'),
          ChatMessage(
            role: ChatRole.assistant,
            parts: [
              const ReasoningPart('先看工具', replay: null),
              const TextPart('我查一下'),
            ],
          ),
        ],
      ),
      'glm-5.4',
    );

    expect(body['thinking'], {'type': 'enabled'});
    expect(body['reasoning_effort'], 'high');
    expect(body['max_tokens'], 1024);
    expect(body['tool_choice'], 'auto');
    expect((body['tools'] as List).single['function']['name'], 'get_weather');
    final messages = body['messages'] as List;
    expect(messages[2]['content'], '我查一下');
    expect(messages[2].containsKey('tool_calls'), isFalse);
  });

  test('关闭思考映射为 disabled', () {
    final body = adapter.encode(request(effort: 'none'), 'glm-4.6');
    expect(body['thinking'], {'type': 'disabled'});
    expect(body.containsKey('reasoning_effort'), isFalse);
  });

  test('图像使用 image_url 内容块', () {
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
      'glm-5.4',
    );
    final content = (body['messages'] as List).single['content'] as List;
    expect(content.first, {'type': 'text', 'text': '看图'});
    expect(content.last['type'], 'image_url');
    expect(content.last['image_url']['url'], 'data:image/png;base64,AAAA');
  });

  test('拒绝非 auto 工具选择', () {
    expect(
      () => adapter.encode(
        request(
          tools: [
            ToolDefinition(
              name: 'get_weather',
              parameters: {'type': 'object', 'properties': {}},
            ),
          ],
          toolChoice: const ToolChoice(ToolChoiceMode.required),
        ),
        'glm-5.4',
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
