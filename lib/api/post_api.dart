import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:image_picker/image_picker.dart';

import '../core/api_client.dart';
import '../models/media.dart';
import '../models/paged.dart';
import '../models/post.dart';

class PostApi {
  static final Dio _dio = ApiClient.dio;

  /// 大文件上传时「多久没有任何字节进展」就判定连接已经死了。
  /// 正常上传时进度回调会不断把定时器往后推；锁屏/切网后的 TCP 半开连接
  /// 不会报错，只靠 2 小时的 sendTimeout 会让发布页一直转圈。
  @visibleForTesting
  static Duration uploadStallTimeout = const Duration(seconds: 90);

  static Future<Paged<Post>> list({
    String? cursor,
    int limit = 20,
  }) async {
    final response = await _dio.get<dynamic>(
      '/api/posts',
      queryParameters: {
        'limit': limit,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );
    return Paged.fromJson(_asMap(response.data), Post.fromJson);
  }

  /// 搜索朋友圈动态：文案包含 [query] 的动态，游标分页（与时间线同构）。
  static Future<Paged<Post>> search({
    required String query,
    String? cursor,
    int limit = 20,
  }) async {
    final response = await _dio.get<dynamic>(
      '/api/posts/search',
      queryParameters: {
        'q': query,
        'limit': limit,
        if (cursor != null && cursor.isNotEmpty) 'cursor': cursor,
      },
    );
    return Paged.fromJson(_asMap(response.data), Post.fromJson);
  }

  static Future<int> create({
    required String content,
    required List<XFile> files,
    void Function(int sent, int total)? onSendProgress,
  }) async {
    final form = FormData();
    if (content.trim().isNotEmpty) {
      form.fields.add(MapEntry('content', content.trim()));
    }
    for (final file in files) {
      form.files.add(
        MapEntry(
          'files',
          await MultipartFile.fromFile(file.path, filename: file.name),
        ),
      );
    }
    final cancelToken = CancelToken();
    Timer? watchdog;
    var stalled = false;
    var sendDone = false;
    void disarmWatchdog() {
      sendDone = true;
      watchdog?.cancel();
    }

    void armWatchdog() {
      if (sendDone) return;
      watchdog?.cancel();
      watchdog = Timer(uploadStallTimeout, () {
        stalled = true;
        if (!cancelToken.isCancelled) cancelToken.cancel('stalled');
      });
    }

    // 自己包一层 FormData 的流：请求体完全交给 HTTP 客户端时（handleDone）立即
    // 解除「无进展」看门狗。不能只依赖 onSendProgress 的最后一个回调恰好满足
    // sent == total —— 一旦没取消掉，看门狗会在服务端 hash/落盘/ffprobe 的
    // 几十秒到几分钟里把连接掐断（服务端日志就是响应时 Connection reset by peer）。
    late final Stream<Uint8List> body;
    final formBytes = form.finalize();
    body = formBytes.transform(
      StreamTransformer<Uint8List, Uint8List>.fromHandlers(
        handleData: (chunk, sink) => sink.add(chunk),
        handleDone: (sink) {
          disarmWatchdog();
          sink.close();
        },
        handleError: (error, stackTrace, sink) {
          disarmWatchdog();
          sink.addError(error, stackTrace);
          sink.close();
        },
      ),
    );

    armWatchdog();
    try {
      final response = await _dio.post<dynamic>(
        '/api/posts',
        data: body,
        // 朋友圈可以带 27 分钟的长视频（约 1.6GB）：默认的 5 分钟发送超时会在
        // 上传还没结束就把请求掐断。发送/处理都给足时间（其它接口仍用 5 分钟）。
        options: Options(
          sendTimeout: const Duration(hours: 2),
          receiveTimeout: const Duration(minutes: 30),
          headers: {
            Headers.contentLengthHeader: form.length,
            Headers.contentTypeHeader:
                'multipart/form-data; boundary=${form.boundary}',
          },
        ),
        cancelToken: cancelToken,
        onSendProgress: (sent, total) {
          // 进度到 99.9% 也认为发送结束（最后几字节的尾边界不一定再触发一次
          // 恰好 equal 的回调）：服务端处理阶段只由 receiveTimeout 兜底。
          if (total > 0 && sent >= total * 0.999) {
            disarmWatchdog();
          } else {
            armWatchdog();
          }
          onSendProgress?.call(sent, total);
        },
      );
      final map = _asMap(response.data);
      return (map['id'] as num).toInt();
    } on DioException catch (e) {
      if (stalled) {
        // 对外仍是 sendTimeout 语义：页面提示「网络超时」，重试由用户决定。
        throw DioException(
          requestOptions: e.requestOptions,
          type: DioExceptionType.sendTimeout,
          error: e.error,
          message: '上传长时间没有进展（${uploadStallTimeout.inSeconds} 秒）',
        );
      }
      rethrow;
    } finally {
      watchdog?.cancel();
    }
  }

  /// 往年同月同日的动态。
  static Future<List<Post>> onThisDay() async {
    final response = await _dio.get<dynamic>('/api/posts/on-this-day');
    final map = _asMap(response.data);
    final raw = map['items'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(Post.fromJson)
        .toList(growable: false);
  }

  /// 编辑已发布动态：文案 + 最终媒体顺序（media_ids），返回带 edited_at 的最新动态。
  ///
  /// 服务端保证 posted_at 不变——编辑不改变发布时间。媒体 id 需要先通过
  /// [uploadForEdit] 上传拿到，否则新选的图没有 id 可提交。
  static Future<Post> update(
    int id, {
    required String content,
    List<int>? mediaIds,
    List<int>? addMediaIds,
  }) async {
    final response = await _dio.put<dynamic>(
      '/api/posts/$id',
      data: {
        'content': content,
        if (mediaIds != null) 'media_ids': mediaIds,
        if (addMediaIds != null) 'add_media_ids': addMediaIds,
      },
    );
    return Post.fromJson(_asMap(response.data));
  }

  /// 编辑时先上传新增媒体：只落盘、不挂任何动态，返回带 id 的媒体，
  /// 由随后的 [update]（media_ids / add_media_ids）挂上去。
  static Future<List<Media>> uploadForEdit(
    List<XFile> files, {
    void Function(int sent, int total)? onSendProgress,
    CancelToken? cancelToken,
  }) async {
    final form = FormData();
    for (final file in files) {
      form.files.add(
        MapEntry(
          'files',
          await MultipartFile.fromFile(file.path, filename: file.name),
        ),
      );
    }
    final response = await _dio.post<dynamic>(
      '/api/posts/media',
      data: form,
      options: Options(
        // 编辑时也可能追加一段长视频：和发布一样给足发送时间。
        sendTimeout: const Duration(hours: 2),
        receiveTimeout: const Duration(minutes: 30),
      ),
      cancelToken: cancelToken,
      onSendProgress: onSendProgress,
    );
    final map = _asMap(response.data);
    final raw = map['items'] as List<dynamic>? ?? const [];
    return raw
        .whereType<Map<String, dynamic>>()
        .map(Media.fromJson)
        .toList(growable: false);
  }

  /// 放弃编辑时清理已经上传、但还没挂到动态上的临时媒体；失败不打扰用户。
  static Future<void> deleteUploadedMedia(Iterable<int> ids) async {
    for (final id in ids) {
      try {
        await _dio.delete<dynamic>('/api/posts/media/$id');
      } catch (_) {
        // 服务端只允许删未挂载的临时媒体；删不掉也只是不可见的残留。
      }
    }
  }

  static Future<void> delete(int id) async {
    await _dio.delete<dynamic>('/api/posts/$id');
  }

  static Map<String, dynamic> _asMap(dynamic data) {
    if (data is Map<String, dynamic>) return data;
    if (data is String) {
      return jsonDecode(data) as Map<String, dynamic>;
    }
    return const {};
  }
}
