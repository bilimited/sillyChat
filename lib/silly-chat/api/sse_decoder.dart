import 'dart:convert';

class SseEvent {
  final String event;
  final String data;
  const SseEvent(this.data, {this.event = 'message'});
}

/// UTF-8, LF/CRLF/CR, multiline data, comments and a final unterminated event.
Stream<SseEvent> decodeSse(Stream<List<int>> bytes) async* {
  var event = 'message';
  final data = <String>[];
  await for (var line in utf8.decoder
      .bind(bytes)
      .transform(const LineSplitter())) {
    if (line.startsWith('\uFEFF')) line = line.substring(1);
    if (line.isEmpty) {
      if (data.isNotEmpty) yield SseEvent(data.join('\n'), event: event);
      data.clear();
      event = 'message';
      continue;
    }
    if (line.startsWith(':')) continue;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    var value = colon < 0 ? '' : line.substring(colon + 1);
    if (value.startsWith(' ')) value = value.substring(1);
    if (field == 'data') data.add(value);
    if (field == 'event') event = value.isEmpty ? 'message' : value;
  }
  if (data.isNotEmpty) yield SseEvent(data.join('\n'), event: event);
}
