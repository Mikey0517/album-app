import 'package:album_app/features/viewer/viewer_gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('明显横向滑动：不触发下拉关闭', (tester) async {
    var updates = 0;
    var ends = 0;
    var cancels = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ViewerDismissGesture(
            enabled: true,
            onDragUpdate: (_) => updates++,
            onDragEnd: (_) => ends++,
            onCancel: () => cancels++,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(const Offset(100, 400));
    await gesture.moveBy(const Offset(60, 4));
    await gesture.moveBy(const Offset(60, 4));
    await gesture.up();
    expect(updates, 0, reason: '横向为主时不算下拉');
    expect(ends, 0);
    expect(cancels, greaterThan(0), reason: '要通知页面把偏移复位');
  });

  testWidgets('明显纵向滑动：触发下拉关闭', (tester) async {
    var updates = 0;
    var ends = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ViewerDismissGesture(
            enabled: true,
            onDragUpdate: (_) => updates++,
            onDragEnd: (_) => ends++,
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(const Offset(200, 300));
    await gesture.moveBy(const Offset(3, 40));
    await gesture.moveBy(const Offset(2, 60));
    await gesture.up();
    expect(updates, 2);
    expect(ends, 1);
  });

  testWidgets('斜着滑（横向略多）：按下拉关闭处理前的判定偏向横向', (tester) async {
    var updates = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ViewerDismissGesture(
            enabled: true,
            onDragUpdate: (_) => updates++,
            onDragEnd: (_) {},
            child: const SizedBox.expand(),
          ),
        ),
      ),
    );
    final gesture = await tester.startGesture(const Offset(100, 300));
    await gesture.moveBy(const Offset(80, 60));
    await gesture.up();
    expect(updates, 0, reason: '横向分量更大时交给翻页，不退出');
  });
}
