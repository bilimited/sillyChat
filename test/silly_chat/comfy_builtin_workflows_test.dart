import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/api/comfyui/workflow_binding.dart';
import 'package:flutter_example/silly-chat/models/comfy_workflow.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_workflow_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/comfy_workflow_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late JsonFileStore store;
  late ProviderContainer container;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-comfy-builtins-');
    store = JsonFileStore(directory);
    container = ProviderContainer(
      overrides: [jsonFileStoreProvider.overrideWith((ref) async => store)],
      retry: (_, __) => null,
    );
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'packaged Qwen workflows bind real inputs, skip enhancement and prepare ordered multi-image graphs',
    () async {
      final defaults = await container.read(
        builtinComfyWorkflowsProvider.future,
      );
      expect(defaults.map((p) => p.name), [
        'QwenImage1（文生图）',
        'QwenEdit1（图生图）',
      ]);
      final text = defaults.singleWhere(
        (p) => p.type == ComfyWorkflowType.textToImage,
      );
      final textGraph = WorkflowBinding.prepare(
        text,
        prompt: '湖边小屋',
        parameters: {
          'negativePrompt': 'blur',
          'steps': 20,
          'seed': 42,
          'width': 768,
          'height': 1024,
        },
      );
      expect(textGraph['459:452']['inputs']['prompt'], '湖边小屋');
      expect(textGraph['487']['inputs']['value'], 'blur');
      expect(textGraph['488']['inputs']['value'], 20);
      expect(textGraph['489']['inputs']['value'], 42);
      expect(textGraph['459:456']['inputs']['width'], 768);
      expect(textGraph['459:456']['inputs']['height'], 1024);
      expect(textGraph['461']['class_type'], 'SaveImageAdvanced');
      final edit = defaults.singleWhere(
        (p) => p.type == ComfyWorkflowType.imageToImage,
      );
      expect(edit.workflow['516']['inputs']['value'], 25);
      expect(edit.workflow['470']['inputs']['image'], 'input.png');
      final original = jsonEncode(edit.toJson());
      for (final count in [1, 3, 16, 1]) {
        final images = List.generate(count, (i) => 'uploaded_$i.png');
        final graph = WorkflowBinding.prepare(
          edit,
          prompt: '更换背景',
          images: images,
        );
        expect(graph['459:474']['inputs']['prompt'], '更换背景');
        expect(graph['459:458']['inputs']['latent_image'], ['459:474', 2]);
        expect(graph['516']['inputs']['value'], 25);
        expect(graph.containsKey('459:456'), false); // 不再依赖自定义尺寸分支。
        final inputs = graph['459:474']['inputs'] as Map;
        expect(
          inputs.keys.where((key) => key.startsWith('images.image_')),
          hasLength(count),
        );
        for (var i = 0; i < count; i++) {
          final nodeId = inputs['images.image_${i + 1}'][0];
          expect(graph[nodeId]['inputs']['image'], images[i]);
        }
        expect(
          graph.values.any(
            (node) => {
              'TextGenerate',
              'PreviewAny',
              'ComfySwitchNode',
              'BatchImagesNode',
              'ImageCompare',
            }.contains(node['class_type']),
          ),
          false,
        );
      }
      expect(
        textGraph.values.any(
          (node) => {
            'TextGenerate',
            'PreviewAny',
            'ComfySwitchNode',
          }.contains(node['class_type']),
        ),
        false,
      );
      expect(jsonEncode(edit.toJson()), original);
      expect(
        () => WorkflowBinding.prepare(
          edit,
          prompt: 'x',
          images: List.filled(17, 'input.png'),
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'builtins are read-only, always current and never copied into data files',
    () async {
      final defaults = await container.read(
        builtinComfyWorkflowsProvider.future,
      );
      final custom = ComfyWorkflow.fromJson({
        ...defaults.first.toJson(),
        'id': 'custom',
        'name': '自定义',
      });
      await ComfyWorkflowRepository(store).save(custom);
      // Previous editable builtin copies and initialization markers have no authority.
      await store.write('comfy_workflows', defaults.first.id, {
        ...defaults.first.toJson(),
        'name': '旧副本',
      }, schemaVersion: 2);
      final broken = File(
        '${directory.path}/comfy_workflows/${defaults.last.id}.json',
      );
      await broken.writeAsString('{');
      await store.write('settings', 'comfy_workflow_defaults', {
        'initialized': true,
      }, schemaVersion: 99);
      final repository = await container.read(
        comfyWorkflowRepositoryProvider.future,
      );
      final collection = await container.read(comfyWorkflowsProvider.future);
      expect(collection.items.map((p) => p.name), [
        ...defaults.map((p) => p.name),
        '自定义',
      ]);
      expect(collection.issues, isEmpty);
      expect(
        (await repository.get(defaults.first.id))!.name,
        defaults.first.name,
      );
      final notifier = container.read(comfyWorkflowsProvider.notifier);
      await expectLater(
        notifier.save(defaults.first.copyWith(name: '修改')),
        throwsFormatException,
      );
      await expectLater(
        notifier.delete(defaults.first.id),
        throwsFormatException,
      );
      expect(await broken.readAsString(), '{');
      expect(await store.read('settings', 'comfy_workflow_sizes'), isNull);
      await notifier.save(custom.copyWith(name: '更新自定义'));
      expect((await repository.get(custom.id))!.name, '更新自定义');
      await notifier.delete(custom.id);
      expect(
        (await repository.list()).items.map((p) => p.id),
        defaults.map((p) => p.id),
      );
      // An updated catalog is immediately authoritative, without an upgrade marker.
      final updated = ComfyWorkflowRepository(
        store,
        builtins: [defaults.first.copyWith(name: '随包更新'), defaults.last],
      );
      expect((await updated.get(defaults.first.id))!.name, '随包更新');
    },
  );

  test(
    'fresh installations expose builtins without writing preset files or initialization markers',
    () async {
      final repository = await container.read(
        comfyWorkflowRepositoryProvider.future,
      );
      expect((await repository.list()).items, hasLength(2));
      expect(await store.ids('comfy_workflows'), isEmpty);
      expect(await store.ids('settings'), isEmpty);
    },
  );
}
