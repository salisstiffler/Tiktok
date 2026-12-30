/// 直播播放器(阶段 9,按平台条件导出):
/// - Web:HtmlElementView + mpegts.js 播放 SRS HTTP-FLV(低延迟,index.html 已引入);
/// - 移动端/桌面:video_player 播放 HLS(m3u8,iOS/Android 原生支持)。
///
/// 两个实现对外 API 一致:LivePlayer(flvUrl, hlsUrl)。
library;

export 'live_player_mobile.dart'
    if (dart.library.js_interop) 'live_player_web.dart';