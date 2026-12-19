import 'package:flutter/painting.dart';

import 'design/colors.dart';

/// 把 [text] 里与 [query] 匹配的片段拆成高亮 [InlineSpan]（不区分英文字母大小写）。
///
/// 搜索页用它给命中的文案上色；没有关键或没有命中就返回一个普通的 span。
/// 只做线性扫描（indexOf），不会对整段文字跑正则，长文案也不卡。
List<InlineSpan> highlightSpans(
  String text,
  String query, {
  TextStyle? highlightStyle,
}) {
  final keyword = query.trim();
  if (keyword.isEmpty) return [TextSpan(text: text)];
  final lower = text.toLowerCase();
  final needle = keyword.toLowerCase();
  final style = highlightStyle ??
      TextStyle(
        color: AppColors.textPrimary,
        fontWeight: FontWeight.w700,
        backgroundColor: AppColors.primary.withValues(alpha: 0.24),
      );
  final spans = <InlineSpan>[];
  var start = 0;
  while (true) {
    final index = lower.indexOf(needle, start);
    if (index < 0) break;
    if (index > start) {
      spans.add(TextSpan(text: text.substring(start, index)));
    }
    spans.add(
      TextSpan(
        text: text.substring(index, index + keyword.length),
        style: style,
      ),
    );
    start = index + keyword.length;
  }
  if (spans.isEmpty) return [TextSpan(text: text)];
  if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
  return spans;
}
