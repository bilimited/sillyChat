import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../models/attachment.dart';
import '../models/character.dart';
import '../models/conversation.dart';
import '../models/external_api_settings.dart';
import '../models/file_reference.dart';
import '../models/data_transfer.dart';
import '../models/preset.dart';
import '../models/workspace_path.dart';
import '../storage/data_access.dart';
import '../storage/json_file_store.dart';
import '../storage/workspace_file_store.dart';
import 'character_repository.dart';
import 'chat_group_repository.dart';
import 'comfy_settings_repository.dart';
import 'comfy_workflow_repository.dart';
import 'conversation_repository.dart';
import 'entity_repository.dart';
import 'lorebook_repository.dart';
import 'preset_repository.dart';
import 'provider_repository.dart';
import 'settings_repository.dart';

/// 保留 ID 的备份合并/恢复；不将备份解释为“导入副本”。
class DataTransferRepository {
  DataTransferRepository(this.directory);
  final Directory directory;
  static const maxBytes = 512 * 1024 * 1024;
  static const maxFiles = 20000;

  /// 服务商密钥明文单独一个根文件，不进入任何数据分类目录。
  static const providerKeysPath = 'provider_keys.json';

  Future<Map<String, Uint8List>> _snapshot({
    Set<DataCategory>? selected,
  }) async {
    await DataAccess.recover(directory);
    await WorkspaceFileStore(directory).list('.');
    final files = <String, Uint8List>{};
    Future<void> walk(Directory folder) async {
      await for (final entry in folder.list(followLinks: false)) {
        final path = p
            .relative(entry.path, from: directory.path)
            .split(p.separator)
            .join('/');
        if (selected != null && !selected.contains(DataCategory.forPath(path)))
          continue;
        if (entry is Link) throw FileSystemException('数据目录包含链接', path);
        if (entry is Directory) {
          if (path == '.workspace-recovery') continue;
          await walk(entry);
          if ((path == 'workspace' ||
                  path.startsWith('workspace/') ||
                  DataCategory.forPath(path) == null) &&
              await entry.list().isEmpty)
            files['$path/'] = Uint8List(0);
        } else if (entry is File) {
          // 业务 JSON 的恢复文件不进入压缩包；空间内同名文件属于用户内容。
          if (DataCategory.forPath(path) != null &&
              !path.startsWith('workspace/') &&
              (path.endsWith('.tmp') || path.endsWith('.bak'))) {
            if (path.endsWith('.bak')) {
              final target = File(
                entry.path.substring(0, entry.path.length - 4),
              );
              if (!await target.exists()) await entry.rename(target.path);
              files[path.substring(0, path.length - 4)] =
                  await target.readAsBytes();
            }
            continue;
          }
          files[path] = await entry.readAsBytes();
        }
      }
    }

    await walk(directory);
    return files;
  }

  Future<Uint8List> export(
    Set<DataCategory> selected, {
    Map<String, String>? providerKeys,
  }) => DataAccess.forDirectory(directory).run(() async {
    if (selected.isEmpty) throw const FormatException('请至少选择一项');
    final files = await _snapshot(selected: selected);
    files.removeWhere(
      (path, _) => !selected.contains(DataCategory.forPath(path)),
    );
    // 密钥由调用方显式传入；默认不导出，避免误把明文密钥写进备份。
    if (providerKeys != null && providerKeys.isNotEmpty) {
      files[providerKeysPath] = Uint8List.fromList(
        utf8.encode(jsonEncode({'schemaVersion': 1, 'keys': providerKeys})),
      );
    }
    _checkSize(files);
    final archive = Archive();
    final manifest = utf8.encode(
      jsonEncode({
        'format': 'SillyChatNext',
        'schemaVersion': 1,
        'categories': selected.map((category) => category.name).toList(),
        'files': {
          for (final entry in files.entries)
            entry.key: sha256.convert(entry.value).toString(),
        },
      }),
    );
    archive.addFile(ArchiveFile('manifest.json', manifest.length, manifest));
    for (final entry in files.entries) {
      archive.addFile(
        ArchiveFile(entry.key, entry.value.length, entry.value)
          ..isFile = !entry.key.endsWith('/'),
      );
    }
    return Uint8List.fromList(ZipEncoder().encode(archive)!);
  });

