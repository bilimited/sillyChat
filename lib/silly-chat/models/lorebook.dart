import 'named_entity.dart';

class Lorebook extends NamedEntity {
  const Lorebook({required super.id, required super.name});

  factory Lorebook.fromJson(Map<String, dynamic> json) =>
      Lorebook(id: json['id'] as String, name: json['name'] as String);

  Lorebook copyWith({String? name}) =>
      Lorebook(id: id, name: name ?? this.name);
}
