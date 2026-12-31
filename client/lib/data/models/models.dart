// 客户端领域模型(与服务端 api-spec 对齐)。

class User {
  const User({
    required this.id,
    required this.username,
    required this.nickname,
    this.avatarUrl,
    this.bio = '',
    this.followerCount = 0,
    this.followingCount = 0,
    this.isFollowed = false,
    this.isBlocked = false,
    this.blockedByMe = false,
    this.blockedMe = false,
    this.status = 'active',
    this.teenMode = false,
  });

  final String id;
  final String username;
  final String nickname;
  final String? avatarUrl;
  final String bio;
  final int followerCount;
  final int followingCount;
  final bool isFollowed;

  /// 与查看者存在拉黑关系(任一方向);为 true 时隐藏对方内容并禁止私信。
  final bool isBlocked;

  /// 阶段 7c:方向细分——我拉黑了对方。
  final bool blockedByMe;

  /// 阶段 7c:方向细分——对方拉黑了我。
  final bool blockedMe;

  /// 阶段 7d:账号状态(active | banned | deleted)。
  final String status;

  /// 阶段 7f:青少年模式是否开启。
  final bool teenMode;

  factory User.fromJson(Map<String, dynamic> json) => User(
        id: json['id'] as String,
        username: json['username'] as String? ?? '',
        nickname: json['nickname'] as String? ?? '',
        avatarUrl: json['avatarUrl'] as String?,
        bio: json['bio'] as String? ?? '',
        followerCount: (json['followerCount'] as num?)?.toInt() ?? 0,
        followingCount: (json['followingCount'] as num?)?.toInt() ?? 0,
        isFollowed: json['isFollowed'] as bool? ?? false,
        isBlocked: json['isBlocked'] as bool? ?? false,
        blockedByMe: json['blockedByMe'] as bool? ?? false,
        blockedMe: json['blockedMe'] as bool? ?? false,
        status: json['status'] as String? ?? 'active',
        teenMode: json['teenMode'] as bool? ?? false,
      );
}

class VideoAsset {
  const VideoAsset({
    required this.variant,
    required this.playlistUrl,
    this.width = 0,
    this.height = 0,
    this.bitrateKbps = 0,
  });

  final String variant;
  final String playlistUrl;
  final int width;
  final int height;
  final int bitrateKbps;

  factory VideoAsset.fromJson(Map<String, dynamic> json) => VideoAsset(
        variant: json['variant'] as String? ?? '',
        playlistUrl: json['playlistUrl'] as String? ?? '',
        width: (json['width'] as num?)?.toInt() ?? 0,
        height: (json['height'] as num?)?.toInt() ?? 0,
        bitrateKbps: (json['bitrateKbps'] as num?)?.toInt() ?? 0,
      );
}

class VideoItem {
  const VideoItem({
    required this.id,
    required this.author,
    this.description = '',
    this.status = 'published',
    this.durationMs = 0,
    this.coverUrl,
    this.likeCount = 0,
    this.commentCount = 0,
    this.favoriteCount = 0,
    this.shareCount = 0,
    required this.createdAt,
    this.assets = const [],
    this.isLiked = false,
    this.isFavorited = false,
  });

  final String id;
  final User author;
  final String description;
  final String status;
  final int durationMs;
  final String? coverUrl;
  final int likeCount;
  final int commentCount;
  final int favoriteCount;
  final int shareCount;
  final int createdAt;
  final List<VideoAsset> assets;
  final bool isLiked;
  final bool isFavorited;

  /// 首选播放资产:优先 720p,无则取第一档(阶段 8c 多码率)。
  VideoAsset get preferredAsset => assets.isEmpty
      ? const VideoAsset(variant: '', playlistUrl: '')
      : assets.firstWhere(
          (a) => a.variant == '720p',
          orElse: () => assets.first,
        );

  VideoItem copyWith({
    bool? isLiked,
    bool? isFavorited,
    int? likeCount,
    int? favoriteCount,
    int? shareCount,
  }) =>
      VideoItem(
        id: id,
        author: author,
        description: description,
        status: status,
        durationMs: durationMs,
        coverUrl: coverUrl,
        likeCount: likeCount ?? this.likeCount,
        commentCount: commentCount,
        favoriteCount: favoriteCount ?? this.favoriteCount,
        shareCount: shareCount ?? this.shareCount,
        createdAt: createdAt,
        assets: assets,
        isLiked: isLiked ?? this.isLiked,
        isFavorited: isFavorited ?? this.isFavorited,
      );

