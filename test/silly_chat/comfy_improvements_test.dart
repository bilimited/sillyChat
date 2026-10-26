import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/api/chat_message.dart' as api;
import 'package:flutter_example/silly-chat/api/comfyui/comfy_client.dart';
import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/models/comfy_settings.dart';
import 'package:flutter_example/silly-chat/models/message_part.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_images.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_image_preparation.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_settings_notifier.dart';
import 'package:flutter_example/silly-chat/notifiers/comfy_task_notifier.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/repositories/comfy_settings_repository.dart';
import 'package:flutter_example/silly-chat/repositories/workspace_repository.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_example/silly-chat/storage/workspace_file_transfer.dart';
import 'package:flutter_example/silly-chat/widgets/tool_call_result.dart';
import 'package:flutter_example/silly-chat/widgets/message_detail_block.dart';
import 'package:flutter_example/silly-chat/widgets/image_attachments.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'attachment_test_support.dart';
import 'comfy_test_support.dart';

Future<Uint8List> redImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const Color(0xffff0000), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    return bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

class _Transfer extends WorkspaceFileTransfer {
  Uint8List? saved;
  @override
  Future<bool> save(
    String name,
    Uint8List bytes, {
    required Directory dataDirectory,
  }) async {
    saved = bytes;
    return true;
  }
}

