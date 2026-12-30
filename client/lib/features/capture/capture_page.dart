import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_client.dart';
import '../../core/theme/app_theme.dart';
import '../../data/repositories/upload_repository.dart';
import 'camera_session.dart';
import 'draft_store.dart';
import 'draft_types.dart';
import 'segment_recording.dart';

/// 拍摄/发布页(阶段 8 重构):分段拍。
///
/// - 移动端:内置相机预览,点击录制一段(≤[maxSegmentSeconds]s 自动停),
///   可连续录多段;也可"添加文件"混入本地视频段。
/// - Web 端:camera 插件实验性支持,降级为多文件选择分段(相机桩返回 null)。
/// - 发布:每段独立签发上传会话并中转上传 → 服务端 FFmpeg concat 按序拼接
///   → 转码 720p → 发布进首页 Feed。
enum _Phase { editing, uploading, transcoding, done }

class CapturePage extends ConsumerStatefulWidget {
  const CapturePage({super.key});

  @override
  ConsumerState<CapturePage> createState() => _CapturePageState();
}

class _CapturePageState extends ConsumerState<CapturePage> {
  /// 单段最长时长(TikTok 单条约 10 分钟,分段上限 10 段,60s/段足够覆盖)。
  static const int maxSegmentSeconds = 60;

  // ---- 相机 ----
  CameraSession? _camera;
  bool _cameraTried = false;
  CameraFailure? _cameraFailure; // null=成功或 Web 降级;非 null 给出对应引导
  bool _recording = false;
  int _recordMs = 0;
  Timer? _recordTimer;

  // ---- 草稿箱(阶段 8b)----
  final DraftStore _draftStore = DraftStore();
  List<DraftMeta> _drafts = [];