  factory VideoItem.fromJson(Map<String, dynamic> json) => VideoItem(
        id: json['id'] as String,
        author: User.fromJson(json['author'] as Map<String, dynamic>),
        description: json['description'] as String? ?? '',
        status: json['status'] as String? ?? 'published',
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        coverUrl: json['coverUrl'] as String?,
        likeCount: (json['likeCount'] as num?)?.toInt() ?? 0,
        commentCount: (json['commentCount'] as num?)?.toInt() ?? 0,
        favoriteCount: (json['favoriteCount'] as num?)?.toInt() ?? 0,
        shareCount: (json['shareCount'] as num?)?.toInt() ?? 0,
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        assets: (json['assets'] as List<dynamic>? ?? [])
            .map((e) => VideoAsset.fromJson(e as Map<String, dynamic>))
            .toList(),
        isLiked: json['isLiked'] as bool? ?? false,
        isFavorited: json['isFavorited'] as bool? ?? false,
      );
}

class FeedPage {
  const FeedPage({required this.items, this.nextCursor});

  final List<VideoItem> items;
  final String? nextCursor;

  factory FeedPage.fromJson(Map<String, dynamic> json) => FeedPage(
        items: (json['items'] as List<dynamic>? ?? [])
            .map((e) => VideoItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        nextCursor: json['nextCursor'] as String?,
      );
}

/// 通用游标分页结果(评论、通知等非视频流)。
class PageResult<T> {
  const PageResult({required this.items, this.nextCursor});

  final List<T> items;
  final String? nextCursor;

  static PageResult<T> fromJson<T>(
    Map<String, dynamic> json,
    T Function(Map<String, dynamic>) itemParser,
  ) =>
      PageResult<T>(
        items: (json['items'] as List<dynamic>? ?? [])
            .map((e) => itemParser(e as Map<String, dynamic>))
            .toList(),
        nextCursor: json['nextCursor'] as String?,
      );
}

class TokenPair {
  const TokenPair({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresIn,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;

  factory TokenPair.fromJson(Map<String, dynamic> json) => TokenPair(
        accessToken: json['accessToken'] as String,
        refreshToken: json['refreshToken'] as String,
        expiresIn: (json['expiresIn'] as num?)?.toInt() ?? 900,
      );
}

// ---------- 评论(阶段 3) ----------

class CommentItem {
  const CommentItem({
    required this.id,
    required this.videoId,
    required this.author,
    this.parentId,
    required this.content,
    this.likeCount = 0,
    this.replyCount = 0,
    required this.createdAt,
  });

  final String id;
  final String videoId;
  final User author;
  final String? parentId;
  final String content;
  final int likeCount;
  final int replyCount;
  final int createdAt;

  factory CommentItem.fromJson(Map<String, dynamic> json) => CommentItem(
        id: json['id'].toString(),
        videoId: json['videoId'].toString(),
        author: User.fromJson(json['author'] as Map<String, dynamic>),
        parentId: json['parentId']?.toString(),
        content: json['content'] as String? ?? '',
        likeCount: (json['likeCount'] as num?)?.toInt() ?? 0,
        replyCount: (json['replyCount'] as num?)?.toInt() ?? 0,
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      );
}

// ---------- 私信(阶段 5) ----------

class Conversation {
  const Conversation({
    required this.id,
    required this.type,
    this.peer,
    this.lastMessage,
    this.unreadCount = 0,
    this.updatedAt = 0,
  });

  final String id;
  final String type;
  final User? peer;
  final String? lastMessage;
  final int unreadCount;
  final int updatedAt;

  factory Conversation.fromJson(Map<String, dynamic> json) => Conversation(
        id: json['id'].toString(),
        type: json['type'] as String? ?? 'direct',
        peer: json['peer'] == null
            ? null
            : User.fromJson(json['peer'] as Map<String, dynamic>),
        lastMessage: json['lastMessage'] as String?,
        unreadCount: (json['unreadCount'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
      );
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.conversationId,
    required this.senderId,
    required this.contentType,
    required this.content,
    required this.createdAt,
  });

  final String id;
  final String conversationId;
  final String senderId;
  final String contentType;
  final String content;
  final int createdAt;

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'].toString(),
        conversationId: json['conversationId'].toString(),
        senderId: json['senderId'].toString(),
        contentType: json['contentType'] as String? ?? 'text',
        content: json['content'] as String? ?? '',
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      );
}

// ---------- 搜索与话题(阶段 4) ----------

class HashtagItem {
  const HashtagItem({required this.tag, required this.videoCount});

  final String tag;
  final int videoCount;

  factory HashtagItem.fromJson(Map<String, dynamic> json) => HashtagItem(
        tag: json['tag'] as String? ?? '',
        videoCount: (json['videoCount'] as num?)?.toInt() ?? 0,
      );
}

class SearchSuggest {
  const SearchSuggest({required this.type, required this.text});

  final String type; // hashtag | user
  final String text;