  void _checkSize(Map<String, Uint8List> files) {
    if (files.length > maxFiles ||
        files.values.fold<int>(0, (n, bytes) => n + bytes.length) > maxBytes) {
      throw const FormatException('数据包最多 20000 个文件，解压后最多 512 MB');
    }
  }

  DataPackage parse(Uint8List bytes, Set<DataCategory> selected) {
    if (selected.isEmpty) throw const FormatException('请至少选择一项');
    if (bytes.length > maxBytes) throw const FormatException('压缩包最多 512 MB');
    final decoder = ZipDecoder();
    final archive = decoder.decodeBytes(bytes);
    if (decoder.directory.fileHeaders.length != archive.length) {
      throw const FormatException('压缩包包含重复路径');
    }
    // 内容按需解压，先检查声明大小；SHA-256 清单再验证实际内容。
    if (archive.length > maxFiles + 1 ||
        archive.fold<int>(0, (sum, file) => sum + file.size) > maxBytes) {
      throw const FormatException('数据包超过大小或文件数量限制');
    }
    final files = <String, Uint8List>{};
    final names = <String>{};
    var size = 0;
    for (final file in archive) {
      final directoryEntry = file.name.endsWith('/');
      WorkspacePath.validate(
        directoryEntry
            ? file.name.substring(0, file.name.length - 1)
            : file.name,
      );
      if (file.name == '.' || !names.add(file.name.toLowerCase()))
        throw const FormatException('压缩包路径重复或无效');
      if (file.isSymbolicLink ||
          (!file.isFile &&
              (!directoryEntry ||
                  !file.name.startsWith('workspace/') ||
                  file.size != 0)) ||
          (file.isFile && directoryEntry))
        throw const FormatException('数据包只能包含普通文件');
      if (file.name != 'manifest.json' &&
          file.name != providerKeysPath &&
          DataCategory.forPath(file.name) == null)
        throw FormatException('未知数据分类：${file.name}');
      size += file.size;
      if (size > maxBytes || names.length > maxFiles + 1)
        throw const FormatException('数据包超过大小或文件数量限制');
      files[file.name] =
          directoryEntry
              ? Uint8List(0)
              : Uint8List.fromList(file.content as List<int>);
      if (files[file.name]!.length != file.size)
        throw const FormatException('文件解压大小不一致');
    }
    final manifestBytes = files.remove('manifest.json');
    if (manifestBytes == null) throw const FormatException('缺少数据包清单');
    final manifest = jsonDecode(utf8.decode(manifestBytes));
    if (manifest is! Map ||
        manifest['format'] != 'SillyChatNext' ||
        manifest['schemaVersion'] != 1 ||
        manifest['files'] is! Map ||
        manifest['categories'] is! List)
      throw const FormatException('不支持的数据包格式或版本');
    final hashes = manifest['files'] as Map;
    final categories =
        (manifest['categories'] as List)
            .map((name) => DataCategory.values.byName(name as String))
            .toSet();
    if (hashes.length != files.length)
      throw const FormatException('数据包文件清单不完整');
    for (final entry in files.entries) {
      // 密钥文件不参与分类过滤，但仍要校验内容哈希。
      if (entry.key == providerKeysPath) {
        if (hashes[entry.key] != sha256.convert(entry.value).toString())
          throw FormatException('数据包文件校验失败：${entry.key}');
        continue;
      }
      if (!categories.contains(DataCategory.forPath(entry.key)) ||
          hashes[entry.key] != sha256.convert(entry.value).toString())
        throw FormatException('数据包文件校验失败：${entry.key}');
      if (!entry.key.startsWith('workspace/') &&
          (entry.key.endsWith('.tmp') || entry.key.endsWith('.bak')))
        throw const FormatException('数据包包含恢复文件');
    }
    final keysBytes = files.remove(providerKeysPath);
    files.removeWhere(
      (path, _) => !selected.contains(DataCategory.forPath(path)),
    );
    _checkSize(files);
    return DataPackage(
      files,
      keysBytes == null ? null : _decodeProviderKeys(keysBytes),
    );
  }

