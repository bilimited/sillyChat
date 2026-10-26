import 'dart:convert';
import 'dart:io';

import 'package:flutter_example/silly-chat/models/comfy_settings.dart';
import 'package:flutter_example/silly-chat/models/comfy_workflow.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_workflow_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/comfy_settings_repository.dart';
import 'package:flutter_example/silly-chat/repositories/comfy_workflow_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> graph() => {
  '6': {
    'class_type': 'CLIPTextEncode',
    'inputs': {
      'text': 'hello',
      'clip': ['4', 1],
    },
    '_meta': {'title': '提示词'},
  },
};

class FailingWorkflowRepository extends ComfyWorkflowRepository {
  FailingWorkflowRepository(super.store);
  @override
  Future<void> save(ComfyWorkflow entity) async =>
      throw const FileSystemException('写入失败');
}

void main() {
  test('workflow freezes nested JSON and validates API export structure', () {
    final source = graph();
    final workflow = ComfyWorkflow(
      id: 'one',
      name: '风景',
      type: ComfyWorkflowType.textToImage,
      workflow: source,
    );
    source['6']['inputs']['text'] = 'changed';
    expect(workflow.workflow['6']['inputs']['text'], 'hello');
    expect(
      () => workflow.workflow['6']['inputs']['clip'].clear(),
      throwsUnsupportedError,
    );
    expect(
      ComfyWorkflow.fromJson(workflow.toJson()).toJson(),
      workflow.toJson(),
    );
    for (final invalid in <Map<String, dynamic>>[
      {},
      {'nodes': []},
      {
        '1': {'class_type': 'X', 'inputs': []},
      },
    ]) {
      expect(
        () => ComfyWorkflow(
          id: 'x',
          name: 'x',
          type: ComfyWorkflowType.imageToImage,
          workflow: invalid,
        ),
        throwsFormatException,
      );
    }
    expect(
      () => ComfyWorkflow(
        id: 'x',
        name: ' ',
        type: ComfyWorkflowType.textToImage,
        workflow: graph(),
      ),
      throwsFormatException,
    );
    expect(
      () => ComfyWorkflow.fromJson({...workflow.toJson(), 'type': 'future'}),
      throwsArgumentError,
    );
  });

  test(
    'service URL supports unset and proxy prefixes, rejects invalid addresses',
    () {
      expect(ComfySettings().baseUrl, '');
      expect(
        ComfySettings(baseUrl: ' https://example.com/comfy/ ').baseUrl,
        'https://example.com/comfy',
      );
      expect(
        ComfySettings(baseUrl: 'http://[::1]:8188').baseUrl,
        'http://[::1]:8188',
      );
      for (final invalid in [
        'localhost:8188',
        'ws://example.com',
        'https://',
        'https://user:pass@example.com',
        'https://example.com?key=x',
        'https://example.com#x',
      ]) {
        expect(() => ComfySettings(baseUrl: invalid), throwsFormatException);
      }
    },
  );

  group('persistence and state', () {
    late Directory directory;
    late JsonFileStore store;
    late ProviderContainer container;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('silly-comfy-');
      store = JsonFileStore(directory);
      container = ProviderContainer(
        overrides: [
          jsonFileStoreProvider.overrideWith((ref) async => store),
          builtinComfyWorkflowsProvider.overrideWith((ref) async => const []),
        ],
      );
    });
    tearDown(() async {
      container.dispose();
      await directory.delete(recursive: true);
    });

    test(
      'CRUD and settings survive restart; category derives from shared state',
      () async {
        final notifier = container.read(comfyWorkflowsProvider.notifier);
        final created = await notifier.create(
          '风景',
          type: ComfyWorkflowType.textToImage,
          workflow: graph(),
        );
        await notifier.save(
          created.copyWith(name: '修改', type: ComfyWorkflowType.imageToImage),
        );
        expect(
          container
              .read(comfyWorkflowsByTypeProvider(ComfyWorkflowType.textToImage))
              .requireValue
              .items,
          isEmpty,
        );
        expect(
          container
              .read(
                comfyWorkflowsByTypeProvider(ComfyWorkflowType.imageToImage),
              )
              .requireValue
              .items
              .single
              .name,
          '修改',
        );
        await container
            .read(comfySettingsProvider.notifier)
            .setBaseUrl('http://localhost:8188/');
        final restarted = JsonFileStore(directory);
        expect(
          (await ComfyWorkflowRepository(restarted).get(created.id))!.workflow,
          graph(),
        );
        expect(
          (await ComfySettingsRepository(restarted).load()).baseUrl,
          'http://localhost:8188',
        );
        final json = jsonDecode(
          await File(
            '${directory.path}/comfy_workflows/${created.id}.json',
          ).readAsString(),
        );
        expect(json['schemaVersion'], 2);
        await notifier.delete(created.id);
        expect(
          (await ComfyWorkflowRepository(restarted).list()).items,
          isEmpty,
        );
      },
    );

    test(
      'bad workflow files are isolated and unchanged, including unknown versions and ID mismatch',
      () async {
        final repository = ComfyWorkflowRepository(store);
        final entity = ComfyWorkflow(
          id: 'good',
          name: '可读',
          type: ComfyWorkflowType.textToImage,
          workflow: graph(),
        );
        await repository.save(entity);
        final broken = File('${directory.path}/comfy_workflows/broken.json');
        await broken.writeAsString('{');
        await store.write('comfy_workflows', 'future', {
          ...entity.toJson(),
          'id': 'future',
        }, schemaVersion: 99);
        await store.write('comfy_workflows', 'mismatch', entity.toJson());
        final result = await repository.list();
        expect(result.items.single.id, 'good');
        expect(
          result.issues.map((issue) => issue.id),
          containsAll(['broken', 'future', 'mismatch']),
        );
        expect(await broken.readAsString(), '{');
      },
    );

    test(
      'failed settings load prevents overwriting corrupt configuration',
      () async {
        await store.write('settings', 'comfyui', {
          'baseUrl': 'http://localhost:8188',
        }, schemaVersion: 99);
        final file = File('${directory.path}/settings/comfyui.json');
        final before = await file.readAsString();
        await expectLater(
          container.read(comfySettingsProvider.future),
          throwsFormatException,
        );
        await expectLater(
          container
              .read(comfySettingsProvider.notifier)
              .setBaseUrl('https://example.com'),
          throwsFormatException,
        );
        expect(await file.readAsString(), before);
      },
    );

    test(
      'failed save reports error and preserves shared workflow state',
      () async {
        final repository = ComfyWorkflowRepository(store);
        final entity = ComfyWorkflow(
          id: 'one',
          name: '原名称',
          type: ComfyWorkflowType.textToImage,
          workflow: graph(),
        );
        await repository.save(entity);
        final failing = ProviderContainer(
          overrides: [
            comfyWorkflowRepositoryProvider.overrideWith(
              (ref) async => FailingWorkflowRepository(store),
            ),
          ],
        );
        addTearDown(failing.dispose);
        await failing.read(comfyWorkflowsProvider.future);
        await expectLater(
          failing
              .read(comfyWorkflowsProvider.notifier)
              .save(entity.copyWith(name: '修改')),
          throwsA(isA<FileSystemException>()),
        );
        expect(
          failing.read(comfyWorkflowsProvider).requireValue.items.single.name,
          '原名称',
        );
        expect((await repository.get('one'))!.name, '原名称');
      },
    );
  });
}
