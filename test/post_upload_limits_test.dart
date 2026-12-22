import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:album_app/api/post_api.dart';
import 'package:album_app/core/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

/// 只记录请求参数、返回 `{"id":1}` 的替身。
class _CaptureAdapter implements HttpClientAdapter {
  RequestOptions? last;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    last = options;
    if (requestStream != null) await requestStream.drain<void>();
    return ResponseBody.fromString(
      jsonEncode({'id': 1}),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

/// 请求永不返回、也不消费请求流：只能靠 cancelToken 结束。
class _StallAdapter implements HttpClientAdapter {
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final completer = Completer<ResponseBody>();
    cancelFuture?.then((_) {
      if (!completer.isCompleted) {
        completer.completeError(
          DioException(
            requestOptions: options,
            type: DioExceptionType.cancel,
          ),
        );
      }
    });
    return completer.future;
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  test('朋友圈带大视频发布：单次请求的收发超时远大于默认 5 分钟', () async {
    final dio = ApiClient.dio;
    final originalAdapter = dio.httpClientAdapter;
    final options = dio.options;
    final connect = options.connectTimeout;
    final receive = options.receiveTimeout;
    final send = options.sendTimeout;
    final fake = _CaptureAdapter();
    dio.httpClientAdapter = fake;
    options
      ..connectTimeout = null
      ..receiveTimeout = null
      ..sendTimeout = null;
    addTearDown(() {
      dio.httpClientAdapter = originalAdapter;
      options
        ..connectTimeout = connect
        ..receiveTimeout = receive
        ..sendTimeout = send;
    });

    await PostApi.create(content: '带一段长视频', files: const []);
    expect(fake.last, isNotNull);
    expect(fake.last!.sendTimeout, const Duration(hours: 2));
    expect(fake.last!.receiveTimeout, const Duration(minutes: 30));
  });

  test('nginx 的 413 没带 detail 时，提示文件太大而不是 HTTP 413', () {
    final error = DioException(
      requestOptions: RequestOptions(path: '/api/posts'),
      type: DioExceptionType.badResponse,
      response: Response<String>(
        requestOptions: RequestOptions(path: '/api/posts'),
        statusCode: 413,
        data: '<html>413 Request Entity Too Large</html>',
      ),
    );
    expect(ApiClient.errorText(error), '文件太大，服务器拒绝接收这次上传');
  });

  test('上传长时间没有进展：看门狗按发送超时结束，不会一直转圈', () async {
    final dio = ApiClient.dio;
    final originalAdapter = dio.httpClientAdapter;
    final options = dio.options;
    final connect = options.connectTimeout;
    final receive = options.receiveTimeout;
    final send = options.sendTimeout;
    dio.httpClientAdapter = _StallAdapter();
    options
      ..connectTimeout = null
      ..receiveTimeout = null
      ..sendTimeout = null;
    final oldStall = PostApi.uploadStallTimeout;
    PostApi.uploadStallTimeout = const Duration(milliseconds: 30);
    addTearDown(() {
      dio.httpClientAdapter = originalAdapter;
      PostApi.uploadStallTimeout = oldStall;
      options
        ..connectTimeout = connect
        ..receiveTimeout = receive
        ..sendTimeout = send;
    });

    await expectLater(
      PostApi.create(content: '卡住的上传', files: const []),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.sendTimeout,
        ),
      ),
    );
  });
}
