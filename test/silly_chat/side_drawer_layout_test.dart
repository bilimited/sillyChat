import 'package:flutter/material.dart';
import 'package:flutter_example/silly-chat/widgets/side_drawer_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final width in [320.0, 1280.0]) {
    testWidgets(
      'drawer animates in both directions and limits its width at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        var open = false;
        late void Function(bool) setOpen;
        const panelKey = ValueKey('drawer-panel');
        const bodyKey = ValueKey('main-body');
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: StatefulBuilder(
                builder: (context, setState) {
                  setOpen = (value) => setState(() => open = value);
                  return SideDrawerLayout(
                    open: open,
                    onClose: () => setOpen(false),
                    body: const SizedBox.expand(key: bodyKey),
                    drawer: const Drawer(
                      key: panelKey,
                      child: SizedBox.expand(),
                    ),
                  );
                },
              ),
            ),
          ),
        );
        expect(find.byKey(panelKey), findsNothing);
        setOpen(true);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        final panel = find.byKey(panelKey);
        final expectedWidth = width == 320 ? 288.0 : 420.0;
        final finalLeft = width - expectedWidth;
        expect(tester.getTopLeft(panel).dx, greaterThan(finalLeft));
        expect(tester.getTopLeft(panel).dx, lessThan(width));
        await tester.pumpAndSettle();
        expect(tester.getSize(panel).width, expectedWidth);
        expect(tester.getTopLeft(panel).dx, finalLeft);
        expect(
          tester.getSize(find.byKey(bodyKey)).width,
          width < 900 ? width : width - expectedWidth,
        );
        setOpen(false);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 60));
        expect(tester.getTopLeft(panel).dx, greaterThan(finalLeft));
        expect(tester.getTopLeft(panel).dx, lessThan(width));
        await tester.pumpAndSettle();
        expect(panel, findsNothing);
        expect(find.byKey(panelKey, skipOffstage: false), findsOneWidget);
        expect(tester.getSize(find.byKey(bodyKey)).width, width);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'mobile drawer follows touch, settles short drags and closes by swipe or scrim',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      var open = true;
      late void Function(bool) setOpen;
      const panelKey = ValueKey('drawer-panel');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                setOpen = (value) => setState(() => open = value);
                return SideDrawerLayout(
                  open: open,
                  onClose: () => setOpen(false),
                  body: const SizedBox.expand(),
                  drawer: const Drawer(key: panelKey, child: SizedBox.expand()),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final panel = find.byKey(panelKey);
      final drag = await tester.startGesture(const Offset(60, 200));
      await drag.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 200));
      await drag.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 200));
      expect(tester.getTopLeft(panel).dx, greaterThan(32));
      await drag.up();
      await tester.pumpAndSettle();
      expect(open, isTrue);
      expect(tester.getTopLeft(panel).dx, 32);
      await tester.dragFrom(const Offset(50, 200), const Offset(250, 0));
      await tester.pumpAndSettle();
      expect(open, isFalse);
      expect(panel, findsNothing);
      setOpen(true);
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(10, 200));
      await tester.pumpAndSettle();
      expect(open, isFalse);
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
