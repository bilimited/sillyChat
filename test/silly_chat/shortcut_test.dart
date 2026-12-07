import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_example/silly-chat/models/shortcut.dart';
import 'package:flutter_example/silly-chat/widgets/shortcut_input.dart';

TextEditingValue _value(String text, [int? cursor]) => TextEditingValue(
  text: text,
  selection: TextSelection.collapsed(offset: cursor ?? text.length),
);

void main() {
  group('shortcutLabel', () {
    test('取首个非空行并去掉 Markdown 装饰', () {
      expect(shortcutLabel('## 标题\n正文'), '标题');
      expect(shortcutLabel('   \n> 引用内容'), '引用内容');
    });

    test('超长时按字符截断并追加省略号', () {
      final label = shortcutLabel('一' * 30);
      expect(label.runes.length, 25);
      expect(label.endsWith('…'), isTrue);
    });

    test('只有空白的内容由构造函数拒绝', () {
      expect(() => Shortcut(id: 'a', content: '  '), throwsFormatException);
    });
  });

  group('Shortcut', () {
    test('名称是派生数据，不写入文件', () {
      final shortcut = Shortcut(id: 'a', content: '你好', order: 2);
      expect(shortcut.name, '你好');
      expect(shortcut.toJson(), {'id': 'a', 'content': '你好', 'order': 2});
    });

    test('从文件恢复时重新派生名称', () {
      final shortcut = Shortcut.fromJson({
        'id': 'a',
        'content': '# 标题',
        'order': 0,
      });
      expect(shortcut.name, '标题');
    });
  });

  group('shortcutToken', () {
    test('只输入斜杠也会触发', () {
      final token = shortcutToken(_value('你好/'));
      expect(token?.start, 2);
      expect(token?.query, '');
    });

    test('句中斜杠只替换指令片段', () {
      final token = shortcutToken(_value('帮我/翻译'))!;
      expect(token.start, 2);
      expect(token.query, '翻译');
      expect('帮我/翻译'.replaceRange(token.start, token.end, '请翻译：'), '帮我请翻译：');
    });

    test('连续的斜杠取最后一个作为指令起点', () {
      expect(shortcutToken(_value('/a/b'))?.query, 'b');
    });

    test('指令片段内出现空白则不再触发', () {
      expect(shortcutToken(_value('/翻 译')), isNull);
    });

    test('网址协议不触发', () {
      expect(shortcutToken(_value('https://')), isNull);
      expect(shortcutToken(_value('https://exa')), isNull);
    });

    test('光标不在末尾时按光标位置截取', () {
      final token = shortcutToken(_value('前缀/总结后面', 5))!;
      expect(token.query, '总结');
      expect(token.end, 5);
    });

    test('空输入与光标在开头时不触发', () {
      // 回归：输入一个 `/` 再删掉，空文本的 cursor - 1 = -1 曾让
      // lastIndexOf 抛 RangeError，补全监听一崩就整页报错。
      expect(shortcutToken(_value('')), isNull);
      expect(shortcutToken(_value('', 0)), isNull);
      expect(shortcutToken(_value('/a', 0)), isNull);
    });

    test('存在选区或输入法组合时不触发', () {
      expect(
        shortcutToken(
          const TextEditingValue(
            text: '/a',
            selection: TextSelection(baseOffset: 0, extentOffset: 2),
          ),
        ),
        isNull,
      );
      expect(
        shortcutToken(
          const TextEditingValue(
            text: '/a',
            selection: TextSelection.collapsed(offset: 2),
            composing: TextRange(start: 1, end: 2),
          ),
        ),
        isNull,
      );
    });
  });
}
