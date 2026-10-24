import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/models/character.dart';
import 'package:flutter_example/silly-chat/widgets/character_wheel.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'wheel fits a narrow screen, pages members and selects their identity',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Character? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder:
                  (context) => TextButton(
                    onPressed:
                        () => showDialog<void>(
                          context: context,
                          builder:
                              (context) => Dialog(
                                insetPadding: const EdgeInsets.all(16),
                                child: CharacterWheel(
                                  characters: [
                                    for (var i = 0; i < 10; i++)
                                      RoleplayCharacter(
                                        id: 'r$i',
                                        name: '很长的角色名称$i',
                                      ),
                                  ],
                                  onCharacterSelected: (character) {
                                    selected = character;
                                    Navigator.pop(context);
                                  },
                                ),
                              ),
                        ),
                    child: const Text('选择'),
                  ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('选择'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('speak-as-r0')), findsOneWidget);
      expect(find.byKey(const ValueKey('speak-as-r8')), findsNothing);
      await tester.tap(find.byTooltip('下一页成员'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('speak-as-r8')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('speak-as-r9')));
      await tester.pumpAndSettle();
      expect(selected!.id, 'r9');
      expect(find.byType(CharacterWheel), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