  factory SearchSuggest.fromJson(Map<String, dynamic> json) => SearchSuggest(
        type: json['type'] as String? ?? '',
        text: json['text'] as String? ?? '',
      );
}

// ---------- 直播(阶段 6,开发模式) ----------

class LiveRoom {
  const LiveRoom({
    required this.id,
    required this.anchor,
    required this.title,
    required this.status,
    required this.viewerCount,
    required this.likeCount,
    this.streamKey,
    this.rtmpUrl,
    this.playUrl,
    this.replayUrl,
    this.streaming = false,
    required this.startedAt,
    this.endedAt,
  });

  final String id;
  final User anchor;
  final String title;
  final String status; // living | ended
  final int viewerCount;
  final int likeCount;
  final String? streamKey;
  final String? rtmpUrl;
  final String? playUrl;

  /// 回放地址(阶段 8d):下播后服务端录制上传 S3 生成,形如 /media/replays/{id}.mp4。
  final String? replayUrl;

  /// SRS 是否检测到该流正在推流(阶段 9;false 时客户端显示「未推流」占位)。
  final bool streaming;
  final int startedAt;
  final int? endedAt;

  factory LiveRoom.fromJson(Map<String, dynamic> json) => LiveRoom(
        id: json['id'].toString(),
        anchor: User.fromJson(json['anchor'] as Map<String, dynamic>),
        title: json['title'] as String? ?? '',
        status: json['status'] as String? ?? 'living',
        viewerCount: (json['viewerCount'] as num?)?.toInt() ?? 0,
        likeCount: (json['likeCount'] as num?)?.toInt() ?? 0,
        streamKey: json['streamKey'] as String?,
        rtmpUrl: json['rtmpUrl'] as String?,
        playUrl: json['playUrl'] as String?,
        replayUrl: json['replayUrl'] as String?,
        streaming: json['streaming'] as bool? ?? false,
        startedAt: (json['startedAt'] as num?)?.toInt() ?? 0,
        endedAt: (json['endedAt'] as num?)?.toInt(),
      );
}

/// 直播弹幕(阶段 6b):WS 实时广播,服务端仅保留内存历史(最近 50 条)。
/// 礼物消息(阶段 6c)复用本结构:giftName 非空即礼物弹幕。
class LiveChatMessage {
  const LiveChatMessage({
    required this.id,
    required this.userId,
    required this.username,
    required this.nickname,
    required this.content,
    required this.createdAt,
    this.giftName,
    this.giftIcon,
    this.giftCount = 1,
  });

  final String id;
  final String userId;
  final String username;
  final String nickname;
  final String content;
  final int createdAt;

  /// 礼物弹幕字段(giftName 非空时客户端按礼物样式渲染)。
  final String? giftName;
  final String? giftIcon;
  final int giftCount;

  bool get isGift => giftName != null;

  factory LiveChatMessage.fromJson(Map<String, dynamic> json) => LiveChatMessage(
        id: json['id'].toString(),
        userId: json['userId']?.toString() ?? '',
        username: json['username'] as String? ?? '',
        nickname: json['nickname'] as String? ?? json['username'] as String? ?? '',
        content: json['content'] as String? ?? '',
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
        giftName: json['giftName'] as String?,
        giftIcon: json['giftIcon'] as String?,
        giftCount: (json['giftCount'] as num?)?.toInt() ?? 1,
      );
}

// ---------- 礼物与钱包(阶段 6c) ----------

/// 礼物目录项。
class Gift {
  const Gift({
    required this.id,
    required this.name,
    required this.icon,
    required this.coinPrice,
  });

  final String id;
  final String name;
  final String icon; // emoji
  final int coinPrice;

  factory Gift.fromJson(Map<String, dynamic> json) => Gift(
        id: json['id'].toString(),
        name: json['name'] as String? ?? '',
        icon: json['icon'] as String? ?? '🎁',
        coinPrice: (json['coinPrice'] as num?)?.toInt() ?? 0,
      );
}

/// 发送礼物响应:礼物弹幕 + 发送方新余额。
class SendGiftResult {
  const SendGiftResult({required this.message, required this.balance});

  final LiveChatMessage message;
  final int balance;
}

// ---------- 通知(阶段 7) ----------

class NotificationItem {
  const NotificationItem({
    required this.id,
    required this.type,
    required this.actor,
    this.targetType,
    this.targetId,
    this.videoId,
    this.content,
    required this.read,
    required this.createdAt,
  });

  final String id;
  final String type; // like | comment | follow | system
  final User actor;
  final String? targetType;
  final String? targetId;
  final String? videoId;
  final String? content;
  final bool read;
  final int createdAt;

  factory NotificationItem.fromJson(Map<String, dynamic> json) =>
      NotificationItem(
        id: json['id'].toString(),
        type: json['type'] as String? ?? 'system',
        actor: User.fromJson(json['actor'] as Map<String, dynamic>),
        targetType: json['targetType'] as String?,
        targetId: json['targetId']?.toString(),
        videoId: json['videoId']?.toString(),
        content: json['content'] as String?,
        read: json['read'] as bool? ?? false,
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      );
}
