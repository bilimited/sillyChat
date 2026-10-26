import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../api/chat_request.dart';
import '../api/chat_message.dart' show freezeJson;
import '../api/comfyui/comfy_client.dart';
import '../api/comfyui/workflow_binding.dart';
import '../models/attachment.dart';
import '../models/character.dart';
import '../models/comfy_workflow.dart';
import '../models/message_part.dart';
import '../models/tool_permissions.dart';
import '../notifiers/character_notifier.dart';
import '../notifiers/comfy_settings_notifier.dart';
import '../notifiers/comfy_workflow_notifier.dart';
import '../notifiers/comfy_task_notifier.dart';
import '../repositories/attachment_repository.dart';
import '../repositories/workspace_repository.dart';

final comfyToolsProvider = Provider(ComfyTools.new);

class ComfyTools {
  ComfyTools(this.ref);
  final Ref ref;
  static const labels = {
    'comfy_text_to_image': 'ComfyUI 文生图',
    'comfy_image_to_image': 'ComfyUI 图生图',
  };

  /// 只信任已持久化、已成功的 ComfyUI 调用结果，不解析助手正文中的 ID。
  static List<String> resultReferences(String name, ToolExecution execution) {
    if (!labels.containsKey(name) ||
        execution.state != ToolExecutionState.succeeded)
      return const [];
    try {
      final output = jsonDecode(execution.output!);
      if (output is! Map ||
          output['ok'] != true ||
          output['imageReferences'] is! List)
        return const [];
      final references = (output['imageReferences'] as List).cast<String>();
      for (final reference in references) {
        ImageReference.validate(reference);
        if (ImageReference.workspacePath(reference) != null) return const [];
      }
      return List.unmodifiable(references);
    } catch (_) {
      return const [];
    }
  }

  ToolPermissions _permissions(String characterId) {
    if (!ref.mounted) throw const ComfyException('permission_denied', '工具已不可用');
    final character =
        ref
            .read(charactersProvider)
            .asData
            ?.value
            .items
            .where((c) => c.id == characterId)
            .firstOrNull;
    if (character is! AssistantCharacter)
      throw const ComfyException('permission_denied', '仅获授权的助手可以使用图像工具');
    return character.toolPermissions;
  }

