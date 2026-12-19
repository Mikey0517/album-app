import 'dart:async';

import 'package:flutter/material.dart';

import '../../api/post_api.dart';
import '../../core/api_client.dart';
import '../../core/design/colors.dart';
import '../../core/design/spacing.dart';
import '../../core/design/text_styles.dart';
import '../../core/formatters.dart';
import '../../models/media.dart';
import '../../models/paged.dart';
import '../../models/post.dart';
import '../../widgets/app_glass.dart';
import '../../widgets/date_header.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/loading_view.dart';
import '../viewer/media_viewer_page.dart';
import 'feed_page.dart' show FeedRefreshGlassLayer;
import 'post_card.dart';

/// 朋友圈搜索：顶部搜索框 + 与朋友圈同款的 PostCard 列表，关键词高亮。
///
/// 性能上的取舍：
/// - 输入防抖 300ms，中文输入法组字期间不会每个字都发请求；
/// - 每次搜索带一个递增序号，旧请求回来直接丢弃（不会把旧结果覆盖到新关键词上）；
/// - 列表用 [ListView.builder] 懒构建，结果按天分组（日期头 + 动态卡片），
///   滚到底按游标续页，不会一次性把整库动态都拉下来；
/// - 关键词只在有结果时对当前文案做一次线性 indexOf 拆 span，不做全量正则。
/// 搜索数据入口（测试注入用）。
typedef PostSearchLoader = Future<Paged<Post>> Function(
    String query, String? cursor);

class PostSearchPage extends StatefulWidget {
  /// 从别处带进来的初始关键词（可选）。
  final String initialQuery;

  /// 分页数据入口；生产环境走 [PostApi.search]。
  final PostSearchLoader? loader;

  const PostSearchPage({super.key, this.initialQuery = '', this.loader});

  @override
  State<PostSearchPage> createState() => _PostSearchPageState();
}

class _PostSearchPageState extends State<PostSearchPage> {
  static const int _pageSize = 20;
  static const Duration _debounceDuration = Duration(milliseconds: 300);

  final TextEditingController _controller = TextEditingController();
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  /// 请求序号：只有最新一次搜索/续页的结果才允许写进状态。
  int _requestSeq = 0;

  final List<Post> _posts = [];
  String? _nextCursor;
  String _query = '';
  bool _loading = false;
  bool _loadingMore = false;
  bool _searched = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    final initial = widget.initialQuery.trim();
    if (initial.isNotEmpty) {
      _controller.text = initial;
      _query = initial;
      _search(initial);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.removeListener(_onScroll);
    _scroll.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    // 清空按钮要跟着输入显隐。
    setState(() {});
    _debounce?.cancel();
    final query = value.trim();
    if (query == _query) return;
    _debounce = Timer(_debounceDuration, () => _search(query));
  }

  void _onSubmitted(String value) {
    _debounce?.cancel();
    _search(value.trim());
  }

  void _clear() {
    _debounce?.cancel();
    _controller.clear();
    _search('');
  }

