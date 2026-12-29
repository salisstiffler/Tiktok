/// 计数格式化:1234 -> 1.2K,2500000 -> 2.5M。
String formatCount(int n) {
  if (n >= 1000000) return '${(n / 1000000).toStringAsFixed(1)}M';
  if (n >= 1000) return '${(n / 1000).toStringAsFixed(1)}K';
  return '$n';
}

/// 相对时间(毫秒时间戳):刚刚 / n 分钟前 / n 小时前 / n 天前 / 日期。
/// epochMillis <= 0(无消息的新会话)返回空串,避免显示 1970-01-01。
String formatRelativeTime(int epochMillis) {
  if (epochMillis <= 0) return '';
  final delta = DateTime.now().millisecondsSinceEpoch - epochMillis;
  if (delta < 0) return _dateOf(epochMillis);
  final minutes = delta ~/ 60000;
  if (minutes < 1) return '刚刚';
  if (minutes < 60) return '$minutes 分钟前';
  final hours = minutes ~/ 60;
  if (hours < 24) return '$hours 小时前';
  final days = hours ~/ 24;
  if (days < 7) return '$days 天前';
  return _dateOf(epochMillis);
}

/// 聊天时间戳:今天显示 HH:mm,昨天显示"昨天",更早显示 MM-dd。
String formatChatTime(int epochMillis) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMillis);
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final that = DateTime(dt.year, dt.month, dt.day);
  final diff = today.difference(that).inDays;
  final hh = dt.hour.toString().padLeft(2, '0');
  final mm = dt.minute.toString().padLeft(2, '0');
  if (diff == 0) return '$hh:$mm';
  if (diff == 1) return '昨天 $hh:$mm';
  return '${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} $hh:$mm';
}

String _dateOf(int epochMillis) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMillis);
  return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
}