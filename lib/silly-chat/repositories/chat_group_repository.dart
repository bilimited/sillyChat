import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/chat_group.dart';
import '../storage/json_file_store.dart';
import 'entity_repository.dart';

final chatGroupRepositoryProvider = FutureProvider<ChatGroupRepository>(
  (ref) async =>
      ChatGroupRepository(await ref.watch(jsonFileStoreProvider.future)),
);

class ChatGroupRepository extends EntityRepository<ChatGroup> {
  ChatGroupRepository(JsonFileStore store) : super(store, 'groups');

  @override
  ChatGroup decode(Map<String, dynamic> json) => ChatGroup.fromJson(json);
}
