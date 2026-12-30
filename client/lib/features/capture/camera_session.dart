/// 相机会话选择器(阶段 8 分段拍)。
///
/// 移动端(dart.library.io)使用 camera 插件真实预览/录制;
/// Web 端 camera 插件支持仍属实验性,降级为文件选择分段流程(见 stub)。
library;

export 'camera_session_stub.dart'
    if (dart.library.io) 'camera_session_mobile.dart';