import 'package:dio/dio.dart' show Options;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/api_client.dart';

/// 上传会话(服务端 /videos/upload-intent 返回)。
class UploadIntent {
  const UploadIntent({
    required this.uploadId,
    required this.objectKey,
    required this.uploadUrl,
    required this.expiresAt,
    required this.maxDurationMs,
  });

  final int uploadId;
  final String objectKey;
  final String uploadUrl;
  final int expiresAt;
  final int maxDurationMs;

  factory UploadIntent.fromJson(Map<String, dynamic> json) => UploadIntent(
        uploadId: (json['uploadId'] as num).toInt(),
        objectKey: json['objectKey'] as String? ?? '',
        uploadUrl: json['uploadUrl'] as String? ?? '',
        expiresAt: (json['expiresAt'] as num?)?.toInt() ?? 0,
        maxDurationMs: (json['maxDurationMs'] as num?)?.toInt() ?? 0,
      );
}

/// 上传管线:签发意图 → 中转 PUT → 完成 → 轮询转码状态。
///
/// 默认走服务端中转(兼容性最好);生产大规模场景可切换
/// S3 预签名直传(服务端 S3Storage.presignedPutUrl 已具备)。
class UploadRepository {
  UploadRepository(this._client);

  final ApiClient _client;

  /// 与服务端 AppConfig 保持一致的上限。
  static const int maxUploadBytes = 500 * 1024 * 1024; // 500MB
  static const int maxDurationMs = 600 * 1000; // 600s

  /// 1. 签发上传会话。
  Future<UploadIntent> createIntent({
    required int sizeBytes,
    String contentType = 'video/mp4',
    int? durationMs,
  }) async {
    final response = await _client.dio.post('/videos/upload-intent', data: {
      'sizeBytes': sizeBytes,
      'contentType': contentType,
      if (durationMs != null) 'durationMs': durationMs,
    });
    return UploadIntent.fromJson(
        response.data['data'] as Map<String, dynamic>);
  }

  /// 2. 中转上传:PUT 原始字节。
  ///
  /// 服务端要求 Content-Length;dio 对 List&lt;int&gt; 数据会自动携带,
  /// Web(XHR/fetch)同样自动设置,无需手工拼 header。
  Future<void> uploadContent({
    required int uploadId,
    required List<int> bytes,
    String contentType = 'video/mp4',
    void Function(int sent, int total)? onProgress,
  }) async {
    await _client.dio.put(
      '/videos/upload/$uploadId',
      data: bytes,
      options: Options(
        contentType: contentType,
        sendTimeout: const Duration(minutes: 10),
        receiveTimeout: const Duration(minutes: 2),
      ),
      onSendProgress: onProgress,
    );
  }

  /// 3. 完成上传:服务端建视频记录并置为 processing。
  ///
  /// 返回新视频 id。
  Future<String> complete({
    required int uploadId,
    String description = '',
  }) async {
    final response = await _client.dio.post('/videos/complete', data: {
      'uploadId': uploadId,
      'description': description,
    });
    final data = response.data['data'] as Map<String, dynamic>;
    // 服务端以字符串下发 64 位 ID;toString() 兼容数字/字符串两种形态
    return data['videoId'].toString();
  }

  /// 3b. 分段拍摄完成(阶段 8):按 uploadIds 顺序拼接各段为一条视频。
  ///
  /// 服务端用 FFmpeg concat 拼接后进入转码队列;返回新视频 id。
  Future<String> completeSegment({
    required List<int> uploadIds,
    String description = '',
  }) async {
    final response = await _client.dio.post(
      '/videos/complete-segment',
      data: {
        // 与下发约定一致:ID 以字符串数组传入
        'uploadIds': uploadIds.map((id) => id.toString()).toList(),
        'description': description,
      },
    );
    final data = response.data['data'] as Map<String, dynamic>;
    return data['videoId'].toString();
  }

  /// 4. 轮询转码状态,直到 published / failed / 超时。
  ///
  /// 返回最终状态字符串('timeout' 表示轮询超时,视频仍在处理)。
  Future<String> pollStatus(
    String videoId, {
    Duration timeout = const Duration(minutes: 5),
    Duration interval = const Duration(seconds: 2),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      final response = await _client.dio.get('/videos/$videoId/status');
      final data = response.data['data'] as Map<String, dynamic>;
      final status = data['status'] as String;
      if (status == 'published' || status == 'failed') return status;
      await Future.delayed(interval);
    }
    return 'timeout';
  }
}

final uploadRepositoryProvider = Provider<UploadRepository>(
  (ref) => UploadRepository(ApiClient.instance),
);