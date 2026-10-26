import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';

import '../api/comfyui/comfy_client.dart';
import '../api/comfyui/workflow_binding.dart';
import '../models/attachment.dart';
import '../models/comfy_workflow.dart';
import '../repositories/attachment_repository.dart';
import 'comfy_settings_notifier.dart';
import 'comfy_image_preparation.dart';
import 'chat_images.dart';
import '../models/conversation.dart';

final comfyClientFactoryProvider = Provider<ComfyClient Function(String)>(
  (ref) => (url) => ComfyClient(url),
);
final comfyTasksProvider =
    NotifierProvider<ComfyTasksNotifier, Map<String, ComfyTask>>(
      ComfyTasksNotifier.new,
    );

class ComfyTask {
  const ComfyTask({
    required this.id,
    required this.conversationId,
    required this.toolCallId,
    required this.phase,
    this.promptId,
    this.nodeId,
    this.step,
    this.totalSteps,
    this.progressConnected = true,
    this.sizeDescription,
  });
  final String id, conversationId, toolCallId, phase;
  final String? promptId;
  final String? nodeId, sizeDescription;
  final int? step, totalSteps;
  final bool progressConnected;
}

class ComfyGenerationResult {
  const ComfyGenerationResult(this.promptId, this.imageReferences, {this.size});
  final String promptId;
  final List<String> imageReferences;
  final ComfyImageSize? size;
}

/// 仅活动任务驻留内存；调用方必须在聊天生成期间保活。配置/图在开始时冻结。
class ComfyTasksNotifier extends Notifier<Map<String, ComfyTask>> {
  final _clients = <ComfyClient>{};
  @override
  Map<String, ComfyTask> build() {
    ref.onDispose(() {
      for (final client in _clients) {
        client.close();
      }
      _clients.clear();
    });
    return const {};
  }

  Future<ComfyGenerationResult> textToImage({
    required ComfyWorkflow workflow,
    required String prompt,
    Map<String, dynamic> parameters = const {},
    required String conversationId,
    required String toolCallId,
    void Function()? authorize,
    bool Function()? isCancelled,
  }) {
    if (workflow.type != ComfyWorkflowType.textToImage)
      throw const FormatException('请选择文生图预设');
    return _run(
      workflow,
      prompt,
      const [],
      parameters,
      conversationId,
      toolCallId,
      authorize,
      isCancelled,
    );
  }

  Future<ComfyGenerationResult> imageToImage({
    required ComfyWorkflow workflow,
    required String prompt,
    required List<ImageDraft> images,
    Map<String, dynamic> parameters = const {},
    required String conversationId,
    required String toolCallId,
    void Function()? authorize,
    bool Function()? isCancelled,
  }) {
    if (workflow.type != ComfyWorkflowType.imageToImage)
      throw const FormatException('请选择图生图预设');
    return _run(
      workflow,
      prompt,
      List.unmodifiable(images),
      parameters,
      conversationId,
      toolCallId,
      authorize,
      isCancelled,
    );
  }