  static Map<String, String> _decodeProviderKeys(Uint8List bytes) {
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! Map ||
        json['schemaVersion'] != 1 ||
        json['keys'] is! Map<String, dynamic>)
      throw const FormatException('服务商密钥文件格式或版本无效');
    final keys = <String, String>{};
    for (final entry in (json['keys'] as Map<String, dynamic>).entries) {
      // 密钥 ID 会拼进系统凭证的键名，必须与业务 ID 同样合法。
      try {
        JsonFileStore.validateSegment(entry.key);
      } on ArgumentError {
        throw const FormatException('服务商密钥文件包含无效的服务商 ID');
      }
      final key = entry.value;
      if (key is! String || key.trim().isEmpty)
        throw const FormatException('服务商密钥为空或类型无效');
      keys[entry.key] = key;
    }
    return keys;
  }

  /// 先完整解析和在隔离目录中校验，再整体替换。失败不会留下半份导入。
  /// 密钥只随结果返回，由调用方在数据提交后写入系统凭证。
  Future<DataImportResult> import(
    Uint8List bytes,
    Set<DataCategory> selected, {
    required bool deleteOriginal,
    bool acceptMissingReferences = false,
  }) async {
    final package = parse(bytes, selected);
    final incoming = package.files;
    return DataAccess.forDirectory(directory).run(() async {
      final existing = await _snapshot();
      final merged = Map<String, Uint8List>.of(existing);
      if (deleteOriginal)
        merged.removeWhere(
          (path, _) => selected.contains(DataCategory.forPath(path)),
        );
      final conflicts = <String>[];
      final existingFiles =
          merged.keys
              .where((path) => !path.endsWith('/'))
              .map((path) => path.toLowerCase())
              .toSet();
      final existingDirectories = <String>{};
      for (final path in merged.keys) {
        final parts = path.toLowerCase().split('/');
        for (var i = 1; i < parts.length; i++) {
          existingDirectories.add(parts.take(i).join('/'));
        }
      }
      for (final path in incoming.keys) {
        final name =
            path.endsWith('/')
                ? path.substring(0, path.length - 1).toLowerCase()
                : path.toLowerCase();
        if (existingFiles.contains(name) ||
            (!path.endsWith('/') && existingDirectories.contains(name)))
          conflicts.add(path);
        final parts = name.split('/');
        for (var i = 1; i < parts.length; i++) {
          if (existingFiles.contains(parts.take(i).join('/')))
            conflicts.add(path);
        }
      }
      if (conflicts.isNotEmpty)
        throw DataConflict(conflicts.toSet().toList()..sort());
      merged.addAll(incoming);
      _checkSize(merged);
      final stage = DataAccess.stage(directory);
      await stage.create(recursive: true);
      try {
        for (final entry in merged.entries) {
          if (entry.key.endsWith('/')) {
            await Directory(
              p.joinAll([stage.path, ...entry.key.split('/')]),
            ).create(recursive: true);
            continue;
          }
          final file = File(p.joinAll([stage.path, ...entry.key.split('/')]));
          await file.parent.create(recursive: true);
          await file.writeAsBytes(entry.value, flush: true);
        }
        final warnings = await _validate(stage, incoming.keys);
        if (warnings.isNotEmpty && !acceptMissingReferences)
          return DataImportResult(
            warnings: warnings,
            providerKeys: package.providerKeys,
          );
        final backup = DataAccess.backup(directory);
        await directory.rename(backup.path);
        try {
          await stage.rename(directory.path);
        } catch (_) {
          await backup.rename(directory.path);
          rethrow;
        }
        // 清理失败不撤销已完成的提交，下次启动继续清理备份。
        try {
          await backup.delete(recursive: true);
        } on FileSystemException {
          /* 启动恢复 */
        }
        return DataImportResult(providerKeys: package.providerKeys);
      } finally {
        if (await stage.exists()) await stage.delete(recursive: true);
      }
    });
  }

  Future<List<String>> _validate(
    Directory stage,
    Iterable<String> incoming,
  ) async {
    final store = JsonFileStore(stage);
    final repositories = <String, EntityRepository>{
      'characters': CharacterRepository(store),
      'groups': ChatGroupRepository(store),
      'lorebooks': LorebookRepository(store),
      'conversations': ConversationRepository(store, cacheStore: store),
      'providers': ProviderProfileRepository(store),
      'comfy_workflows': ComfyWorkflowRepository(store),
    };
    final warnings = <String>{};
    Future<void> reference(String collection, dynamic id, String source) async {
      if (id == null) return;
      JsonFileStore.validateSegment(id as String);
      if (id.startsWith('builtin_') || id.startsWith('builtin-')) return;
      if (!await File(p.join(stage.path, collection, '$id.json')).exists())
        warnings.add('$source → 缺少 $collection/$id');
    }

    Future<void> references(dynamic value, String source) async {
      if (value is List) {
        for (final item in value) {
          await references(item, source);
        }
      }
      if (value is! Map) return;
      if (value['type'] == 'text' && value['text'] is String) {
        for (final target in markdownFileReferences(value['text'] as String)) {
          final path = target.workspacePath;
          if (path == null) {
            await reference('attachments/messages', target.value, source);
          } else if (!await File(
            p.join(stage.path, 'workspace', path),
          ).exists()) {
            warnings.add('$source → 缺少工作空间文件 $path');
          }
        }
      }
      for (final entry in value.entries) {
        final collection = switch (entry.key) {
          'characterId' ||
          'targetCharacterId' ||
          'userId' ||
          'userCharacterId' ||
          'activeUserCharacterId' => 'characters',
          'groupId' => 'groups',
          'providerId' => 'providers',
          'textToImageWorkflowId' ||
          'imageToImageWorkflowId' => 'comfy_workflows',
          _ => null,
        };
        if (collection != null)
          await reference(collection, entry.value, source);
        if ({
          'lorebookIds',
          'globalLorebookIds',
          'memberCharacterIds',
        }.contains(entry.key)) {
          for (final id in entry.value as List) {
            await reference(
              entry.key == 'memberCharacterIds' ? 'characters' : 'lorebooks',
              id,
              source,
            );
          }
        }
        if (entry.key == 'avatarId' ||
            entry.key == 'attachmentId' ||
            entry.key == 'backgroundId') {
          final purpose =
              entry.key == 'avatarId'
                  ? 'avatars'
                  : entry.key == 'backgroundId'
                  ? 'backgrounds'
                  : 'messages';
          await reference('attachments/$purpose', entry.value, source);
        }
        if (value['type'] == 'workspace_image' && entry.key == 'path') {
          WorkspacePath.validate(entry.value as String);
          if (!await File(
            p.join(stage.path, 'workspace', entry.value),
          ).exists())
            warnings.add('$source → 缺少创作空间图片 ${entry.value}');
        }
        await references(entry.value, source);
      }
    }

    for (final path in incoming) {
      if (path.startsWith('workspace/')) continue;
      final parts = path.split('/');
      if (!path.endsWith('.json')) {
        if (parts.first != 'attachments' || parts.length != 3)
          throw FormatException('不支持的数据文件：$path');
        final attachmentId = p.basenameWithoutExtension(path);
        final metadata = await JsonFileStore(
          Directory(p.join(stage.path, 'attachments')),
        ).read(parts[1], attachmentId);
        if (metadata == null) throw FormatException('附件缺少元数据：$path');
        final attachment = Attachment.fromJson(metadata);
        if (attachment.filename != parts[2] ||
            attachment.purpose.name != parts[1] ||
            await File(p.join(stage.path, path)).length() !=
                attachment.byteLength)
          throw FormatException('附件格式或大小无效：$path');
        continue;
      }
      final id = p.basenameWithoutExtension(path);
      JsonFileStore.validateSegment(id);
      final collection = parts.first;
      var repository = repositories[collection];
      Map<String, dynamic>? json;
      if (repository != null && parts.length == 2) {
        json = await store.read(
          collection,
          id,
          supportedVersions: repository.supportedVersions,
        );
        if (repository is ConversationRepository &&
            (json!['schemaVersion'] as int) < 12) {
          final users =
              (await CharacterRepository(store).list()).items
                  .whereType<RoleplayCharacter>()
                  .where((c) => c.isUser)
                  .toList();
          final legacyUserId =
              (await SettingsRepository(store).load()).activeUserCharacterId ??
              (users.length == 1 ? users.single.id : null);
          repository = ConversationRepository(
            store,
            cacheStore: store,
            legacyUserCharacterId: legacyUserId,
          );
        }
        final entity = repository.decode(json!);
        if (entity.id != id) throw FormatException('文件名与 ID 不一致：$path');
        if (entity is Conversation) {
          final user = await CharacterRepository(
            store,
          ).get(entity.userCharacterId);
          if (user != null && !user.isUser)
            throw FormatException('会话绑定的身份不是用户角色：$path');
        }
        if (repository is ConversationRepository &&
            json['schemaVersion'] != repository.schemaVersion) {
          json = {
            ...entity.toJson(),
            'schemaVersion': repository.schemaVersion,
          };
          await store.write(
            collection,
            id,
            json,
            schemaVersion: repository.schemaVersion,
          );
        }
      } else if (collection == 'settings' && parts.length == 2) {
        if (id == 'app') {
          await SettingsRepository(store).load();
        } else if (id == 'comfyui') {
          await ComfySettingsRepository(store).load();
        } else if (id == 'external_api') {
          // 只校验结构；联网密钥在系统凭证里，本来就不在数据包中。
          final value = jsonDecode(
            await File(p.join(stage.path, path)).readAsString(),
          );
          if (value is! Map<String, dynamic> ||
              value['schemaVersion'] != ExternalApiSettings.schemaVersion) {
            throw FormatException('联网服务设置格式无效：$path');
          }
          ExternalApiSettings.fromJson(value);
        } else {
          throw FormatException('未知设置：$path');
        }
        json =
            jsonDecode(await File(p.join(stage.path, path)).readAsString())
                as Map<String, dynamic>;
      } else if (collection == 'presets' && parts.length == 2) {
        final kinds = PresetKind.values.where(
          (kind) => Preset.builtIn(kind).id == id,
        );
        if (kinds.isEmpty) throw FormatException('未知预设：$path');
        await PresetRepository(store).get(kinds.single);
      } else if (collection == 'attachments' && parts.length == 3) {
        final attachmentStore = JsonFileStore(
          Directory(p.join(stage.path, collection)),
        );
        json = await attachmentStore.read(parts[1], id);
        final attachment = Attachment.fromJson(json!);
        if (attachment.id != id ||
            attachment.purpose.name != parts[1] ||
            await File(
                  p.join(stage.path, collection, parts[1], attachment.filename),
                ).length() !=
                attachment.byteLength)
          throw FormatException('附件不完整：$path');
      } else {
        throw FormatException('未知数据文件：$path');
      }
      if (json != null) await references(json, path);
    }
    final imported = incoming.toSet();
    await for (final file in stage.list(recursive: true, followLinks: false)) {
      final path = p
          .relative(file.path, from: stage.path)
          .split(p.separator)
          .join('/');
      if (file is! File ||
          imported.contains(path) ||
          path.startsWith('workspace/') ||
          !path.endsWith('.json') ||
          DataCategory.forPath(path) == null)
        continue;
      try {
        await references(jsonDecode(await file.readAsString()), path);
      } on FormatException {
        // 既有损坏实体保持原样，不以导入为由删除或修复。
      } on TypeError {
        // 同上，读取问题仍由原模块逐项报告。
      }
    }
    return warnings.toList()..sort();
  }
}