class _Tasks extends ComfyTasksNotifier {
  @override
  Map<String, ComfyTask> build() => {
    'foreign': const ComfyTask(
      id: 'foreign',
      conversationId: 'other',
      toolCallId: 'call',
      phase: 'running',
      step: 24,
      totalSteps: 25,
    ),
    'current': const ComfyTask(
      id: 'current',
      conversationId: 'chat',
      toolCallId: 'call',
      phase: 'running',
      step: 7,
      totalSteps: 25,
      sizeDescription: '实际 512×512',
    ),
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late ProviderContainer container;
  late FakeComfyBackend backend;
  late _Transfer transfer;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('comfy-improvements-');
    backend = FakeComfyBackend();
    transfer = _Transfer();
    container = ProviderContainer(
      overrides: [
        dataDirectoryProvider.overrideWith((ref) async => directory),
        comfyClientFactoryProvider.overrideWithValue(backend.client),
        workspaceFileTransferProvider.overrideWithValue(transfer),
      ],
      retry: (_, __) => null,
    );
  });
  tearDown(() async {
    container.dispose();
    await directory.delete(recursive: true);
  });

  test(
    'context places each reference immediately before its image; hydration is idempotent',
    () async {
      final first = await testImage();
      final second = await testImage();
      final message = api.ChatMessage(
        role: api.ChatRole.user,
        parts: [
          const api.TextPart('修改第二张'),
          ChatImages.reference(first.reference),
          ChatImages.reference(second.reference),
        ],
      );
      final messages = await container
          .read(chatImagesProvider)
          .hydrate([message], drafts: [first, second]);
      final parts = messages.single.parts;
      expect((parts[1] as api.TextPart).text, '[图片引用：${first.reference}]');
      expect(parts[2], isA<api.ImagePart>());
      expect((parts[3] as api.TextPart).text, '[图片引用：${second.reference}]');
      expect(parts[4], isA<api.ImagePart>());
      expect(
        (await container
            .read(chatImagesProvider)
            .hydrate(messages)).single.parts,
        parts,
      );
      expect(message.parts, hasLength(3));
    },
  );

  test(
    'pixel budgets align down, include padding and handle extreme aspect ratios',
    () {
      for (final width in [1, 31, 1000, 4096, 2000000000]) {
        for (final height in [1, 33, 900, 2048]) {
          final size = ComfyImageSize.fit(width, height, 1024 * 1024, 32);
          expect(size.width % 32, 0);
          expect(size.height % 32, 0);
          expect(size.width * size.height, lessThanOrEqualTo(1024 * 1024));
          expect(size.width, inInclusiveRange(32, 16384));
          expect(size.height, inInclusiveRange(32, 16384));
        }
      }
      expect(
        ComfyImageSize.fit(2048, 2048, 1024 * 1024, 32).toString(),
        '1024×1024',
      );
    },
  );

  test(
    'letterboxing preserves complete image and creates opaque white margins',
    () async {
      final original = await redImage(80, 40);
      final adapted = await prepareComfyImage(
        original,
        const ComfyImageSize(80, 40),
        const ComfyImageSize(64, 64),
      );
      final codec = await ui.instantiateImageCodec(adapted);
      final image = (await codec.getNextFrame()).image;
      try {
        expect(image.width, 64);
        expect(image.height, 64);
        final data =
            (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
        List<int> pixel(int x, int y) =>
            List.generate(4, (i) => data.getUint8((y * 64 + x) * 4 + i));
        expect(pixel(32, 0), [255, 255, 255, 255]);
        expect(pixel(32, 32), [255, 0, 0, 255]);
        expect(pixel(32, 63), [255, 255, 255, 255]);
        expect((await comfyImageSize(original)).toString(), '80×40');
      } finally {
        image.dispose();
        codec.dispose();
      }
    },
  );

  test(
    'legacy settings gain a default budget; saving URL retains budget and v2 is strict',
    () async {
      final store = JsonFileStore(directory);
      await store.write('settings', 'comfyui', {
        'baseUrl': 'http://localhost:8188',
      }, schemaVersion: 1);
      final settings = await container.read(comfySettingsProvider.future);
      expect(settings.maxImagePixels, 1024 * 1024);
      await container
          .read(comfySettingsProvider.notifier)
          .save(
            ComfySettings(
              baseUrl: settings.baseUrl,
              maxImagePixels: 512 * 512,
              textToImageWorkflowId: 'custom-text',
              imageToImageWorkflowId: 'custom-edit',
            ),
          );
      await container
          .read(comfySettingsProvider.notifier)
          .setBaseUrl('http://localhost:8189');
      expect(
        (await ComfySettingsRepository(store).load()).maxImagePixels,
        512 * 512,
      );
      expect(
        (await ComfySettingsRepository(store).load()).textToImageWorkflowId,
        'custom-text',
      );
      expect(
        (await ComfySettingsRepository(store).load()).imageToImageWorkflowId,
        'custom-edit',
      );
      expect(
        (await store.read(
          'settings',
          'comfyui',
          supportedVersions: {3},
        ))!['schemaVersion'],
        3,
      );
      expect(() => ComfySettings(maxImagePixels: 0), throwsFormatException);
      await store.write('settings', 'comfyui', {
        'baseUrl': '',
      }, schemaVersion: 2);
      await expectLater(
        ComfySettingsRepository(store).load(),
        throwsA(anything),
      );
      await store.write('settings', 'comfyui', {
        'baseUrl': '',
        'maxImagePixels': 512 * 512,
      }, schemaVersion: 2);
      final migrated = await ComfySettingsRepository(store).load();
      expect(
        migrated.textToImageWorkflowId,
        ComfySettings().textToImageWorkflowId,
      );
      expect(
        migrated.imageToImageWorkflowId,
        ComfySettings().imageToImageWorkflowId,
      );
      await store.write('settings', 'comfyui', {
        'baseUrl': '',
        'maxImagePixels': 512 * 512,
      }, schemaVersion: 3);
      await expectLater(
        ComfySettingsRepository(store).load(),
        throwsA(anything),
      );
    },
  );

  test(
    'first-image sizing consumes width/height before bindings and uploads adapted copies only',
    () async {
      await container
          .read(comfySettingsProvider.notifier)
          .save(
            ComfySettings(
              baseUrl: 'http://localhost:8188',
              maxImagePixels: 512 * 512,
            ),
          );
      final preset = testComfyWorkflow(editing: true);
      final graph =
          jsonDecode(jsonEncode(preset.workflow)) as Map<String, dynamic>;
      graph['encode']['inputs']['resolution'] = 0;
      final sized = preset.copyWith(
        workflow: graph,
        bindings: {
          ...preset.bindings,
          'imageSize': {'multiple': 32},
        },
      );
      final original = await redImage(80, 40);
      final draft = await AttachmentRepository.prepareImage(
        original,
        name: 'source.png',
        purpose: AttachmentPurpose.messages,
      );
      final result = await container
          .read(comfyTasksProvider.notifier)
          .imageToImage(
            workflow: sized,
            prompt: '编辑',
            images: [draft],
            parameters: {'width': 2048, 'height': 2048},
            conversationId: 'chat',
            toolCallId: 'call',
          );
      expect(result.size.toString(), '512×512');
      expect(
        (await comfyImageSize(backend.uploadedImages.single)).toString(),
        '512×512',
      );
      expect(draft.bytes, original);
      expect(backend.submissions, 1);
      expect(backend.graph!['encode']['inputs'].containsKey('width'), false);
      final sameRatio = await container
          .read(comfyTasksProvider.notifier)
          .imageToImage(
            workflow: sized,
            prompt: '编辑',
            images: [draft],
            parameters: {'width': 256},
            conversationId: 'chat',
            toolCallId: 'call2',
          );
      expect(sameRatio.size.toString(), '256×128');
      final defaultSize = await container
          .read(comfyTasksProvider.notifier)
          .imageToImage(
            workflow: sized,
            prompt: '编辑',
            images: [draft],
            conversationId: 'chat',
            toolCallId: 'call3',
          );
      expect(defaultSize.size.toString(), '64×32');
    },
  );

  test(
    'websocket parses steps, ignores binary data, reconnects and preserves proxy/client routing',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sockets = <WebSocket>[];
      final values = <ComfyProgress>[];
      final done = Completer<void>();
      var connections = 0;
      final subscription = server.listen((request) async {
        expect(request.uri.path, '/proxy/ws');
        expect(request.uri.queryParameters['clientId'], 'unique-task');
        final socket = await WebSocketTransformer.upgrade(request);
        sockets.add(socket);
        connections++;
        socket.add([0, 1, 2]);
        socket.add(
          jsonEncode({
            'type': 'progress',
            'data': {
              'prompt_id': 'job',
              'node': 'sample',
              'value': connections,
              'max': 25,
            },
          }),
        );
        if (connections == 1) await socket.close();
      });
      final client = ComfyClient('http://127.0.0.1:${server.port}/proxy');
      try {
        await client.watchProgress('unique-task', (event) {
          values.add(event);
          if (event.value == 2 && !done.isCompleted) done.complete();
        });
        await done.future.timeout(const Duration(seconds: 10));
        expect(values.where((v) => v.value != null).map((v) => v.value), [
          1,
          2,
        ]);
        expect(values.any((v) => v.connected == false), true);
      } finally {
        client.close();
        for (final socket in sockets) {
          await socket.close();
        }
        await subscription.cancel();
        await server.close(force: true);
      }
    },
  );

  Future<void> settleIo(WidgetTester tester, bool Function() done) async {
    for (var i = 0; i < 300; i++) {
      await tester.pump(const Duration(milliseconds: 20));
      if (done()) {
        await tester.pumpAndSettle();
        return;
      }
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    fail('图片操作未完成');
  }

  testWidgets(
    'progress remains visible with details hidden and matches conversation as well as call',
    (tester) async {
      final tasks = ProviderContainer(
        overrides: [comfyTasksProvider.overrideWith(_Tasks.new)],
      );
      addTearDown(tasks.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: tasks,
          child: MaterialApp(
            home: Scaffold(
              body: ToolCallResult(
                call: const api.ToolCallPart(
                  id: 'call',
                  name: 'comfy_image_to_image',
                  arguments: '{}',
                ),
                execution: ToolExecution(
                  callId: 'call',
                  state: ToolExecutionState.running,
                ),
                conversationId: 'chat',
                showDetails: false,
              ),
            ),
          ),
        ),
      );
      expect(find.text('正在采样 · 7 / 25 步（当前节点）'), findsOneWidget);
      expect(find.textContaining('24 / 25'), findsNothing);
      expect(
        find.descendant(
          of: find.byType(MessageDetailBlock),
          matching: find.byType(LinearProgressIndicator),
        ),
        findsOneWidget,
      );
      expect(
        tester
            .widget<DefaultTextStyle>(
              find
                  .ancestor(
                    of: find.text('正在采样 · 7 / 25 步（当前节点）'),
                    matching: find.byType(DefaultTextStyle),
                  )
                  .first,
            )
            .style
            .color,
        Theme.of(
          tester.element(find.byType(ToolCallResult)),
        ).colorScheme.onSurfaceVariant,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        7 / 25,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'hidden details still show result actions; export, workspace copy and reference use the original attachment',
    (tester) async {
      final draft =
          (await tester.runAsync(() async {
            final image = await testImage();
            await (await container.read(
              attachmentRepositoryProvider.future,
            )).save(image);
            return image;
          }))!;
      String? referenced;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            home: Scaffold(
              body: ToolCallResult(
                call: const api.ToolCallPart(
                  id: 'call',
                  name: 'comfy_text_to_image',
                  arguments: '{}',
                ),
                execution: ToolExecution(
                  callId: 'call',
                  state: ToolExecutionState.succeeded,
                  output: jsonEncode({
                    'ok': true,
                    'imageReferences': [draft.reference],
                  }),
                ),
                showDetails: false,
                onReferenceImage: (value) => referenced = value,
              ),
            ),
          ),
        ),
      );
      await settleIo(
        tester,
        () => find.byTooltip('保存到本机').evaluate().isNotEmpty,
      );
      expect(
        find.descendant(
          of: find.byType(MessageDetailBlock),
          matching: find.byType(ImageAttachments),
        ),
        findsNothing,
      );
      expect(
        tester
            .widget<ImageAttachments>(find.byType(ImageAttachments))
            .largePreview,
        isTrue,
      );
      await tester.tap(find.byTooltip('引用到输入框'));
      expect(referenced, draft.reference);
      await tester.tap(find.byTooltip('保存到本机'));
      await settleIo(tester, () => transfer.saved != null);
      expect(transfer.saved, draft.bytes);
      await tester.tap(find.byTooltip('保存到工作空间'));
      await settleIo(
        tester,
        () =>
            find.widgetWithText(TextButton, '选择此文件夹').evaluate().isNotEmpty &&
            tester
                    .widget<TextButton>(
                      find.widgetWithText(TextButton, '选择此文件夹'),
                    )
                    .onPressed !=
                null,
      );
      await tester.tap(find.text('选择此文件夹'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField), 'generated.png');
      await tester.tap(find.widgetWithText(FilledButton, '保存'));
      await settleIo(
        tester,
        () => find.text('图片已保存到工作空间').evaluate().isNotEmpty,
      );
      final file =
          (await tester.runAsync(
            () async => (await container.read(
              workspaceRepositoryProvider.future,
            )).readFile('generated.png'),
          ))!;
      expect(file.bytes, draft.bytes);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
