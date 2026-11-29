import 'package:album_app/features/viewer/video_view.dart';
import 'package:album_app/models/media.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:video_player/video_player.dart';

const Duration _duration = Duration(seconds: 30);

Media _videoMedia() => Media(
      id: 1,
      type: 'video',
      thumbUrl: null,
      url: 'https://example.com/v.mp4',
      width: 1920,
      height: 1080,
      durationMs: _duration.inMilliseconds,
      takenAt: DateTime(2026, 1, 1),
      createdAt: DateTime(2026, 1, 1),
      postId: null,
    );

VideoPlayerValue _value({bool playing = true, Duration? position}) =>
    VideoPlayerValue(
      duration: _duration,
      size: const Size(1920, 1080),
      isInitialized: true,
      position: position ?? const Duration(seconds: 5),
      isPlaying: playing,
    );

/// 替身：记录倍速与 seek，不碰平台通道。
class _FakeController extends VideoPlayerController {
  _FakeController(this._initial)
      : super.networkUrl(Uri.parse('https://example.com/v.mp4'));

  final VideoPlayerValue _initial;
  final List<Duration> seeks = [];

  @override
  Future<void> initialize() async => value = _initial;

  @override
  Future<void> play() async => value = value.copyWith(isPlaying: true);

  @override
  Future<void> pause() async => value = value.copyWith(isPlaying: false);

  @override
  Future<void> seekTo(Duration position) async {
    seeks.add(position);
    value = value.copyWith(position: position);
  }

  @override
  Future<void> setPlaybackSpeed(double speed) async {
    value = value.copyWith(playbackSpeed: speed);
  }

  void emit(VideoPlayerValue next) => value = next;
}

Future<_FakeController> _pumpViewer(
  WidgetTester tester, {
  VideoPlayerValue? initial,
}) async {
  late _FakeController controller;
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        backgroundColor: Colors.black,
        body: VideoView(
          media: _videoMedia(),
          active: true,
          uiVisible: true,
          heroTag: 'media_1',
          onToggleUi: () {},
          onUserInteraction: () {},
          onPlayingChanged: (_) {},
          controllerFactory: (_) =>
              controller = _FakeController(initial ?? _value()),
        ),
      ),
    ),
  );
  await tester.pump();
  return controller;
}

void main() {
  testWidgets('倍速菜单选 2.0x 后播放器生效，暂停再播仍保持', (tester) async {
    final controller = await _pumpViewer(tester);
    expect(controller.value.playbackSpeed, 1.0);

    await tester.tap(find.text('1.0x'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2.0x').last);
    await tester.pumpAndSettle();
    expect(controller.value.playbackSpeed, 2.0);

    // 暂停再恢复：有的解码器会重置倍速，VideoView 要补一次。
    controller.emit(_value(playing: false));
    await tester.pump();
    controller.emit(_value(playing: true));
    await tester.pump();
    expect(controller.value.playbackSpeed, 2.0);
  });

  testWidgets('播放中左右滑动 = 快进/倒退（会 seek）', (tester) async {
    final controller = await _pumpViewer(tester);
    await tester.drag(find.byType(VideoView), const Offset(120, 0));
    await tester.pump();
    expect(controller.seeks, isNotEmpty);
  });

  testWidgets('暂停时左右滑动不 seek（留给 PageView 翻页）', (tester) async {
    final controller = await _pumpViewer(tester);
    // 打开后会自动播放；先暂停，再横滑。
    controller.emit(_value(playing: false));
    await tester.pump();
    await tester.drag(find.byType(VideoView), const Offset(120, 0));
    await tester.pump();
    expect(controller.seeks, isEmpty);
  });
}
