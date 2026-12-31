import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/config/app_config.dart';
import '../../core/network/api_client.dart';
import '../../core/network/chat_socket.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../../data/models/models.dart';
import '../../data/repositories/auth_repository.dart';
import '../../data/repositories/message_repository.dart';

/// 聊天页(阶段 5):REST 历史 + WebSocket 实时收发。
///
/// 消息流策略:
/// - 打开时 REST 拉取历史 + 标记已读;
/// - 发送优先走 WebSocket(服务端会向所有设备回推 echo,天然同步);
/// - WS 未连接时降级 REST 发送并本地追加;
/// - 收到的 echo 按消息 id 去重。
class ChatPage extends ConsumerStatefulWidget {
  const ChatPage({super.key, required this.conversationId});

  final String conversationId;

  @override
  ConsumerState<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends ConsumerState<ChatPage> {
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  Conversation? _conversation;
  List<ChatMessage> _messages = [];
  final Set<String> _seenIds = {};
  bool _loading = true;
  bool _sending = false;
  String? _myId;
  StreamSubscription<ChatSocketEvent>? _wsSub;
  bool _wsReady = false;

  String get _convId => widget.conversationId;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    // 本人 id(用于气泡左右对齐)
    try {
      final me = await ref.read(authRepositoryProvider).me();
      if (mounted) setState(() => _myId = me.id);
    } catch (_) {}

    // 1. 会话信息 + 历史消息
    try {
      final convs = await ref.read(messageRepositoryProvider).listConversations();
      _conversation = convs.where((c) => c.id == _convId).firstOrNull;
      final messages = await ref.read(messageRepositoryProvider).listMessages(_convId);
      if (!mounted) return;
      setState(() {
        _messages = messages;
        _seenIds.addAll(messages.map((m) => m.id));
        _loading = false;
      });
      await ref.read(messageRepositoryProvider).markRead(_convId);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }

    // 2. WebSocket 实时通道
    await ChatSocket.instance.connect();
    if (!mounted) return;
    setState(() => _wsReady = ChatSocket.instance.isConnected);
    _wsSub = ChatSocket.instance.events.listen(_onSocketEvent);
    _scrollToBottom();
  }

