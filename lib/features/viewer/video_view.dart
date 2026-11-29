import 'dart:async';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../core/design/text_styles.dart';
import '../../core/formatters.dart';
import '../../core/url_utils.dart';
import '../../models/media.dart';
import 'corrected_video_layer.dart';
import 'viewer_bottom_controls.dart';
import '../../core/media_cache.dart';

class VideoView extends StatefulWidget {
  final Media media;
  final bool active;
  final bool uiVisible;
  final String heroTag;
  final VoidCallback onToggleUi;
  final VoidCallback onUserInteraction;
  final ValueChanged<bool> onPlayingChanged;
  final VoidCallback? onToggleRotation;

  /// 仅测试用：注入替身控制器，让测试不必依赖真实平台通道就能摆出
  /// 缓冲中 / 播完 / 重播这几个状态。
  @visibleForTesting
  final VideoPlayerController Function(Uri url)? controllerFactory;

  /// 控制条上的倍速菜单打开/关闭：页面据此暂停「控制条自动收起」。
  final ValueChanged<bool>? onControlsMenuVisibilityChanged;

  const VideoView({
    super.key,
    required this.media,
    required this.active,
    required this.uiVisible,
    required this.heroTag,
    required this.onToggleUi,
    required this.onUserInteraction,
    required this.onPlayingChanged,
    this.onToggleRotation,
    this.controllerFactory,
    this.onControlsMenuVisibilityChanged,
  });

  @override
  State<VideoView> createState() => _VideoViewState();
}

/// 结束 → 重播之间的 seek 必然触发平台层的一次 bufferingStart→bufferingEnd
/// （见 video_player 的 completed 事件处理器：`pause().then(seekTo(duration))`）。
/// 那是本地跳转，不是等网络数据，窗口内一律不画转圈。
const Duration videoBufferingSuppressWindow = Duration(milliseconds: 400);

/// 顶部缓冲转圈该不该出现：只有「真的在等数据」时才出现。
///
/// - 播完（[VideoPlayerValue.isCompleted] 或本控件记下的 ended）停在最后一帧，
///   平台自己那次 seek 到 duration 的 buffering 不算等待；
/// - 重播 seek 的 [suppressed] 窗口内同样不算等待。
bool shouldShowVideoBuffering(
  VideoPlayerValue value, {
  required bool error,
  required bool ended,
  required bool suppressed,
}) {
  if (error || !value.isInitialized) return false;
  if (ended || value.isCompleted) return false;
  return value.isBuffering && !suppressed;
}

class _VideoViewState extends State<VideoView> {
  VideoPlayerController? _controller;
  Timer? _bufferingSuppressTimer;
  bool _loading = true;
  bool _error = false;
  bool _ended = false;
  bool _playing = false;
  bool _buffering = false;
  bool _suppressBuffering = false;

  /// 初始化中：active 来回切时避免同时创建两个播放器。
  bool _initializing = false;

  /// 倍速，默认 1.0。
  double _speed = 1;

  /// 左右滑动快进/倒退时的目标位置；null 表示没在拖。
  Duration? _seekTarget;

  @override
  void initState() {
    super.initState();
    // 只初始化当前页：PageView 会把相邻页也 build 出来，之前每个相邻视频都
    // 立刻拉一个解码器/网络请求，视频多的相册滑一屏就起一堆。
    if (widget.active) _initialize();
  }