  Future<List<ToolDefinition>> definitions(
    String characterId, {
    Set<String> imageReferences = const {},
  }) async {
    await ref.read(charactersProvider.future);
    try {
      final permissions = _permissions(characterId);
      imageReferences =
          imageReferences.where((reference) {
            final path = ImageReference.workspacePath(reference);
            return path == null ||
                permissions.permitsPath(
                  path,
                  caseSensitive: !Platform.isWindows,
                );
          }).toSet();
      final settings = await ref.read(comfySettingsProvider.future);
      if (settings.baseUrl.isEmpty) return const [];
      final presets =
          (await ref.read(comfyWorkflowsProvider.future)).items.where((p) {
            try {
              WorkflowBinding.validate(p);
              return true;
            } catch (_) {
              return false;
            }
          }).toList();
      return [
        for (final type in ComfyWorkflowType.values)
          if (permissions.permitsTool(
                type == ComfyWorkflowType.textToImage
                    ? 'comfy_text_to_image'
                    : 'comfy_image_to_image',
              ) &&
              presets.any((p) => p.type == type))
            ToolDefinition(
              name:
                  type == ComfyWorkflowType.textToImage
                      ? 'comfy_text_to_image'
                      : 'comfy_image_to_image',
              description:
                  '${type.label}。省略 workflowId 时使用设置中的默认工作流：${settings.workflowIdFor(type)}。预设：${jsonEncode([
                    for (final p in presets.where((p) => p.type == type)) {'id': p.id, 'name': p.name, 'maxImages': WorkflowBinding.imageCount(p), 'parameters': WorkflowBinding.parameters(p).toList()},
                  ])}。'
                  '${type == ComfyWorkflowType.imageToImage ? 'imageReferences 使用当前会话图片引用 ${jsonEncode(imageReferences.toList())} 或获授权的 workspace:相对路径；按顺序提供。' : ''}'
                  '尺寸受应用单图像素上限约束。首图尺寸模式：不传宽高跟随首图，只传一边则保持原比例；等比缩放并居中补白。返回持久化图片引用。结果待确认时不要自动重复提交。',
              parameters: {
                'type': 'object',
                'additionalProperties': false,
                'properties': {
                  'workflowId': {
                    'type': 'string',
                    'description': '可省略，使用此类型的默认工作流插槽。',
                    'enum':
                        presets
                            .where((p) => p.type == type)
                            .map((p) => p.id)
                            .toList(),
                  },
                  'prompt': {'type': 'string'},
                  if (type == ComfyWorkflowType.imageToImage)
                    'imageReferences': {
                      'type': 'array',
                      'items': {'type': 'string'},
                      'minItems': 1,
                      'maxItems': 16,
                    },
                  'parameters': {
                    'type': 'object',
                    'additionalProperties': false,
                    'properties': {
                      'negativePrompt': {'type': 'string'},
                      for (final key in ['seed', 'steps', 'width', 'height'])
                        key: {
                          'type': 'integer',
                          'minimum': key == 'seed' ? 0 : 1,
                        },
                    },
                  },
                },
                'required': [
                  'prompt',
                  if (type == ComfyWorkflowType.imageToImage) 'imageReferences',
                ],
              },
            ),
      ];
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, dynamic>> execute(
    String characterId,
    String name,
    Map<String, dynamic> args, {
    required String conversationId,
    required String toolCallId,
    Set<String> imageReferences = const {},
    bool Function()? isCancelled,
  }) async {
    try {
      args = freezeJson(args) as Map<String, dynamic>;
      imageReferences = Set.unmodifiable(imageReferences);
      await ref.read(charactersProvider.future);
      void authorize() {
        if (isCancelled?.call() == true)
          throw const ComfyException('cancelled', '工具调用已停止');
        if (!_permissions(characterId).permitsTool(name))
          throw const ComfyException('permission_denied', '此助手未获该图像工具授权');
      }

      authorize();
      if (!labels.containsKey(name)) throw const FormatException('未知图像工具');
      if (args.keys.any(
            (k) =>
                !{
                  'workflowId',
                  'prompt',
                  'parameters',
                  if (name == 'comfy_image_to_image') 'imageReferences',
                }.contains(k),
          ) ||
          args.containsKey('workflowId') && args['workflowId'] is! String ||
          args['prompt'] is! String ||
          args.containsKey('parameters') &&
              args['parameters'] is! Map<String, dynamic>)
        throw const FormatException('工具参数格式错误');
      final expectedType =
          name == 'comfy_text_to_image'
              ? ComfyWorkflowType.textToImage
              : ComfyWorkflowType.imageToImage;
      final usesDefault = !args.containsKey('workflowId');
      final workflowId =
          args['workflowId'] ??
          (await ref.read(
            comfySettingsProvider.future,
          )).workflowIdFor(expectedType);
      final workflow =
          (await ref.read(
            comfyWorkflowsProvider.future,
          )).items.where((p) => p.id == workflowId).firstOrNull;
      if (workflow == null || workflow.type != expectedType) {
        if (usesDefault)
          throw const ComfyException(
            'default_workflow_unavailable',
            '默认工作流不可用，请在 ComfyUI 设置中重新选择',
          );
        throw const FormatException('工作流不存在或与工具类型不匹配');
      }
      if (usesDefault) {
        try {
          WorkflowBinding.validate(workflow);
        } on FormatException {
          throw const ComfyException(
            'default_workflow_unavailable',
            '默认工作流绑定无效，请在 ComfyUI 设置中重新选择',
          );
        }
      }
      final parameters =
          args['parameters'] as Map<String, dynamic>? ?? const {};
      final references = args['imageReferences'] ?? const <String>[];
      if (references is! List ||
          references.length > 16 ||
          references.any((v) => v is! String))
        throw const FormatException('imageReferences 必须是图片引用数组（最多 16 张）');
      // 上传和读取前先验证完整运行图，包括数量及可选参数。
      WorkflowBinding.prepare(
        workflow,
        prompt: args['prompt'] as String,
        images: List.filled(references.length, 'validate.png'),
        parameters: parameters,
      );
      void authorizeImages() {
        authorize();
        for (final reference in references.cast<String>()) {
          ImageReference.validate(reference);
          final path = ImageReference.workspacePath(reference);
          if (path == null
              ? !imageReferences.contains(reference)
              : !_permissions(
                characterId,
              ).permitsPath(path, caseSensitive: !Platform.isWindows)) {
            throw const ComfyException('permission_denied', '无权访问输入图片');
          }
        }
      }

      authorizeImages();
      final images = <ImageDraft>[];
      for (final reference in references.cast<String>()) {
        authorizeImages();
        final path = ImageReference.workspacePath(reference);
        if (path != null) {
          final file = await (await ref.read(
            workspaceRepositoryProvider.future,
          )).readFile(
            path,
            maxBytes: Attachment.maxImageBytes,
            authorize: authorizeImages,
          );
          images.add(
            await AttachmentRepository.prepareImage(
              file.bytes,
              name: path.split('/').last,
              purpose: AttachmentPurpose.messages,
              workspacePath: path,
            ),
          );
        } else {
          final stored = await (await ref.read(
            attachmentRepositoryProvider.future,
          )).read(AttachmentPurpose.messages, reference);
          images.add(ImageDraft(stored.attachment, stored.bytes));
        }
      }
      final notifier = ref.read(comfyTasksProvider.notifier);
      final result =
          expectedType == ComfyWorkflowType.textToImage
              ? await notifier.textToImage(
                workflow: workflow,
                prompt: args['prompt'] as String,
                parameters: parameters,
                conversationId: conversationId,
                toolCallId: toolCallId,
                authorize: authorizeImages,
                isCancelled: isCancelled,
              )
              : await notifier.imageToImage(
                workflow: workflow,
                prompt: args['prompt'] as String,
                images: images,
                parameters: parameters,
                conversationId: conversationId,
                toolCallId: toolCallId,
                authorize: authorizeImages,
                isCancelled: isCancelled,
              );
      return {
        'ok': true,
        'promptId': result.promptId,
        'imageReferences': result.imageReferences,
        if (result.size != null)
          'imageSize': {
            'width': result.size!.width,
            'height': result.size!.height,
          },
      };
    } on ComfyException catch (error) {
      return {
        'ok': false,
        'error': {'code': error.code, 'message': error.message},
        if (error.promptId != null) 'promptId': error.promptId,
      };
    } on FormatException catch (error) {
      return {
        'ok': false,
        'error': {
          'code': 'invalid_arguments',
          'message': error.message.toString(),
        },
      };
    } catch (_) {
      return {
        'ok': false,
        'error': {'code': 'unavailable', 'message': '无法完成图片生成，请检查配置、图片文件和后端服务'},
      };
    }
  }
}
