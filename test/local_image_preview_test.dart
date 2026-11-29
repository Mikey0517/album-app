import 'dart:io';

import 'package:album_app/core/local_image_preview.dart';
import 'package:album_app/models/media.dart';
import 'package:album_app/widgets/album_thumb.dart';
import 'package:album_app/widgets/safe_local_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('HEIC/HEIF/AVIF 需要先转 JPEG，其它格式直接显示', () {
    expect(LocalImagePreview.isSafeForFlutter('/a/IMG_1.HEIC'), isFalse);
    expect(LocalImagePreview.isSafeForFlutter('/a/IMG_1.heif'), isFalse);
    expect(LocalImagePreview.isSafeForFlutter('/a/IMG_1.avif'), isFalse);
    expect(LocalImagePreview.isSafeForFlutter('/a/IMG_1.jpg'), isTrue);
    expect(LocalImagePreview.isSafeForFlutter('/a/IMG_1.png'), isTrue);
    expect(LocalImagePreview.isSafeForFlutter('/a/noext'), isTrue);
  });

  test('Media 能判断本地图是不是必须先有预览', () {
    Media media(String path) => Media(
          id: 1,
          type: 'image',
          thumbUrl: null,
          url: '',
          width: null,
          height: null,
          durationMs: null,
          takenAt: DateTime(2026),
          createdAt: DateTime(2026),
          postId: null,
          originalFormat: 'heic',
          fileSize: 1,
          localPath: path,
        );
    // 现在所有本地图片都先走 JPEG 预览（大图直接解会 OOM abort）。
    expect(media('/x/a.heic').localImageNeedsPreview, isTrue);
    expect(media('/x/a.jpg').localImageNeedsPreview, isTrue);
  });

  testWidgets('HEIC 没预览时格子显示占位，不会去解码原文件', (tester) async {
    final media = Media(
      id: 1,
      type: 'image',
      thumbUrl: null,
      url: '',
      width: null,
      height: null,
      durationMs: null,
      takenAt: DateTime(2026),
      createdAt: DateTime(2026),
      postId: null,
      originalFormat: 'heic',
      fileSize: 1,
      localPath: '/tmp/not-exists.heic',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
            body: Center(
                child: SizedBox(
          width: 100,
          height: 100,
          child: AlbumThumb(media: media),
        ))),
      ),
    );
    expect(find.byType(Image), findsNothing);
  });

  testWidgets('本地视频没有封面时不把原视频交给 Image.file', (tester) async {
    final media = Media(
      id: 2,
      type: 'video',
      thumbUrl: null,
      url: '',
      width: null,
      height: null,
      durationMs: null,
      takenAt: DateTime(2026),
      createdAt: DateTime(2026),
      postId: null,
      originalFormat: 'mp4',
      fileSize: 1,
      localPath: '/tmp/not-exists.mp4',
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 100,
              height: 100,
              child: AlbumThumb(media: media),
            ),
          ),
        ),
      ),
    );
    // 视频原文件被 ImageDecoder 当图片解会按容器尺寸申请巨型 Bitmap → abort。
    expect(find.byType(Image), findsNothing);
  });

  test('resolveIfNeeded：普通 JPEG 原样返回，HEIC 交给预览转换', () async {
    final dir = await Directory.systemTemp.createTemp('safe_img_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final jpg = File('${dir.path}/a.jpg')
      ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0, 0, 0, 0, 0, 0, 0, 0, 0]);
    expect(await LocalImagePreview.resolveIfNeeded(jpg.path), jpg.path);

    // HEIC 扩展名：走 resolve（测试环境没有原生编码器，拿不到预览就返回 null）。
    final heic = File('${dir.path}/b.heic')
      ..writeAsBytesSync(
          [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63]);
    expect(await LocalImagePreview.resolveIfNeeded(heic.path), isNull);
  });

  testWidgets('SafeLocalImage 的 HEIC 没有预览时显示占位而不是去解码', (tester) async {
    final dir = Directory.systemTemp.createTempSync('safe_img_w_');
    addTearDown(() => dir.deleteSync(recursive: true));
    final heic = File('${dir.path}/c.heic')
      ..writeAsBytesSync(
          [0, 0, 0, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 100,
              height: 100,
              child: SafeLocalImage(path: heic.path),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(Image), findsNothing);
    expect(find.byIcon(Icons.image_outlined), findsOneWidget);
  });
}