  Future<ComfyGenerationResult> _run(
    ComfyWorkflow workflow,
    String prompt,
    List<ImageDraft> images,
    Map<String, dynamic> parameters,
    String conversationId,
    String toolCallId,
    void Function()? authorize,
    bool Function()? isCancelled,
  ) async {
    final temporary = isSideChatId(conversationId);
    // 在任何上传之前检查全部绑定、参数及图片数量。
    WorkflowBinding.prepare(
      workflow,
      prompt: prompt,
      images: images.map((_) => 'validate.png').toList(),
      parameters: parameters,
    );
    final effectiveParameters = Map<String, dynamic>.of(parameters);
    final settings = await ref.read(comfySettingsProvider.future);
    if (settings.baseUrl.isEmpty)
      throw const FormatException('请先配置 ComfyUI 服务地址');
    authorize?.call();
    final client = ref.read(comfyClientFactoryProvider)(settings.baseUrl);
    _clients.add(client);
    final taskId = const Uuid().v4();
    String? promptId;
    String? nodeId, sizeDescription;
    int? step, totalSteps;
    bool progressConnected = true;
    final earlyProgress = <ComfyProgress>[];
    ComfyImageSize? outputSize;
    var currentPhase = 'preparing';
    void phase(String phase) {
      currentPhase = phase;
      if (ref.mounted)
        state = {
          ...state,
          taskId: ComfyTask(
            id: taskId,
            conversationId: conversationId,
            toolCallId: toolCallId,
            phase: phase,
            promptId: promptId,
            nodeId: nodeId,
            step: step,
            totalSteps: totalSteps,
            progressConnected: progressConnected,
            sizeDescription: sizeDescription,
          ),
        };
    }

    void check() {
      if (!ref.mounted || isCancelled?.call() == true)
        throw ComfyException(
          promptId == null ? 'cancelled' : 'pending',
          promptId == null ? '生成已取消' : '已停止等待，后端任务可能继续执行',
          promptId: promptId,
        );
      authorize?.call();
    }

    phase('preparing');
    try {
      if (WorkflowBinding.sizesFirstImage(workflow)) {
        final first = await comfyImageSize(images.first.bytes);
        final width = effectiveParameters['width'] as int?;
        final height = effectiveParameters['height'] as int?;
        final requestedW =
            width ??
            (height == null
                ? first.width
                : (first.width * height / first.height).round());
        final requestedH =
            height ??
            (width == null
                ? first.height
                : (first.height * width / first.width).round());
        outputSize = ComfyImageSize.fit(
          requestedW,
          requestedH,
          settings.maxImagePixels,
          WorkflowBinding.sizeMultiple(workflow),
        );
        sizeDescription = '目标 $requestedW×$requestedH → 实际 $outputSize';
      } else if (workflow.bindings.containsKey('width') &&
          workflow.bindings.containsKey('height')) {
        final width =
            effectiveParameters['width'] as int? ??
            WorkflowBinding.defaultDimension(workflow, 'width');
        final height =
            effectiveParameters['height'] as int? ??
            WorkflowBinding.defaultDimension(workflow, 'height');
        if (width == null || height == null) {
          throw const FormatException('无法解析画布默认尺寸，请显式提供 width 和 height');
        }
        outputSize = ComfyImageSize.fit(
          width,
          height,
          settings.maxImagePixels,
          8,
        );
        effectiveParameters.addAll({
          'width': outputSize.width,
          'height': outputSize.height,
        });
        sizeDescription = '目标 $width×$height → 实际 $outputSize';
      }
      phase('preparing');
      final uploaded = <String>[];
      for (var i = 0; i < images.length; i++) {
        final image = images[i];
        check();
        phase('preparing');
        final original = await comfyImageSize(image.bytes);
        final canvas =
            i == 0 && WorkflowBinding.sizesFirstImage(workflow)
                ? outputSize!
                : ComfyImageSize.fit(
                  original.width,
                  original.height,
                  settings.maxImagePixels,
                  WorkflowBinding.sizeMultiple(workflow),
                );
        final bytes = await prepareComfyImage(image.bytes, original, canvas);
        check();
        phase('uploading');
        uploaded.add(await client.upload(bytes, '${const Uuid().v4()}.png'));
      }
      final graph = WorkflowBinding.prepare(
        workflow,
        prompt: prompt,
        images: uploaded,
        parameters: effectiveParameters,
      );
      check();
      void progress(ComfyProgress event) {
        if (currentPhase == 'saving') return;
        if (event.connected != null) {
          progressConnected = event.connected!;
          phase(currentPhase);
          return;
        }
        if (promptId == null) {
          if (earlyProgress.length == 64) earlyProgress.removeAt(0);
          earlyProgress.add(event);
          return;
        }
        if (event.promptId != promptId) return;
        if (event.executing || nodeId != event.nodeId) {
          step = totalSteps = null;
        }
        nodeId = event.nodeId;
        if (event.value != null) {
          step = event.value;
          totalSteps = event.max;
        }
        phase('running');
      }

      await client.watchProgress(taskId, progress);
      check();
      phase('submitting');
      promptId = await client.submit(graph, taskId);
      phase('queued');
      for (final event in earlyProgress) {
        progress(event);
      }
      earlyProgress.clear();
      final files = await client.waitForImages(
        promptId,
        workflow.bindings['result']['nodeId'] as String,
        isCancelled: () {
          check();
          return false;
        },
        onPhase: phase,
      );
      check();
      phase('saving');
      final drafts = <ImageDraft>[];
      for (final file in files) {
        check();
        final bytes = await client.download(
          file,
          maxBytes: Attachment.maxImageBytes,
        );
        try {
          drafts.add(
            await AttachmentRepository.prepareImage(
              bytes,
              name: file.filename,
              purpose: AttachmentPurpose.messages,
            ),
          );
        } catch (_) {
          throw ComfyException(
            'save_failed',
            '生成结果无法保存为图片附件',
            promptId: promptId,
          );
        }
      }
      final saved = <String>[];
      for (final draft in drafts) {
        check();
        try {
          if (temporary) {
            ref.read(chatImagesProvider).retainTemporary(conversationId, [
              draft,
            ]);
          } else {
            await (await ref.read(
              attachmentRepositoryProvider.future,
            )).save(draft);
          }
          saved.add(draft.reference);
        } catch (_) {
          throw ComfyException(
            'save_failed',
            '图片附件保存失败，请根据 prompt_id 核对结果',
            promptId: promptId,
          );
        }
      }
      return ComfyGenerationResult(
        promptId,
        List.unmodifiable(saved),
        size: outputSize,
      );
    } on ComfyException catch (error) {
      throw ComfyException(
        error.code,
        error.message,
        promptId: error.promptId ?? promptId,
        details: error.details,
      );
    } on FormatException catch (error) {
      if (promptId == null) rethrow;
      throw ComfyException(
        currentPhase == 'saving' ? 'save_failed' : 'pending',
        error.message.toString(),
        promptId: promptId,
      );
    } catch (_) {
      throw ComfyException(
        currentPhase == 'saving'
            ? 'save_failed'
            : promptId == null
            ? 'unavailable'
            : 'pending',
        currentPhase == 'saving'
            ? '结果保存失败，请根据 prompt_id 核对后端结果'
            : '任务结果无法确认，请检查后端任务',
        promptId: promptId,
      );
    } finally {
      client.close();
      _clients.remove(client);
      if (ref.mounted) state = {...state}..remove(taskId);
    }
  }
}