  // ---- 分段与上传 ----
  final List<SegmentRecording> _segments = [];
  _Phase _phase = _Phase.editing;
  double _progress = 0;
  int _uploadIndex = 0; // 当前正在上传第几段(1 起,展示用)
  final TextEditingController _descController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _initCamera();
    _refreshDrafts();
  }

  Future<void> _initCamera() async {
    final (session, failure) = await CameraSession.tryCreate();
    if (!mounted) {
      await session?.dispose();
      return;
    }
    setState(() {
      _camera = session;
      _cameraFailure = failure;
      _cameraTried = true;
    });
  }

  /// 权限被拒后重试(重新走权限请求流程)。
  Future<void> _retryCamera() async {
    setState(() {
      _cameraTried = false;
      _cameraFailure = null;
    });
    await _initCamera();
  }

  Future<void> _switchCamera() async {
    final cam = _camera;
    if (cam == null || _recording) return;
    final ok = await cam.switchCamera();
    if (!mounted) return;
    if (ok) {
      setState(() {}); // 控制器已更换,重建预览
    } else {
      _showError('切换摄像头失败');
    }
  }

  Future<void> _refreshDrafts() async {
    final metas = await _draftStore.list();
    if (!mounted) return;
    setState(() => _drafts = metas);
  }

  @override
  void dispose() {
    _recordTimer?.cancel();
    _camera?.dispose();
    _descController.dispose();
    super.dispose();
  }

  // ---- 录制 ----

  Future<void> _toggleRecord() async {
    final cam = _camera;
    if (cam == null) return;
    if (!_recording) {
      final ok = await cam.startRecording();
      if (!ok) {
        _showError('无法开始录制,请检查相机权限或设备占用');
        return;
      }
      setState(() {
        _recording = true;
        _recordMs = 0;
      });
      _recordTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
        setState(() => _recordMs += 100);
        if (_recordMs >= maxSegmentSeconds * 1000) _toggleRecord(); // 到时自动停
      });
    } else {
      _recordTimer?.cancel();
      final bytes = await cam.stopRecording();
      if (!mounted) return;
      setState(() => _recording = false);
      if (bytes == null || bytes.isEmpty) {
        _showError('录制读取失败,请重试');
        return;
      }
      setState(() {
        _segments.add(SegmentRecording(bytes: bytes, durationMs: _recordMs));
      });
    }
  }

  // ---- 文件分段(Web 降级 / 移动端混投)----

  Future<void> _addFiles() async {
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['mp4', 'mov', 'webm', 'm4v', 'avi'],
        allowMultiple: true,
        withData: true, // Web 上没有真实路径,必须读字节
      );
    } catch (e) {
      _showError('无法打开文件选择器:${apiErrorText(e)}');
      return;
    }
    if (result == null || result.files.isEmpty) return;
    final added = <SegmentRecording>[];
    for (final file in result.files) {
      final bytes = file.bytes;
      if (bytes == null) continue;
      if (bytes.length > UploadRepository.maxUploadBytes) {
        _showError('${file.name} 超过 ${UploadRepository.maxUploadBytes ~/ (1024 * 1024)}MB 上限,已跳过');
        continue;
      }
      added.add(SegmentRecording(
        bytes: bytes,
        durationMs: 0,
        sourceName: file.name,
      ));
    }
    if (added.isNotEmpty) setState(() => _segments.addAll(added));
  }

  void _removeSegment(int index) {
    if (_recording) return;
    setState(() => _segments.removeAt(index));
  }

  String _contentTypeOf(SegmentRecording seg) {
    final name = seg.sourceName ?? '';
    final ext = name.contains('.') ? name.split('.').last.toLowerCase() : 'mp4';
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

  // ---- 发布 ----

  Future<void> _publish() async {
    if (_segments.isEmpty) return;
    if (_recording) await _toggleRecord(); // 录制中发布:先收尾当前段

    setState(() {
      _phase = _Phase.uploading;
      _progress = 0;
      _uploadIndex = 1;
    });

    try {
      final uploads = ref.read(uploadRepositoryProvider);
      final totalBytes = _segments.fold<int>(0, (s, r) => s + r.sizeBytes);
      var sentBefore = 0;
      final uploadIds = <int>[];

      // 1. 逐段:签发会话 → 中转上传(总进度条)。
      for (var i = 0; i < _segments.length; i++) {
        final seg = _segments[i];
        final intent = await uploads.createIntent(
          sizeBytes: seg.sizeBytes,
          contentType: _contentTypeOf(seg),
        );
        await uploads.uploadContent(
          uploadId: intent.uploadId,
          bytes: seg.bytes,
          contentType: _contentTypeOf(seg),
          onProgress: (sent, total) {
            if (!mounted) return;
            setState(() {
              _uploadIndex = i + 1;
              _progress = totalBytes > 0
                  ? ((sentBefore + sent) / totalBytes).clamp(0.0, 1.0)
                  : 0;
            });
          },
        );
        sentBefore += seg.sizeBytes;
        uploadIds.add(intent.uploadId);
      }

      // 2. 完成:单段走原 complete;多段走 complete-segment(服务端 FFmpeg 拼接)。
      setState(() => _phase = _Phase.transcoding);
      final videoId = _segments.length == 1
          ? await uploads.complete(
              uploadId: uploadIds.single,
              description: _descController.text.trim(),
            )
          : await uploads.completeSegment(
              uploadIds: uploadIds,
              description: _descController.text.trim(),
            );

      // 3. 轮询转码状态。
      final status = await uploads.pollStatus(videoId);
      if (!mounted) return;
      if (status == 'published') {
        setState(() => _phase = _Phase.done);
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

  void _reset() {
    if (!mounted) return;
    setState(() {
      _phase = _Phase.editing;
      _progress = 0;
      _segments.clear();
    });
  }

  // ---- 草稿箱(阶段 8b)----

  Future<void> _saveDraft() async {
    if (_segments.isEmpty) {
      _showError('还没有可保存的内容');
      return;
    }
    if (_recording) await _toggleRecord(); // 录制中保存:先收尾当前段
    try {
      await _draftStore.save(
        description: _descController.text.trim(),
        segments: _segments,
      );
      _descController.clear();
      setState(() => _segments.clear());
      await _refreshDrafts();
      _showInfo('已保存到草稿箱');
    } catch (e) {
      _showError('保存草稿失败:${apiErrorText(e)}');
    }
  }

  Future<void> _restoreDraft(DraftMeta draft) async {
    if (_segments.isNotEmpty) {
      _showError('请先完成或清空当前内容,再恢复草稿');
      return;
    }
    final loaded = await _draftStore.load(draft.id);
    if (!mounted) return;
    if (loaded == null) {
      _showError('草稿已损坏,请删除后重试');
      await _refreshDrafts();
      return;
    }
    setState(() {
      _segments.addAll(loaded.segments);
      _descController.text = loaded.description;
    });
    await _draftStore.delete(draft.id);
    await _refreshDrafts();
    _showInfo('草稿已恢复');
  }

  Future<void> _deleteDraft(DraftMeta draft) async {
    await _draftStore.delete(draft.id);
    await _refreshDrafts();
  }

  void _showError(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message), backgroundColor: Colors.red.shade700),
    );
  }

  void _showInfo(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _showDraftSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.grey.shade900,
      isScrollControlled: true,
      builder: (sheetContext) {
        final metas = _drafts;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    const Text('草稿箱',
                        style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white)),
                    const Spacer(),
                    if (!_draftStore.persistent)
                      const Text('当前浏览器版本的草稿不持久',
                          style: TextStyle(
                              color: AppColors.textSecondary, fontSize: 11)),
                  ],
                ),
              ),
              if (metas.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(32),
                  child: Text('暂无草稿',
                      style: TextStyle(color: AppColors.textSecondary)),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: metas.length,
                    itemBuilder: (context, i) {
                      final d = metas[i];
                      final t = DateTime.fromMillisecondsSinceEpoch(d.createdAt);
                      return ListTile(
                        title: Text(
                          d.description.isEmpty ? '(无描述)' : d.description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: Colors.white),
                        ),
                        subtitle: Text(
                          '${d.segmentCount} 段 · ${d.sizeLabel} · '
                          '${t.month}/${t.day} '
                          '${t.hour}:${t.minute.toString().padLeft(2, '0')}',
                          style: const TextStyle(
                              color: AppColors.textSecondary, fontSize: 12),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            TextButton(
                              onPressed: () {
                                Navigator.of(sheetContext).pop();
                                _restoreDraft(d);
                              },
                              child: const Text('恢复'),
                            ),
                            IconButton(
                              onPressed: () => _deleteDraft(d),
                              icon: const Icon(Icons.delete_outline,
                                  color: Colors.redAccent),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  // ---- UI ----

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: switch (_phase) {
          _Phase.editing => _buildEditing(),
          _Phase.uploading => _buildUploading(),
          _Phase.transcoding => _buildTranscoding(),
          _Phase.done => _buildDone(),
        },
      ),
    );
  }

  Widget _buildEditing() {
    return Column(
      children: [
        // 顶部:标题 + 相机可用性提示
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              const Text('拍摄',
                  style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: Colors.white)),
              const Spacer(),
              IconButton(
                onPressed: _showDraftSheet,
                icon: Badge(
                  isLabelVisible: _drafts.isNotEmpty,
                  label: Text('${_drafts.length}'),
                  child: const Icon(Icons.folder_open, color: Colors.white70),
                ),
                tooltip: '草稿箱',
              ),
              if (_cameraTried && _camera == null)
                Text(
                  _cameraFailure == CameraFailure.permissionDenied
                      ? '相机权限未授予,录制不可用'
                      : _cameraFailure == CameraFailure.noCamera
                          ? '未检测到相机,可选择文件分段上传'
                          : _cameraFailure == CameraFailure.initFailed
                              ? '相机初始化失败,可选择文件分段上传'
                              : '暂不支持内置相机,可选择文件分段上传',
                  style: const TextStyle(
                      color: AppColors.textSecondary, fontSize: 12),
                ),
            ],
          ),
        ),

        // 预览区(移动端相机;无相机时占位)
        Expanded(
          child: Center(
            child: _camera != null
                ? AspectRatio(
                    aspectRatio: 9 / 16,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _camera!.buildPreview(context),
                          if (_recording)
                            Positioned(
                              top: 12,
                              left: 12,
                              child: _buildRecordBadge(),
                            ),
                          if (_camera!.canSwitchCamera && !_recording)
                            Positioned(
                              bottom: 12,
                              right: 12,
                              child: IconButton.filled(
                                onPressed: _switchCamera,
                                icon: const Icon(Icons.cameraswitch),
                                tooltip: '切换前后摄像头',
                                style: IconButton.styleFrom(
                                  backgroundColor:
                                      Colors.black.withValues(alpha: 0.5),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  )
                : _buildPreviewPlaceholder(),
          ),
        ),

        // 分段列表
        if (_segments.isNotEmpty)
          SizedBox(
            height: 64,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: _segments.length,
              separatorBuilder: (_, __) => const SizedBox(width: 8),
              itemBuilder: (context, i) => _buildSegmentChip(i),
            ),
          ),

        // 描述 + 操作区
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
          child: Column(
            children: [
              TextField(
                controller: _descController,
                maxLength: 200,
                style: const TextStyle(color: Colors.white),
                decoration: const InputDecoration(
                  hintText: '写点介绍吧,可加 #话题(可选)',
                  hintStyle: TextStyle(color: AppColors.textSecondary),
                  isDense: true,
                  counterText: '',
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  // 添加文件(所有平台;Web 为主力入口)
                  IconButton.filledTonal(
                    onPressed: _recording ? null : _addFiles,
                    icon: const Icon(Icons.video_library),
                    tooltip: '添加视频文件作为分段',
                  ),
                  // 保存到草稿箱(阶段 8b)
                  IconButton.filledTonal(
                    onPressed: (_segments.isEmpty || _recording) ? null : _saveDraft,
                    icon: const Icon(Icons.save_alt),
                    tooltip: '保存到草稿箱',
                  ),
                  // 录制按钮(仅移动端有相机时)
                  if (_camera != null)
                    _buildRecordButton(),
                  // 发布
                  FilledButton.icon(
                    onPressed: _segments.isEmpty ? null : _publish,
                    icon: const Icon(Icons.publish),
                    label: Text(_segments.isEmpty
                        ? '发布'
                        : '发布 ${_segments.length} 段'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 14),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPreviewPlaceholder() {
    final denied = _cameraFailure == CameraFailure.permissionDenied;
    return Container(
      width: 220,
      height: 380,
      decoration: BoxDecoration(
        color: Colors.grey.shade900,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade700),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            denied ? Icons.lock_outline : Icons.videocam_off,
            size: 48,
            color: AppColors.textSecondary,
          ),
          const SizedBox(height: 12),
          Text(
            denied
                ? '相机权限未授予\n请在系统设置中允许后重试'
                : '相机预览不可用\n请添加视频文件',
            textAlign: TextAlign.center,
            style: const TextStyle(
                color: AppColors.textSecondary, height: 1.6),
          ),
          if (denied) ...[
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: _cameraTried ? _retryCamera : null,
              child: const Text('重试'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRecordBadge() {
    final seconds = _recordMs / 1000;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: const BoxDecoration(
                color: Colors.red, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            '${seconds.toStringAsFixed(1)}s / ${maxSegmentSeconds}s',
            style: const TextStyle(color: Colors.white, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildRecordButton() {
    return GestureDetector(
      onTap: _toggleRecord,
      child: Container(
        width: 68,
        height: 68,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: _recording ? Colors.white : AppColors.secondary,
          border: Border.all(color: Colors.white, width: 4),
        ),
        child: Center(
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            width: _recording ? 28.0 : 52,
            height: _recording ? 28.0 : 52,
            decoration: BoxDecoration(
              color: _recording ? Colors.red : Colors.white,
              borderRadius:
                  BorderRadius.circular(_recording ? 6 : 26),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSegmentChip(int i) {
    final seg = _segments[i];
    final label = seg.sourceName != null
        ? '段${i + 1} · ${seg.sizeLabel}'
        : '段${i + 1} · ${seg.durationLabel} · ${seg.sizeLabel}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppColors.secondary.withValues(alpha: 0.2),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppColors.secondary),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(color: Colors.white, fontSize: 12)),
          const SizedBox(width: 4),
          GestureDetector(
            onTap: () => _removeSegment(i),
            child: const Icon(Icons.close, size: 14, color: Colors.white70),
          ),
        ],
      ),
    );
  }

  Widget _buildUploading() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.cloud_upload, size: 64, color: AppColors.secondary),
          const SizedBox(height: 20),
          Text('上传中… 第 $_uploadIndex / ${_segments.length} 段',
              style: const TextStyle(fontWeight: FontWeight.bold)),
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
            '${(_progress * 100).toStringAsFixed(1)}%',
            style: const TextStyle(color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildTranscoding() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 56,
            height: 56,
            child: CircularProgressIndicator(strokeWidth: 4),
          ),
          const SizedBox(height: 24),
          Text(
            _segments.length > 1 ? '拼接转码中…' : '转码中…',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          Text(
            _segments.length > 1
                ? '正在按顺序拼接 ${_segments.length} 段并生成 720p 播放地址与封面,\n通常十几秒内完成。'
                : '正在生成 720p 播放地址与封面,\n通常十几秒内完成,请稍候。',
            textAlign: TextAlign.center,
            style: const TextStyle(color: AppColors.textSecondary, height: 1.7),
          ),
        ],
      ),
    );
  }

  Widget _buildDone() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(Icons.check_circle, size: 72, color: Colors.greenAccent),
          const SizedBox(height: 20),
          const Text('发布成功!',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Text('视频已转码并发布到首页${_segments.length > 1 ? '(${_segments.length} 段拼接)' : ''}',
              style: const TextStyle(color: AppColors.textSecondary)),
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
            child: const Text('再拍一条'),
          ),
        ],
      ),
    );
  }
}