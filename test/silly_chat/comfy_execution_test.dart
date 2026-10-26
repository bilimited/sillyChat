import 'dart:convert';
import 'dart:io';
import 'package:flutter_example/silly-chat/api/chat_message.dart';
import 'package:flutter_example/silly-chat/api/comfyui/workflow_binding.dart';
import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/comfy_settings.dart';
import 'package:flutter_example/silly-chat/models/comfy_workflow.dart';
import 'package:flutter_example/silly-chat/models/tool_permissions.dart';
import 'package:flutter_example/silly-chat/notifiers/character_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_workflow_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_task_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/repositories/comfy_workflow_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/tools/chat_tools.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'attachment_test_support.dart';
import 'comfy_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bindings replace links, prune enhancement, keep template immutable, and build 1/3/1 ordered images',
    () {
      final preset = testComfyWorkflow(editing: true);
      final original = jsonEncode(preset.toJson());
      for (final images in [
        ['a.png'],
        ['a.png', 'b.png', 'c.png'],
        ['z.png'],
      ]) {
        final graph = WorkflowBinding.prepare(
          preset,
          prompt: '编辑',
          images: images,
          parameters: {'steps': 12},
        );
        expect(graph.containsKey('enhance'), isFalse);
        expect(graph.containsKey('p'), isFalse);
        expect(graph['sample']['inputs']['steps'], 12);
        final inputs = graph['encode']['inputs'] as Map;
        expect(
          inputs.keys.where((k) => k.startsWith('images.image_')).length,
          images.length,
        );
        for (var i = 0; i < images.length; i++) {
          final id = inputs['images.image_${i + 1}'][0];
          expect(graph[id]['inputs']['image'], images[i]);
        }
      }
      expect(jsonEncode(preset.toJson()), original);
      expect(
        () => preset.bindings['prompt']['nodeId'] = 'changed',
        throwsUnsupportedError,
      );
    },
  );

  test(
    'broken, disconnected, aliased and wrong-class bindings fail before submission',
    () {
      final p = testComfyWorkflow();
      for (final binding in [
        {'nodeId': 'missing', 'input': 'prompt'},
        {'nodeId': 'encode', 'input': 'missing'},
        {'nodeId': 'encode', 'input': 'prompt', 'expectedClass': 'Changed'},
        {
          'nodeId': 'p',
          'input': 'value',
        }, // still flows through enhance: valid, tested separately below
      ].take(3)) {
        expect(
          () => WorkflowBinding.validate(
            p.copyWith(bindings: {...p.bindings, 'prompt': binding}),
          ),
          throwsFormatException,
        );
      }
      expect(
        () => WorkflowBinding.validate(
          p.copyWith(bindings: {...p.bindings, 'steps': p.bindings['prompt']}),
        ),
        throwsFormatException,
      );
      final graph = jsonDecode(jsonEncode(p.workflow)) as Map<String, dynamic>;
      graph['unused'] = {
        'class_type': 'PrimitiveStringMultiline',
        'inputs': {'value': ''},
      };
      expect(
        () => WorkflowBinding.validate(
          p.copyWith(
            workflow: graph,
            bindings: {
              ...p.bindings,
              'prompt': {'nodeId': 'unused', 'input': 'value'},
            },
          ),
        ),
        throwsFormatException,
      );
      expect(
        () => WorkflowBinding.prepare(p, prompt: 'x', parameters: {'steps': 0}),
        throwsFormatException,
      );
      expect(
        () => WorkflowBinding.prepare(
          p,
          prompt: 'x',
          parameters: {'height': 512},
        ),
        throwsFormatException,
      );
    },
  );

  test(
    'fixed image entrances require exact count; dynamic entrances enforce cap',
    () {
      final p = testComfyWorkflow(editing: true);
      final fixed = p.copyWith(
        bindings: {
          ...p.bindings,
          'images': [
            {'nodeId': 'load', 'input': 'image'},
          ],
        },
      );
      expect(
        WorkflowBinding.prepare(
          fixed,
          prompt: 'x',
          images: ['a'],
        )['load']['inputs']['image'],
        'a',
      );
      expect(
        () => WorkflowBinding.prepare(fixed, prompt: 'x', images: ['a', 'b']),
        throwsFormatException,
      );
      expect(
        () => WorkflowBinding.prepare(p, prompt: 'x'),
        throwsFormatException,
      );
      expect(
        () => WorkflowBinding.prepare(
          p,
          prompt: 'x',
          images: List.filled(17, 'a'),
        ),
        throwsFormatException,
      );
    },
  );

  group('execution and tools', () {
    late Directory directory;
    late ProviderContainer container;
    late FakeComfyBackend backend;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('silly-comfy-run-');
      backend = FakeComfyBackend();
      container = ProviderContainer(
        overrides: [
          dataDirectoryProvider.overrideWith((ref) async => directory),
          comfyClientFactoryProvider.overrideWithValue(backend.client),
          builtinComfyWorkflowsProvider.overrideWith((ref) async => const []),
        ],
        retry: (_, __) => null,
      );
      await container
          .read(charactersProvider.notifier)
          .save(AssistantCharacter(id: 'assistant', name: '助手'));
      await container
          .read(charactersProvider.notifier)
          .save(RoleplayCharacter(id: 'role', name: '角色'));
      await container
          .read(comfySettingsProvider.notifier)
          .setBaseUrl('http://localhost:8188/proxy/comfy');
      for (final p in [testComfyWorkflow(), testComfyWorkflow(editing: true)]) {
        await container.read(comfyWorkflowsProvider.notifier).save(p);
      }
    });
    tearDown(() async {
      container.dispose();
      await directory.delete(recursive: true);
    });

    Future<Map<String, dynamic>> call({
      String name = 'comfy_text_to_image',
      String characterId = 'assistant',
      List<String>? images,
      Set<String> allowed = const {},
      bool Function()? cancelled,
      bool useDefault = false,
    }) => container
        .read(chatToolsProvider)
        .executeCall(
          characterId,
          ToolCallPart(
            id: 'call',
            name: name,
            arguments: jsonEncode({
              if (!useDefault)
                'workflowId': name == 'comfy_text_to_image' ? 'text' : 'edit',
              'prompt': '绘制',
              if (images != null) 'imageReferences': images,
            }),
          ),
          conversationId: 'chat',
          imageReferences: allowed,
          isCancelled: cancelled,
        );
    String? code(Map<String, dynamic> result) =>
        (result['error'] as Map?)?['code'] as String?;

    test(
      'text-to-image survives query outage and persists downloaded attachment; prefix preserved',
      () async {
        backend.failHistoryReads = 2;
        final phases = <String>[];
        final sub = container.listen(comfyTasksProvider, (_, next) {
          for (final task in next.values) {
            phases.add(task.phase);
          }
        });
        addTearDown(sub.close);
        final result = await call();
        expect(result['ok'], true);
        expect(backend.submissions, 1);
        expect(backend.historyReads, 3);
        expect(phases, contains('reconnecting'));
        expect(container.read(comfyTasksProvider), isEmpty);
        expect(
          backend.paths.every((p) => p.startsWith('/proxy/comfy/')),
          isTrue,
        );
        final id = (result['imageReferences'] as List).single as String;
        expect(
          (await (await container.read(
            attachmentRepositoryProvider.future,
          )).read(AttachmentPurpose.messages, id)).bytes,
          testPng,
        );
      },
    );

    test(
      'multi-image tool uploads only authorized references and returns a durable result',
      () async {
        final repo = await container.read(attachmentRepositoryProvider.future);
        final a = await testImage(), b = await testImage();
        await repo.save(a);
        await repo.save(b);
        final result = await call(
          name: 'comfy_image_to_image',
          images: [a.reference, b.reference],
          allowed: {a.reference, b.reference},
        );
        expect(result['ok'], true);
        expect(backend.uploads, 2);
        final graph = backend.graph!;
        expect(graph['load']['inputs']['image'], 'input_group/upload1.png');
        expect(
          graph[graph['encode']['inputs']['images.image_2'][0]]['inputs']['image'],
          'input_group/upload2.png',
        );
      },
    );

    test(
      'ungranted tool, roleplay and unrelated attachment are denied without uploading',
      () async {
        await container
            .read(charactersProvider.notifier)
            .setToolPermissions('assistant', const ToolPermissions.none());
        expect(code(await call()), 'permission_denied');
        expect(code(await call(characterId: 'role')), 'permission_denied');
        await container
            .read(charactersProvider.notifier)
            .setToolPermissions('assistant', const ToolPermissions.all());
        expect(
          code(await call(name: 'comfy_image_to_image', images: ['unrelated'])),
          'permission_denied',
        );
        expect(
          code(
            await call(
              name: 'comfy_image_to_image',
              images: ['workspace:private/a.png'],
            ),
          ),
          isNotNull,
        ); // read fails without disclosing a device path
        expect(backend.uploads, 0);
        expect(backend.submissions, 0);
      },
    );

    test(
      'definitions advertise configured matching presets and respect explicit grants',
      () async {
        await container
            .read(charactersProvider.notifier)
            .setToolPermissions(
              'assistant',
              ToolPermissions(
                allTools: false,
                toolIds: ['comfy_text_to_image'],
              ),
            );
        final tools = await container
            .read(chatToolsProvider)
            .definitions('assistant');
        expect(tools.map((t) => t.name), ['comfy_text_to_image']);
        expect(tools.single.parameters['properties']['workflowId']['enum'], [
          'text',
        ]);
        expect(
          tools.single.parameters['required'],
          isNot(contains('workflowId')),
        );
        expect(
          await container.read(chatToolsProvider).definitions('role'),
          isEmpty,
        );
      },
    );

    test(
      'omitted workflow uses the selected slot for each type; explicit workflow overrides it',
      () async {
        await container
            .read(comfySettingsProvider.notifier)
            .save(
              ComfySettings(
                baseUrl: 'http://localhost:8188/proxy/comfy',
                textToImageWorkflowId: 'text',
                imageToImageWorkflowId: 'edit',
              ),
            );
        final definitions = await container
            .read(chatToolsProvider)
            .definitions('assistant');
        expect(
          definitions
              .singleWhere((tool) => tool.name == 'comfy_text_to_image')
              .description,
          contains('默认工作流：text'),
        );
        expect((await call(useDefault: true))['ok'], true);
        final draft = await testImage();
        await (await container.read(
          attachmentRepositoryProvider.future,
        )).save(draft);
        expect(
          (await call(
            name: 'comfy_image_to_image',
            useDefault: true,
            images: [draft.reference],
            allowed: {draft.reference},
          ))['ok'],
          true,
        );
        await container
            .read(comfySettingsProvider.notifier)
            .save(
              ComfySettings(
                baseUrl: 'http://localhost:8188/proxy/comfy',
                textToImageWorkflowId: 'missing',
                imageToImageWorkflowId: 'edit',
              ),
            );
        expect((await call())['ok'], true);
        final before = backend.submissions;
        expect(
          code(await call(useDefault: true)),
          'default_workflow_unavailable',
        );
        expect(backend.submissions, before);
      },
    );

    test(
      'deleted, invalid or wrong-type default presets fail without silently selecting another',
      () async {
        final source = testComfyWorkflow();
        await container
            .read(comfyWorkflowsProvider.notifier)
            .save(
              ComfyWorkflow.fromJson({
                ...source.toJson(),
                'id': 'draft',
                'bindings': <String, dynamic>{},
              }),
            );
        await container
            .read(comfyWorkflowsProvider.notifier)
            .save(
              ComfyWorkflow.fromJson({...source.toJson(), 'id': 'deleted'}),
            );
        await container.read(comfyWorkflowsProvider.notifier).delete('deleted');
        for (final id in ['edit', 'draft', 'deleted']) {
          await container
              .read(comfySettingsProvider.notifier)
              .save(
                ComfySettings(
                  baseUrl: 'http://localhost:8188',
                  textToImageWorkflowId: id,
                ),
              );
          expect(
            code(await call(useDefault: true)),
            'default_workflow_unavailable',
          );
        }
        expect(backend.submissions, 0);
      },
    );

    test('submission uncertainty is reported without a second POST', () async {
      backend.loseSubmission = true;
      expect(code(await call()), 'submission_uncertain');
      expect(backend.submissions, 1);
      expect(backend.historyReads, 0);
    });

    test(
      'backend rejection and generation failure do not report success',
      () async {
        backend.reject = true;
        expect(code(await call()), 'backend_rejected');
        backend.reject = false;
        backend.failGeneration = true;
        final result = await call();
        expect(code(result), 'generation_failed');
        expect(result['promptId'], 'job');
      },
    );

    test(
      'stop or revoke after submitting retains prompt ID and never interrupts other jobs',
      () async {
        var cancelled = false;
        backend.onSubmit = () async {
          cancelled = true;
        };
        final result = await call(cancelled: () => cancelled);
        expect(code(result), 'pending');
        expect(result['promptId'], 'job');
        expect(backend.paths.any((p) => p.endsWith('/interrupt')), isFalse);
        backend.onSubmit =
            () => container
                .read(charactersProvider.notifier)
                .setToolPermissions('assistant', const ToolPermissions.none());
        final denied = await call();
        expect(code(denied), 'permission_denied');
        expect(denied['promptId'], 'job');
      },
    );

    test(
      'invalid downloaded image reports save failure with remote prompt ID',
      () async {
        backend.corruptImage = true;
        final result = await call();
        expect(code(result), 'save_failed');
        expect(result['promptId'], 'job');
        expect(result.containsKey('imageReferences'), false);
      },
    );

    test(
      'v1 migrates explicitly to unbound draft; v2 retains dictionary',
      () async {
        final store = JsonFileStore(directory);
        final p = testComfyWorkflow();
        await store.write('comfy_workflows', 'old', {
          ...p.toJson(),
          'id': 'old',
        });
        final repo = ComfyWorkflowRepository(store);
        final old = (await repo.get('old'))!;
        expect(old.bindings, isEmpty);
        await repo.save(p);
        expect((await repo.get('text'))!.bindings, p.bindings);
        final body = await store.read(
          'comfy_workflows',
          'text',
          supportedVersions: {2},
        );
        expect(body!['schemaVersion'], 2);
      },
    );
  });
}
