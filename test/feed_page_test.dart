import 'dart:convert';

import 'package:album_app/core/design/theme.dart';
import 'package:album_app/features/feed/feed_page.dart';
import 'package:album_app/features/feed/post_search_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_http.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('发布入口只剩 AppBar 按钮与空态按钮，页面没有 FAB', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // 空列表：走空态分支，空态里的「发动态」按钮才会出现。
    addTearDown(
      installFakeApi(json: jsonEncode({'items': [], 'next_cursor': null})),
    );

    await tester.pumpWidget(
      MaterialApp(theme: buildAppTheme(), home: const FeedPage()),
    );
    await tester.pumpAndSettle();

    final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
    expect(scaffold.floatingActionButton, isNull, reason: '右下角玻璃 FAB 已删除');
    expect(find.byType(FloatingActionButton), findsNothing);

    // 发布入口保留：AppBar 的相机按钮 + 空态按钮。
    expect(find.byTooltip('发布动态'), findsOneWidget);
    expect(find.byTooltip('那年今日'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '发动态'), findsOneWidget);
    expect(find.text('还没有动态'), findsOneWidget);
  });

  testWidgets('顶部按钮：随机/那年今日在左，搜索在发布左边，点搜索进搜索页', (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(
      installFakeApi(json: jsonEncode({'items': [], 'next_cursor': null})),
    );

    await tester.pumpWidget(
      MaterialApp(theme: buildAppTheme(), home: const FeedPage()),
    );
    await tester.pumpAndSettle();

    final randomX = tester.getCenter(find.byTooltip('随机回顾')).dx;
    final historyX = tester.getCenter(find.byTooltip('那年今日')).dx;
    final titleX = tester.getCenter(find.text('朋友圈')).dx;
    final searchX = tester.getCenter(find.byTooltip('搜索动态')).dx;
    final composeX = tester.getCenter(find.byTooltip('发布动态')).dx;

    expect(randomX, lessThan(titleX), reason: '随机回顾在标题左边');
    expect(historyX, lessThan(titleX), reason: '那年今日在标题左边');
    expect(searchX, greaterThan(titleX), reason: '搜索在右边');
    expect(searchX, lessThan(composeX), reason: '搜索在发布左边');

    await tester.tap(find.byTooltip('搜索动态'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(PostSearchPage), findsOneWidget);
    expect(find.text('输入关键词搜索朋友圈动态'), findsOneWidget);
  });
}
