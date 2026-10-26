import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:flutter_example/silly-chat/api/comfyui/comfy_client.dart';
import 'package:flutter_example/silly-chat/models/comfy_workflow.dart';
import 'attachment_test_support.dart';

ComfyWorkflow testComfyWorkflow({bool editing = false}) => ComfyWorkflow(
  id: editing ? 'edit' : 'text',
  name: editing ? '编辑' : '绘图',
  type:
      editing ? ComfyWorkflowType.imageToImage : ComfyWorkflowType.textToImage,
  workflow: {
    'p': {
      'class_type': 'PrimitiveStringMultiline',
      'inputs': {'value': 'old'},
    },
    'enhance': {
      'class_type': 'TextGenerate',
      'inputs': {
        'prompt': ['p', 0],
      },
    },
    'clip': {
      'class_type': 'CLIPLoader',
      'inputs': {'clip_name': 'qwen.safetensors', 'type': 'qwen_image'},
    },
    'model': {
      'class_type': 'UNETLoader',
      'inputs': {'unet_name': 'qwen.safetensors'},
    },
    'vae': {
      'class_type': 'VAELoader',
      'inputs': {'vae_name': 'qwen_vae.safetensors'},
    },
    'encode': {
      'class_type': 'TextEncodeQwenImage21',
      'inputs': {
        'prompt': ['enhance', 0],
        'negative_prompt': '',
        'resolution': 1024,
        'clip': ['clip', 0],
        if (editing) ...{
          'images.image_1': ['load', 0],
          'vae': ['vae', 0],
        },
      },
    },
    'sample': {
      'class_type': 'KSampler',
      'inputs': {
        'model': ['model', 0],
        'positive': ['encode', 0],
        'negative': ['encode', 1],
        'latent_image': ['encode', 2],
        'steps': 25,
        'seed': 0,
        'cfg': 1,
        'denoise': 1,
        'sampler_name': 'euler',
        'scheduler': 'simple',
      },
    },
    'decode': {
      'class_type': 'VAEDecode',
      'inputs': {
        'samples': ['sample', 0],
        'vae': ['vae', 0],
      },
    },
    'out': {
      'class_type': 'SaveImage',
      'inputs': {
        'images': ['decode', 0],
        'filename_prefix': 'test',
      },
    },
    if (editing)
      'load': {
        'class_type': 'LoadImage',
        'inputs': {'image': 'old.png'},
      },
  },
  bindings: {
    'prompt': {
      'nodeId': 'encode',
      'input': 'prompt',
      'expectedClass': 'TextEncodeQwenImage21',
    },
    'steps': {'nodeId': 'sample', 'input': 'steps'},
    'seed': {'nodeId': 'sample', 'input': 'seed'},
    'result': {'nodeId': 'out', 'field': 'images'},
    if (editing)
      'images': {
        'nodeId': 'encode',
        'inputPrefix': 'images.image_',
        'loaderNodeId': 'load',
        'maxCount': 16,
      },
  },
);

class FakeComfyBackend {
  int submissions = 0, uploads = 0, historyReads = 0, failHistoryReads = 0;
  bool reject = false,
      corruptImage = false,
      loseSubmission = false,
      failGeneration = false,
      waiting = false;
  Map<String, dynamic>? graph;
  final paths = <String>[];
  final uploadedImages = <Uint8List>[];
  Future<void> Function()? onSubmit;
  ComfyClient client(String baseUrl) => _RecordingClient(
    baseUrl,
    uploadedImages: uploadedImages,
    enableProgress: false,
    pollInterval: Duration.zero,
    executionTimeout: const Duration(seconds: 2),
    httpClient: MockClient((request) async {
      paths.add(request.url.path);
      http.Response json(Object body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: {'content-type': 'application/json'},
      );
      if (request.url.path.endsWith('/upload/image')) {
        uploads++;
        return json({
          'name': 'upload$uploads.png',
          'subfolder': 'input_group',
          'type': 'input',
        });
      }
      if (request.url.path.endsWith('/prompt')) {
        submissions++;
        graph = jsonDecode(request.body)['prompt'] as Map<String, dynamic>;
        await onSubmit?.call();
        if (loseSubmission) throw http.ClientException('response lost');
        if (reject)
          return json({
            'error': {'type': 'prompt_outputs_failed_validation'},
            'node_errors': {
              'sample': {'errors': []},
            },
          }, 400);
        return json({'prompt_id': 'job', 'node_errors': {}});
      }
      if (request.url.path.endsWith('/history/job')) {
        if (historyReads++ < failHistoryReads)
          throw http.ClientException('offline');
        if (waiting) return json({});
        return json({
          'job': {
            'status': {
              'status_str': failGeneration ? 'error' : 'success',
              'completed': !failGeneration,
            },
            'outputs': {
              'out': {
                'images': [
                  {'filename': 'output.png', 'subfolder': '', 'type': 'output'},
                ],
              },
            },
          },
        });
      }
      if (request.url.path.endsWith('/queue'))
        return json({
          'queue_running': [
            [0, 'job'],
          ],
          'queue_pending': [],
        });
      if (request.url.path.endsWith('/view'))
        return http.Response.bytes(corruptImage ? [1, 2, 3] : testPng, 200);
      return json({}, 404);
    }),
  );
}

class _RecordingClient extends ComfyClient {
  _RecordingClient(
    super.baseUrl, {
    required this.uploadedImages,
    super.enableProgress,
    super.pollInterval,
    super.executionTimeout,
    super.httpClient,
  });
  final List<Uint8List> uploadedImages;
  @override
  Future<String> upload(Uint8List bytes, String filename) {
    uploadedImages.add(Uint8List.fromList(bytes));
    return super.upload(bytes, filename);
  }
}
