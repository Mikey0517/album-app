import 'package:album_app/core/design/theme.dart';
import 'package:album_app/core/formatters.dart';
import 'package:album_app/core/text_highlight.dart';
import 'package:album_app/features/feed/post_card.dart';
import 'package:album_app/features/feed/post_search_page.dart';
import 'package:album_app/widgets/date_header.dart';
import 'package:album_app/models/paged.dart';
import 'package:album_app/models/post.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Post _post(int id, String content) => Post(
      id: id,
      authorId: 1,
      authorNickname: '妈妈',
      content: content,
      postedAt: DateTime(2026, 11, 29, 10, id),
      medias: const [],
    );

void main() {
  test('highlightSpans：命中片段加高亮，其余保持原文', () {
    final spans = highlightSpans('宝宝今天笑了，宝宝真棒', '宝宝');
    final texts =
        spans.whereType<TextSpan>().map((span) => span.text ?? '').join();
    expect(texts, '宝宝今天笑了，宝宝真棒');
    final highlighted = spans
        .whereType<TextSpan>()
        .where((span) => span.style?.backgroundColor != null)
        .map((span) => span.text)
        .toList();
    expect(highlighted, ['宝宝', '宝宝']);
  });

  test('highlightSpans：大小写不敏感、空关键词返回原文', () {
    final spans = highlightSpans('Hello World', 'hello');
    final highlighted = spans
        .whereType<TextSpan>()
        .where((span) => span.style?.backgroundColor != null)
        .map((span) => span.text)
        .toList();
    expect(highlighted, ['Hello']);
    expect(highlightSpans('没有关键词', '').length, 1);
  });

  testWidgets('搜索页：结果用朋友圈卡片展示，高亮命中文字，滚到底加载下一页', (tester) async {
    final calls = <String>[];
    Future<Paged<Post>> loader(String query, String? cursor) async {
      calls.add('$query|$cursor');
      if (cursor == null) {
        return Paged(
          items: [
            for (var i = 1; i <= 12; i++) _post(i, '宝宝第$i条动态'),
          ],
          nextCursor: 'c1',
        );
      }
      return Paged(items: [_post(99, '宝宝睡觉')], nextCursor: null);
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: PostSearchPage(initialQuery: '宝宝', loader: loader),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(calls, ['宝宝|null']);
    expect(find.byType(PostCard), findsWidgets);

    // 日期头与朋友圈是同一份：吸顶、高 36（kFeedDateHeaderHeight）、文字为今天。
    final header = tester.widget<DateHeader>(find.byType(DateHeader));
    expect(header.pinned, isTrue);
    expect(header.height, 36);
    expect(header.text, isNotEmpty);

    // 命中的文字被拆成带背景色的 span（Text.rich）。
    final spans = <TextSpan>[];
    void collect(InlineSpan span) {
      if (span is TextSpan) {
        if (span.style?.backgroundColor != null) spans.add(span);
        for (final child in span.children ?? const <InlineSpan>[]) {
          collect(child);
        }
      }
    }

    for (final rich in tester.widgetList<RichText>(
      find.descendant(
        of: find.byType(PostCard).first,
        matching: find.byType(RichText),
      ),
    )) {
      collect(rich.text);
    }
    expect(
      spans.any((span) => span.text == '宝宝'),
      isTrue,
      reason: '匹配到的「宝宝」应该有高亮背景',
    );

    // 滚到底：按游标加载下一页，追加到列表。
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -3000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(calls, contains('宝宝|c1'));
    expect(find.byType(PostCard), findsWidgets);
  });

  testWidgets('搜索页：清空关键词回到提示态', (tester) async {
    Future<Paged<Post>> loader(String query, String? cursor) async =>
        Paged(items: [_post(1, '宝宝今天笑了')], nextCursor: null);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: PostSearchPage(initialQuery: '宝宝', loader: loader),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(PostCard), findsOneWidget);

    await tester.tap(find.byTooltip('清空'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(find.byType(PostCard), findsNothing);
    expect(find.text('输入关键词搜索朋友圈动态'), findsOneWidget);
    // 未搜索时的提示不再有底部那句描述。
    expect(find.text('文字里出现关键词的动态都会列出来'), findsNothing);
  });

  testWidgets('搜索页日期头规则与朋友圈一致：跟随最上面那条可见动态', (tester) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day, 12);
    final yesterday = today.subtract(const Duration(days: 1));
    Future<Paged<Post>> loader(String query, String? cursor) async => Paged(
          items: [
            for (var i = 0; i < 12; i++)
              Post(
                id: i + 1,
                authorId: 1,
                authorNickname: '妈妈',
                content: '宝宝第$i条动态',
                postedAt: i < 6
                    ? today.subtract(Duration(minutes: i))
                    : yesterday.subtract(Duration(minutes: i)),
                medias: const [],
              ),
          ],
          nextCursor: null,
        );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(),
        home: PostSearchPage(initialQuery: '宝宝', loader: loader),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));

    expect(
      tester.widget<DateHeader>(find.byType(DateHeader)).text,
      formatDayHeader(today),
    );

    await tester.drag(find.byType(CustomScrollView), const Offset(0, -5000));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(
      tester.widget<DateHeader>(find.byType(DateHeader)).text,
      formatDayHeader(yesterday),
      reason: '滚到底后最上面可见的是昨天的动态，日期头应跟着变',
    );
  });
}