  Future<void> _search(String rawQuery) async {
    final query = rawQuery.trim();
    final seq = ++_requestSeq;
    if (query.isEmpty) {
      setState(() {
        _query = '';
        _searched = false;
        _loading = false;
        _loadingMore = false;
        _error = null;
        _nextCursor = null;
        _posts.clear();
      });
      return;
    }
    setState(() {
      _query = query;
      _searched = true;
      _loading = true;
      _loadingMore = false;
      _error = null;
      _nextCursor = null;
      _posts.clear();
    });
    try {
      final page = await _load(query, null);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _posts
          ..clear()
          ..addAll(page.items);
        _nextCursor = page.nextCursor;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loading = false;
        _error = ApiClient.errorText(e);
      });
    }
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    if (position.pixels >= position.maxScrollExtent - 320) _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || _loadingMore || _nextCursor == null || _query.isEmpty) {
      return;
    }
    final seq = _requestSeq;
    final cursor = _nextCursor;
    setState(() => _loadingMore = true);
    try {
      final page = await _load(_query, cursor);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        final existing = _posts.map((post) => post.id).toSet();
        _posts.addAll(page.items.where((post) => !existing.contains(post.id)));
        _nextCursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || seq != _requestSeq) return;
      setState(() => _loadingMore = false);
    }
  }

  Future<Paged<Post>> _load(String query, String? cursor) {
    final loader = widget.loader;
    if (loader != null) return loader(query, cursor);
    return PostApi.search(query: query, cursor: cursor, limit: _pageSize);
  }

  /// 用户改/删了动态：只就地更新当前列表，不整页重拉。
  void _replacePost(Post updated) {
    final index = _posts.indexWhere((post) => post.id == updated.id);
    if (index < 0) return;
    setState(() => _posts[index] = updated);
  }

  void _removePost(int id) {
    setState(() => _posts.removeWhere((post) => post.id == id));
  }

  void _openMedia(List<Media> medias, int index) {
    Navigator.of(context).push(
      MediaViewerPage.route(
        items: medias,
        initialIndex: index,
        heroPrefix: 'feed_',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AppGlassBackdrop(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          scrolledUnderElevation: 0,
          leading: const BackButton(),
          titleSpacing: 0,
          title: TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.search,
            style: AppText.body,
            onChanged: _onChanged,
            onSubmitted: _onSubmitted,
            decoration: InputDecoration(
              hintText: '搜索朋友圈动态',
              hintStyle: AppText.body.copyWith(color: AppColors.textTertiary),
              prefixIcon: const Icon(Icons.search, size: 20),
              prefixIconConstraints:
                  const BoxConstraints(minWidth: 36, minHeight: 36),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
              filled: true,
              fillColor: AppColors.bgSurface.withValues(alpha: 0.55),
            ),
          ),
          actions: [
            if (_controller.text.isNotEmpty)
              IconButton(
                onPressed: _clear,
                tooltip: '清空',
                icon: const Icon(Icons.close_rounded, size: 22),
              ),
          ],
        ),
        body: _buildBody(),
      ),
    );
  }

  Widget _buildBody() {
    if (!_searched) {
      return const _SearchHint();
    }
    if (_loading && _posts.isEmpty) {
      return const LoadingView(message: '正在搜索');
    }
    if (_error != null && _posts.isEmpty) {
      return EmptyState(
        icon: Icons.cloud_off_outlined,
        title: '搜索失败',
        subtitle: _error!,
        action: FilledButton(
          onPressed: () => _search(_query),
          child: const Text('重试'),
        ),
      );
    }
    if (_posts.isEmpty) {
      return const EmptyState(
        icon: Icons.search_off_rounded,
        title: '没有找到相关动态',
        subtitle: '换一个关键词试试',
      );
    }
    return _buildResults();
  }

  Widget _buildResults() {
    // 扁平化「日期头 | 动态」两种行：builder 只构建视口内的那几行。
    final rows = <_SearchRow>[];
    String? lastDate;
    for (final post in _posts) {
      final date = formatDayHeader(post.postedAt);
      if (date != lastDate) {
        lastDate = date;
        rows.add(_SearchRow.header(date));
      }
      rows.add(_SearchRow.post(post));
    }
    final hasFooter = _loadingMore || _nextCursor == null;
    return RefreshIndicator(
      color: AppColors.primary,
      onRefresh: () => _search(_query),
      child: FeedRefreshGlassLayer(
        child: ListView.builder(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: AppSpacing.xl),
          itemCount: rows.length + (hasFooter ? 1 : 0),
          itemBuilder: (context, index) {
            if (index >= rows.length) {
              return _buildFooter();
            }
            final row = rows[index];
            final date = row.date;
            if (date != null) {
              return DateHeader(
                text: date,
                height: null,
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
              );
            }
            final post = row.post!;
            return PostCard(
              key: ValueKey('search_${post.id}'),
              post: post,
              highlight: _query,
              onOpenMedia: _openMedia,
              onEdited: _replacePost,
              onDeleted: () => _removePost(post.id),
            );
          },
        ),
      ),
    );
  }

  Widget _buildFooter() {
    if (_loadingMore) {
      return const SizedBox(
        height: 64,
        child: LoadingView(compact: true),
      );
    }
    return const Padding(
      padding: EdgeInsets.only(top: 20, bottom: 32),
      child: Center(child: Text('已经到底啦', style: AppText.caption)),
    );
  }
}

/// 结果列表的一行：日期头或一条动态。
class _SearchRow {
  final String? date;
  final Post? post;

  const _SearchRow.header(this.date) : post = null;
  const _SearchRow.post(this.post) : date = null;
}

class _SearchHint extends StatelessWidget {
  const _SearchHint();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.search, size: 44, color: AppColors.textTertiary),
          const SizedBox(height: 12),
          Text(
            '输入关键词搜索朋友圈动态',
            style: AppText.body.copyWith(color: AppColors.textSecondary),
          ),
          const SizedBox(height: 6),
          const Text(
            '文字里出现关键词的动态都会列出来',
            style: AppText.caption,
          ),
        ],
      ),
    );
  }
}
