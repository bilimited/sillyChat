import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_example/silly-chat/api/api.dart' as api;
import 'package:flutter_example/silly-chat/models/attachment.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/models/conversation.dart';
import 'package:flutter_example/silly-chat/models/message.dart';
import 'package:flutter_example/silly-chat/models/preset.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_context.dart';
import 'package:flutter_example/silly-chat/notifiers/chat_images.dart';
import 'package:flutter_example/silly-chat/repositories/attachment_repository.dart';
import 'package:flutter_example/silly-chat/repositories/conversation_repository.dart';
import 'package:flutter_example/silly-chat/storage/attachment_file_store.dart';
import 'package:flutter_example/silly-chat/storage/json_file_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'attachment_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late AttachmentRepository repository;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('silly-chat-images-');
    repository = AttachmentRepository(AttachmentFileStore(directory));
  });
  tearDown(() => directory.delete(recursive: true));

  test(
    'actual format determines filename; categories and metadata remain isolated',
    () async {
      for (final purpose in AttachmentPurpose.values) {
        final image = await testImage(purpose);
        await Future.wait([repository.save(image), repository.save(image)]);
        final file = await repository.file(purpose, image.attachment.id);
        expect(
          file.path,
          p.join(
            directory.path,
            'attachments',
            purpose.name,
            '${image.attachment.id}.png',
          ),
        );
        expect(await file.readAsBytes(), testPng);
        final json = jsonDecode(
          await File(
            p.join(file.parent.path, '${image.attachment.id}.json'),
          ).readAsString(),
        );
        expect(json['schemaVersion'], 1);
        expect(json['mimeType'], 'image/png');
        expect(json['originalName'], 'photo.jpg');
        expect(json.containsKey('path'), isFalse);
        final other =
            purpose == AttachmentPurpose.avatars
                ? AttachmentPurpose.messages
                : AttachmentPurpose.avatars;
        await expectLater(
          repository.file(other, image.attachment.id),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'rejects fake images, oversized input, invalid IDs and immutable byte mutations',
    () async {
      await expectLater(
        AttachmentRepository.prepareImage(
          Uint8List.fromList([1, 2]),
          name: 'fake.png',
          purpose: AttachmentPurpose.messages,
        ),
        throwsFormatException,
      );
      await expectLater(
        AttachmentRepository.prepareImage(
          Uint8List(AttachmentRepository.maxImageBytes + 1),
          name: 'large.png',
          purpose: AttachmentPurpose.messages,
        ),
        throwsFormatException,
      );
      await expectLater(
        () => repository.file(AttachmentPurpose.messages, '../escape'),
        throwsArgumentError,
      );
      final draft = await testImage();
      expect(() => draft.bytes[0] = 0, throwsUnsupportedError);
    },
  );

  test(
    'uncommitted image is hidden and retry completes its metadata without replacing bytes',
    () async {
      final draft = await testImage();
      final file = File(
        p.join(
          directory.path,
          'attachments',
          'messages',
          draft.attachment.filename,
        ),
      );
      await file.parent.create(recursive: true);
      await file.writeAsBytes(draft.bytes, flush: true);
      await expectLater(
        repository.file(AttachmentPurpose.messages, draft.attachment.id),
        throwsFormatException,
      );
      await repository.save(draft);
      expect(
        (await repository.read(
          AttachmentPurpose.messages,
          draft.attachment.id,
        )).bytes,
        draft.bytes,
      );
      final metadata = File(
        p.join(file.parent.path, '${draft.attachment.id}.json'),
      );
      await metadata.rename('${metadata.path}.bak');
      expect(
        await (await repository.file(
          AttachmentPurpose.messages,
          draft.attachment.id,
        )).readAsBytes(),
        draft.bytes,
      );
      expect(await metadata.exists(), isTrue);
    },
  );

  test(
    'unknown schema and corrupted bytes are reported and originals are preserved',
    () async {
      final draft = await testImage();
      await repository.save(draft);
      final file = await repository.file(
        AttachmentPurpose.messages,
        draft.attachment.id,
      );
      final metadata = File(
        p.join(file.parent.path, '${draft.attachment.id}.json'),
      );
      final original = await metadata.readAsString();
      await metadata.writeAsString(
        jsonEncode({...jsonDecode(original) as Map, 'schemaVersion': 99}),
      );
      await expectLater(repository.save(draft), throwsFormatException);
      expect(jsonDecode(await metadata.readAsString())['schemaVersion'], 99);
      await metadata.writeAsString(original);
      await file.writeAsBytes(Uint8List(draft.bytes.length));
      await expectLater(
        repository.read(AttachmentPurpose.messages, draft.attachment.id),
        throwsFormatException,
      );
      await expectLater(repository.save(draft), throwsFormatException);
      expect(await file.readAsBytes(), Uint8List(draft.bytes.length));
    },
  );

  test('avatar crop input is a decodable static PNG', () async {
    final png = await AttachmentRepository.avatarCropBytes(testPng);
    final codec = await ui.instantiateImageCodec(png);
    final frame = await codec.getNextFrame();
    expect(frame.image.width, inInclusiveRange(1, 2048));
    expect(frame.image.height, inInclusiveRange(1, 2048));
    frame.image.dispose();
    codec.dispose();
  });

  test(
    'attachments follow selected versions, retry prefixes and preset history visibility',
    () {
      final now = DateTime.now();
      final first = MessageVersion(
        id: 'v1',
        content: 'old',
        createdAt: now,
        attachmentIds: ['old'],
      );
      final selected = MessageVersion(
        id: 'v2',
        content: '',
        createdAt: now,
        attachmentIds: ['selected'],
      );
      final conversation = DirectConversation(
        id: 'chat',
        name: 'chat',
        characterId: 'role',
        createdAt: now,
        updatedAt: now,
        messages: [
          Message(
            id: 'question',
            sender: const UserSender(),
            createdAt: now,
            versions: [first, selected],
            activeVersionId: selected.id,
          ),
          Message(
            id: 'answer',
            sender: const CharacterSender('role'),
            createdAt: now,
            versions: [
              MessageVersion(id: 'a1', content: 'answer', createdAt: now),
            ],
            activeVersionId: 'a1',
          ),
          Message(
            id: 'later',
            sender: const UserSender(),
            createdAt: now,
            versions: [
              MessageVersion(
                id: 'l1',
                content: 'later',
                createdAt: now,
                attachmentIds: ['later'],
              ),
            ],
            activeVersionId: 'l1',
          ),
        ],
      );
      const character = AssistantCharacter(id: 'role', name: 'role');
      final request = buildChatContext(
        conversation: conversation,
        characters: {'role': character},
        regenerateMessageId: 'answer',
        imageForId: ChatImages.reference,
      );
      expect(request.single.parts.single, isA<api.ImagePart>());
      expect(
        (request.single.parts.single as api.ImagePart).url,
        endsWith(':selected'),
      );
      expect(
        buildChatContext(
          conversation: conversation,
          characters: {'role': character},
          preset: Preset.builtIn(character.kind).copyWith(entries: const []),
        ).isEmpty,
        isTrue,
      );
      expect(
        buildChatContext(
          conversation: conversation,
          characters: {'role': character},
        ).first.text,
        '[图片：selected]',
      );
      expect(
        ConversationSummary.fromConversation(conversation).firstUserMessage,
        '[图片]',
      );
      expect(
        Message.fromJson(
          conversation.messages.first.toJson(),
        ).activeVersion.attachmentIds,
        ['selected'],
      );
      expect(
        () => selected.attachmentIds.add('change'),
        throwsUnsupportedError,
      );
    },
  );

  test(
    'v3 conversations explicitly load with no attachments and save as v4',
    () async {
      final now = DateTime.now();
      final conversation = DirectConversation(
        id: 'old',
        name: 'old',
        characterId: 'role',
        createdAt: now,
        updatedAt: now,
        messages: [
          Message(
            id: 'message',
            sender: const UserSender(),
            createdAt: now,
            versions: [
              MessageVersion(id: 'version', content: 'text', createdAt: now),
            ],
            activeVersionId: 'version',
          ),
        ],
      );
      final store = JsonFileStore(directory);
      await store.write(
        'conversations',
        'old',
        conversation.toJson(),
        schemaVersion: 3,
      );
      final conversations = ConversationRepository(
        store,
        cacheStore: JsonFileStore(Directory(p.join(directory.path, 'cache'))),
      );
      final loaded = (await conversations.get('old'))!;
      expect(loaded.messages.single.activeVersion.attachmentIds, isEmpty);
      await conversations.save(loaded);
      final json = jsonDecode(
        await File(
          p.join(directory.path, 'conversations', 'old.json'),
        ).readAsString(),
      );
      expect(json['schemaVersion'], 4);
    },
  );
}
