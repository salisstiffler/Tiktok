import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/upload_repository.dart';

/// 拍摄/上传页(阶段 2):
/// 选择本地视频 → upload-intent 签发 → 服务端中转 PUT(带进度)
/// → complete 建记录 → 轮询转码状态 → 发布后进首页 Feed。
///
/// 生产增强方向:相机预览录制、分片断点续传、S3 预签名直传。
enum _UploadPhase { idle, uploading, transcoding, done }

class CapturePage extends ConsumerStatefulWidget {
  const CapturePage({super.key});

  @override
  ConsumerState<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends ConsumerState<CapturePage> {
  _UploadPhase _phase = _UploadPhase.idle;
  double _progress = 0; // 0~1 上传进度
  int _sentBytes = 0;
  int _totalBytes = 0;
  String _fileName = '';
  final TextEditingController _descController = TextEditingController();

  @override
  void dispose() {
    _descController.dispose();
    super.dispose();
  }

  Future<void> _pickAndUpload() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp4', 'mov', 'webm', 'm4v', 'avi'],
        withData: true, // Web 上没有真实路径,必须读字节
      );
    } catch (e) {
      _showError('无法打开文件选择器:${apiErrorText(e)}');
      return;
    }
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    final bytes = file.bytes;
    if (bytes == null) {
      _showError('无法读取文件字节,请重试');
      return;
    }
    if (bytes.length > UploadRepository.maxUploadBytes) {
      _showError('视频超过 ${UploadRepository.maxUploadBytes ~/ (1024 * 1024)}MB 上限');
      return;
    }

    setState(() {
      _phase = _UploadPhase.uploading;
      _progress = 0;
      _sentBytes = 0;
      _totalBytes = bytes.length;
      _fileName = file.name;
    });

    try {
      final uploads = ref.read(uploadRepositoryProvider);

      // 1. 签发上传会话
      final intent = await uploads.createIntent(
        sizeBytes: bytes.length,
        contentType: _contentTypeOf(file.name),
      );

      // 2. 中转上传(原始字节 PUT,带实时进度)
      await uploads.uploadContent(
        uploadId: intent.uploadId,
        bytes: bytes,
        contentType: _contentTypeOf(file.name),
        onProgress: (sent, total) {
          if (!mounted) return;
          setState(() {
            _sentBytes = sent;
            _totalBytes = total;
            _progress = total > 0 ? sent / total : 0;
          });
        },
      );

      // 3. 完成上传,进入转码
      final videoId = await uploads.complete(
        uploadId: intent.uploadId,
        description: _descController.text.trim(),
      );
      if (!mounted) return;
      setState(() {
        _phase = _UploadPhase.transcoding;
      });

      // 4. 轮询转码状态
      final status = await uploads.pollStatus(videoId);
      if (!mounted) return;
      if (status == 'published') {
        setState(() => _phase = _UploadPhase.done);
      } else if (status == 'failed') {
        _reset();
        _showError('转码失败,请检查视频编码后重试');
      } else {
        _reset();
        _showError('转码耗时较长,视频仍在处理,稍后可在个人主页查看');
      }
    } catch (e) {
      _reset();
      _showError(apiErrorText(e));
    }
  }

  String _contentTypeOf(String name) {
    final ext = name.split('.').last.toLowerCase();
    switch (ext) {
      case 'mov':
      case 'm4v':
        return 'video/quicktime';
      case 'webm':
        return 'video/webm';
      case 'avi':
        return 'video/x-msvideo';
      default:
        return 'video/mp4';
    }
  }

  void _reset() {
    if (!mounted) return;
    setState(() {
      _phase = _UploadPhase.idle;
      _progress = 0;
      _sentBytes = 0;
    });
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red.shade700),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              switch (_phase) {
                _UploadPhase.idle => _buildIdle(),
                _UploadPhase.uploading => _buildUploading(),
                _UploadPhase.transcoding => _buildTranscoding(),
                _UploadPhase.done => _buildDone(),
              },
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIdle() {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 72,
        height: 72,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppColors.secondary.withValues(alpha: 0.35),
          border: Border.all(color: AppColors.secondary, width: 4),
        ),
        child: Icon(Icons.video_call, color: AppColors.secondary, size: 40),
      ),
      const SizedBox(height: 24),
      const Text('上传视频',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text(
        '支持 mp4 / mov / webm,最大 500MB\n上传后自动转码为 720p 并发布',
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.textSecondary, height: 1.7),
      ),
      const SizedBox(height: 24),
      TextField(
        controller: _descController,
        maxLength: 200,
        style: const TextStyle(color: Colors.white),
        decoration: const InputDecoration(
          hintText: '写点介绍吧(可选)',
          hintStyle: TextStyle(color: AppColors.textSecondary),
        ),
      ),
      const SizedBox(height: 8),
      FilledButton.icon(
        onPressed: _pickAndUpload,
        icon: const Icon(Icons.upload_file),
        label: const Text('选择视频并上传'),
        style: FilledButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 16),
        ),
      ),
    ]);
  }

  Widget _buildUploading() {
    final sentMb = _sentBytes / (1024 * 1024);
    final totalMb = _totalBytes / (1024 * 1024);
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.cloud_upload, size: 64, color: AppColors.secondary),
      const SizedBox(height: 20),
      Text(_fileName,
          style: const TextStyle(fontWeight: FontWeight.bold),
          overflow: TextOverflow.ellipsis),
      const SizedBox(height: 16),
      SizedBox(
        width: 280,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: LinearProgressIndicator(
            value: _progress > 0 ? _progress : null,
            minHeight: 10,
            color: AppColors.secondary,
          ),
        ),
      ),
      const SizedBox(height: 12),
      Text(
        '${(_progress * 100).toStringAsFixed(1)}%  ·  ${sentMb.toStringAsFixed(1)} / ${totalMb.toStringAsFixed(1)} MB',
        style: const TextStyle(color: AppColors.textSecondary),
      ),
    ]);
  }

  Widget _buildTranscoding() {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const SizedBox(
        width: 56,
        height: 56,
        child: CircularProgressIndicator(strokeWidth: 4),
      ),
      const SizedBox(height: 24),
      const Text('转码中…',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text(
        '正在生成 720p 播放地址与封面,\n通常十几秒内完成,请稍候。',
        textAlign: TextAlign.center,
        style: TextStyle(color: AppColors.textSecondary, height: 1.7),
      ),
    ]);
  }

  Widget _buildDone() {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      const Icon(Icons.check_circle, size: 72, color: Colors.greenAccent),
      const SizedBox(height: 20),
      const Text('发布成功!',
          style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      const Text('视频已转码并发布到首页',
          style: TextStyle(color: AppColors.textSecondary)),
      const SizedBox(height: 28),
      FilledButton.icon(
        onPressed: () => context.go('/'),
        icon: const Icon(Icons.play_circle_outline),
        label: const Text('去首页看看'),
      ),
      const SizedBox(height: 12),
      TextButton(
        onPressed: () {
          _descController.clear();
          _reset();
        },
        child: const Text('再传一个'),
      ),
    ]);
  }
}