  @override
  void dispose() {
    _wsSub?.cancel();
    _inputCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onSocketEvent(ChatSocketEvent event) {
    if (!mounted) return;
    if (event is ChatSocketConnected) {
      setState(() => _wsReady = true);
    } else if (event is ChatSocketMessage) {
      final msg = event.message;
      if (msg.conversationId != _convId) return;
      if (_seenIds.contains(msg.id)) return; // 去重(echo 与本地追加)
      setState(() {
        _seenIds.add(msg.id);
        _messages.add(msg);
      });
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
      }
    });
  }

  Future<void> _send() async {
    final content = _inputCtrl.text.trim();
    if (content.isEmpty || _sending) return;
    setState(() => _sending = true);
    _inputCtrl.clear();
    try {
      final sent = await ChatSocket.instance.sendText(_convId, content);
      if (!sent) {
        // WS 未连接:降级 REST 发送并本地追加
        final msg = await ref.read(messageRepositoryProvider).sendMessage(_convId, content);
        if (mounted && !_seenIds.contains(msg.id)) {
          setState(() {
            _seenIds.add(msg.id);
            _messages.add(msg);
          });
        }
      }
      // WS 发送成功时由服务端 echo 追加,此处不重复添加
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  /// 选图 → 上传 → 发图片消息(阶段 5b)。取消选择则静默返回。
  Future<void> _pickAndSendImage() async {
    if (_sending) return;
    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(type: FileType.image, withData: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
      return;
    }
    final file = result?.files.firstOrNull;
    if (file == null) return; // 用户取消

    setState(() => _sending = true);
    try {
      // xFile.readAsBytes:Web 端读 bytes,移动端读 path,两端通用。
      final bytes = await file.xFile.readAsBytes();
      final ext = (file.extension ?? '').toLowerCase();
      final contentType = switch (ext) {
        'png' => 'image/png',
        'gif' => 'image/gif',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      final url = await ref.read(messageRepositoryProvider).uploadImage(bytes, contentType: contentType);

      final sent = await ChatSocket.instance.sendImage(_convId, url);
      if (!sent) {
        // WS 未连接:降级 REST 发送并本地追加
        final msg = await ref.read(messageRepositoryProvider)
            .sendMessage(_convId, url, contentType: 'image');
        if (mounted && !_seenIds.contains(msg.id)) {
          setState(() {
            _seenIds.add(msg.id);
            _messages.add(msg);
          });
        }
      }
      // WS 发送成功时由服务端 echo 追加,此处不重复添加
      _scrollToBottom();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(apiErrorText(e))));
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final peer = _conversation?.peer;
    return Scaffold(
      appBar: AppBar(
        title: GestureDetector(
          onTap: peer != null ? () => context.push('/user/${peer.id}') : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(peer?.nickname ?? '聊天'),
              if (!_wsReady)
                const Text(
                  '离线,重连中…',
                  style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                ),
            ],
          ),
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _messages.isEmpty
                    ? const Center(
                        child: Text(
                          '还没有消息,发送第一条打个招呼吧',
                          style: TextStyle(color: AppColors.textSecondary),
                        ),
                      )
                    : ListView.builder(
                        controller: _scrollCtrl,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemCount: _messages.length,
                        itemBuilder: (context, i) => _Bubble(
                          message: _messages[i],
                          isMine: _messages[i].senderId == _myId,
                        ),
                      ),
          ),
          SafeArea(
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
              decoration: const BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: Color(0xFF1F2937))),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: _sending ? null : _pickAndSendImage,
                    icon: const Icon(Icons.add_photo_alternate_outlined),
                    tooltip: '发送图片',
                    color: AppColors.textSecondary,
                  ),
                  Expanded(
                    child: TextField(
                      controller: _inputCtrl,
                      onSubmitted: (_) => _send(),
                      textInputAction: TextInputAction.send,
                      style: const TextStyle(color: AppColors.textPrimary),
                      decoration: InputDecoration(
                        hintText: '发消息…',
                        hintStyle: const TextStyle(color: AppColors.textSecondary),
                        filled: true,
                        fillColor: AppColors.background,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(20),
                          borderSide: BorderSide.none,
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton.filled(
                    onPressed: _sending ? null : _send,
                    icon: const Icon(Icons.send),
                    style: IconButton.styleFrom(backgroundColor: AppColors.primary),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 单条消息气泡。
class _Bubble extends StatelessWidget {
  const _Bubble({required this.message, required this.isMine});

  final ChatMessage message;
  final bool isMine;

  @override
  Widget build(BuildContext context) {
    final isImage = message.contentType == 'image';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        crossAxisAlignment:
            isMine ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.only(
              left: isMine ? 0 : 8,
              right: isMine ? 8 : 0,
              bottom: 2,
            ),
            child: Text(
              formatChatTime(message.createdAt),
              style: const TextStyle(fontSize: 10, color: AppColors.textSecondary),
            ),
          ),
          Align(
            alignment: isMine ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 420),
              padding: EdgeInsets.symmetric(
                horizontal: isImage ? 4 : 14,
                vertical: isImage ? 4 : 10,
              ),
              decoration: BoxDecoration(
                color: isMine ? AppColors.primary : AppColors.surface,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(16),
                  topRight: const Radius.circular(16),
                  bottomLeft: Radius.circular(isMine ? 16 : 4),
                  bottomRight: Radius.circular(isMine ? 4 : 16),
                ),
              ),
              child: isImage
                  ? ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: CachedNetworkImage(
                        // 消息存相对 URL(/media/images/...),展示时拼 apiBaseUrl
                        imageUrl: message.content.startsWith('/')
                            ? '${AppConfig.apiBaseUrl}${message.content}'
                            : message.content,
                        width: 220,
                        fit: BoxFit.cover,
                        placeholder: (_, __) => Container(
                          width: 220,
                          height: 150,
                          color: AppColors.background,
                        ),
                        errorWidget: (_, __, ___) => const SizedBox(
                          width: 220,
                          height: 150,
                          child: Center(child: Icon(Icons.broken_image_outlined)),
                        ),
                      ),
                    )
                  : Text(
                      message.content,
                      style: TextStyle(
                        color: isMine ? Colors.white : AppColors.textPrimary,
                        height: 1.4,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}