  Future<void> _initialize() async {
    if (_initializing || _controller != null) return;
    _initializing = true;
    try {
      final uri = Uri.parse(fullUrl(widget.media.url));
      final localPath = widget.media.localPath;
      final controller = widget.controllerFactory?.call(uri) ??
          (localPath != null && localPath.isNotEmpty
              ? VideoPlayerController.file(
                  File(localPath),
                  videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
                )
              : VideoPlayerController.networkUrl(
                  uri,
                  videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
                ));
      _controller = controller;
      await controller.initialize();
      controller.addListener(_onValueChanged);
      if (!mounted) return;
      setState(() => _loading = false);
      if (widget.active) {
        await controller.play();
        await _applySpeed(force: true);
        _notifyPlaying(true);
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = true;
        });
      }
      _notifyPlaying(false);
    } finally {
      _initializing = false;
    }
  }

  Future<void> _setSpeed(double value) async {
    _speed = value;
    if (mounted) setState(() {});
    await _applySpeed(force: true);
  }

  /// 把 [_speed] 应用到播放器。
  ///
  /// 有些解码器/状态（暂停、刚 seek 完、缓冲中）会忽略一次
  /// setPlaybackSpeed，所以「播放开始」「初始化完成」都再补一次，保证
  /// 界面上显示的倍速和实际播放一致——之前「偶尔切不了」就是被吞了。
  Future<void> _applySpeed({bool force = false}) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (!force &&
        (controller.value.playbackSpeed - _speed).abs() < 0.01) {
      return;
    }
    try {
      await controller.setPlaybackSpeed(_speed);
    } catch (_) {
      // 个别解码器不支持某些倍速，保持原来的播放速度即可。
    }
  }

  // ---- 左右滑动快进 / 倒退 ----

  /// 横向滑动的基准宽度（屏幕宽）：划满一屏 = 整个视频时长。
  double _seekBasisWidth = 1;

  Duration _clampPosition(Duration value, Duration duration) {
    if (value < Duration.zero) return Duration.zero;
    if (duration > Duration.zero && value > duration) return duration;
    return value;
  }

  void _onSeekDragStart(DragStartDetails details) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    _seekTarget = controller.value.position;
    widget.onUserInteraction();
    setState(() {});
  }

  void _onSeekDragUpdate(DragUpdateDetails details) {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    _seekTarget ??= controller.value.position;
    // 按屏幕宽度比例换算：划满一屏 = 视频全长，短视频不会一划就到底。
    final duration = controller.value.duration.inMilliseconds;
    final basis = _seekBasisWidth <= 0 ? 1.0 : _seekBasisWidth;
    final deltaMs = (details.delta.dx / basis * duration).round();
    _seekTarget = _clampPosition(
      _seekTarget! + Duration(milliseconds: deltaMs),
      controller.value.duration,
    );
    widget.onUserInteraction();
    setState(() {});
  }

  void _onSeekDragEnd(DragEndDetails details) {
    final controller = _controller;
    final target = _seekTarget;
    _seekTarget = null;
    if (controller == null || target == null) {
      if (mounted) setState(() {});
      return;
    }
    _suppressBufferingForSeek();
    controller.seekTo(target);
    widget.onUserInteraction();
    if (mounted) setState(() {});
  }

  void _onValueChanged() {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final value = controller.value;
    if (!value.isInitialized) return;
    final completed = value.duration > Duration.zero &&
        value.position >= value.duration &&
        !value.isPlaying;
    if (completed && !_ended) {
      setState(() => _ended = true);
      _notifyPlaying(false);
    } else if (!completed && _ended) {
      setState(() => _ended = false);
    }
    if (value.isPlaying != _playing) {
      final playing = value.isPlaying;
      setState(() => _playing = playing);
      // 不能走 _notifyPlaying：它看到 _playing 已经是新值会直接 return，
      // 播放/暂停就永远通知不到外面（状态栏不隐藏、控制条不自动收起的根因）。
      widget.onPlayingChanged(playing);
      if (playing) unawaited(_applySpeed());
    }
    // 缓冲起止要立刻重画，不能等 250ms 的 ticker：那是"窗口内不许出现转圈"
    // 之所以会闪一下的另一半原因。
    if (value.isBuffering != _buffering) {
      setState(() => _buffering = value.isBuffering);
    }
  }

  void _notifyPlaying(bool value) {
    if (_playing == value) return;
    _playing = value;
    widget.onPlayingChanged(value);
  }

  /// 重播 / 从末尾拉起播放都要先 seek 回 0：窗口内屏蔽缓冲转圈。
  void _suppressBufferingForSeek() {
    _bufferingSuppressTimer?.cancel();
    if (!_suppressBuffering && mounted) {
      setState(() => _suppressBuffering = true);
    }
    _bufferingSuppressTimer = Timer(videoBufferingSuppressWindow, () {
      if (!mounted) return;
      setState(() => _suppressBuffering = false);
    });
  }

  Future<void> _replay() async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    _suppressBufferingForSeek();
    await controller.seekTo(Duration.zero);
    await controller.play();
    if (mounted) setState(() => _ended = false);
    _notifyPlaying(true);
  }

  @override
  void didUpdateWidget(covariant VideoView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active == widget.active) return;
    if (widget.active && _controller == null && !_error) {
      // 划到这一页才创建播放器。
      _initialize();
      return;
    }
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    if (!widget.active) {
      controller.pause();
      _notifyPlaying(false);
    } else if (!_ended) {
      controller.play();
      _notifyPlaying(true);
    }
  }

  @override
  void dispose() {
    _bufferingSuppressTimer?.cancel();
    _controller?.removeListener(_onValueChanged);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _seekBasisWidth = MediaQuery.sizeOf(context).width;
    final controller = _controller;
    final initialized = controller != null && controller.value.isInitialized;
    final thumb = widget.media.thumbUrl;
    final localThumb = widget.media.localThumbPath;
    final Widget? poster = localThumb != null && localThumb.isNotEmpty
        ? Image.file(File(localThumb), fit: BoxFit.contain)
        : (thumb != null && thumb.isNotEmpty
            ? CachedNetworkImage(
                cacheManager: MediaCache.manager,
                imageUrl: fullUrl(thumb),
                fit: BoxFit.contain,
                errorWidget: (_, __, ___) => const SizedBox.shrink(),
              )
            : null);
    // 暂停时把横向拖拽让给 PageView（左右切换媒体）；只有播放中才是快进/倒退。
    final seeking = initialized && controller.value.isPlaying;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onToggleUi,
      onHorizontalDragStart: seeking ? _onSeekDragStart : null,
      onHorizontalDragUpdate: seeking ? _onSeekDragUpdate : null,
      onHorizontalDragEnd: seeking ? _onSeekDragEnd : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: Colors.black),
          if (poster != null)
            IgnorePointer(
              child: Opacity(
                opacity: initialized ? 0 : 1,
                child: Hero(
                  tag: widget.heroTag,
                  child: poster,
                ),
              ),
            ),
          if (initialized)
            CorrectedVideoLayer(
              value: controller.value,
              child: VideoPlayer(controller),
            ),
          if (_loading)
            const Center(
              child: SizedBox(
                width: 26,
                height: 26,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Colors.white70,
                ),
              ),
            ),
          if (_error)
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.play_disabled_outlined,
                      size: 44, color: Colors.white38),
                  const SizedBox(height: 10),
                  Text('视频加载失败',
                      style: AppText.bodySmall.copyWith(
                        color: Colors.white70,
                      )),
                  const SizedBox(height: 12),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _loading = true;
                        _error = false;
                      });
                      _controller?.dispose();
                      _controller = null;
                      _initialize();
                    },
                    child: const Text('重试'),
                  ),
                ],
              ),
            ),
          if (initialized)
            Positioned(
              top: 84,
              left: 0,
              right: 0,
              child: VideoBufferingIndicator(
                value: controller.value,
                ended: _ended,
                suppressed: _suppressBuffering,
                error: _error,
              ),
            ),
          if (_ended && initialized)
            Center(
              child: Material(
                color: Colors.black45,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () {
                    widget.onToggleUi();
                    _replay();
                  },
                  child: const Padding(
                    padding: EdgeInsets.all(18),
                    child: Icon(Icons.replay_rounded,
                        size: 32, color: Colors.white),
                  ),
                ),
              ),
            ),
          if (_seekTarget != null && initialized)
            Positioned.fill(
              child: IgnorePointer(
                child: Center(
                  child: _SeekHud(
                    target: _seekTarget!,
                    from: controller.value.position,
                    duration: controller.value.duration,
                  ),
                ),
              ),
            ),
          if (initialized && widget.uiVisible)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: IgnorePointer(
                ignoring: false,
                // 进度/时间只让控制条自己跟着 controller 重建（原来靠 250ms
                // 定时 setState 整个 VideoView，暂停时也在白刷）。
                child: ValueListenableBuilder<VideoPlayerValue>(
                  valueListenable: controller,
                  builder: (context, _, __) => ViewerVideoControls(
                    controller: controller,
                    onInteraction: widget.onUserInteraction,
                    onToggleRotation: widget.onToggleRotation,
                    onRestart: _suppressBufferingForSeek,
                    speed: _speed,
                    onSpeedChanged: _setSpeed,
                    onMenuVisibilityChanged:
                        widget.onControlsMenuVisibilityChanged,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 顶部那枚缓冲转圈：真的在等数据时才出现，其余时候是零尺寸的占位。
///
/// 播完停在最后一帧、结束→重播的 seek 窗口里都不画（见
/// [shouldShowVideoBuffering]）。
class VideoBufferingIndicator extends StatelessWidget {
  const VideoBufferingIndicator({
    super.key,
    required this.value,
    required this.ended,
    required this.suppressed,
    this.error = false,
  });

  final VideoPlayerValue value;
  final bool ended;
  final bool suppressed;
  final bool error;

  @override
  Widget build(BuildContext context) {
    if (!shouldShowVideoBuffering(
      value,
      error: error,
      ended: ended,
      suppressed: suppressed,
    )) {
      return const SizedBox.shrink();
    }
    return const Center(
      child: SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: Colors.white70,
        ),
      ),
    );
  }
}

/// 左右滑动时的提示：快进/倒退多少秒 + 目标时间。
class _SeekHud extends StatelessWidget {
  final Duration target;
  final Duration from;
  final Duration duration;

  const _SeekHud({
    required this.target,
    required this.from,
    required this.duration,
  });

  @override
  Widget build(BuildContext context) {
    final deltaMs = target.inMilliseconds - from.inMilliseconds;
    final forward = deltaMs >= 0;
    final seconds = (deltaMs.abs() / 1000).round();
    final label = '${forward ? '快进' : '倒退'} ${seconds}s';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                forward
                    ? Icons.fast_forward_rounded
                    : Icons.fast_rewind_rounded,
                size: 18,
                color: Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: AppText.caption.copyWith(color: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            '${formatDuration(target.inMilliseconds)} / '
            '${formatDuration(duration.inMilliseconds)}',
            style: AppText.caption.copyWith(color: Colors.white70),
          ),
        ],
      ),
    );
  }
}
