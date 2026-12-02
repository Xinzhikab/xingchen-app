import 'package:flutter/foundation.dart';

/// 请求首页切换到底部某个 tab。
///
/// 为什么需要：退出房间时要把底部 tab 复位到「一起看」，但 tab 是
/// _HomeScreenState 的私有字段，RoomScreen 拿不到。
///
/// 为什么不直接 import home.dart：home.dart 已经 import room.dart
/// （要 push RoomScreen），room 再反向 import 就成了循环依赖。
/// 所以把这个通知器单独放一个文件，两边都能安全引用。
///
/// 用法：
///   · 发送方：homeTabRequest.value = 0;   （0 = 一起看）
///   · 接收方：addListener 后读 value，处理完复位成 -1
final ValueNotifier<int> homeTabRequest = ValueNotifier<int>(-1);

/// tab 索引常量，和 HomeScreen 里的顺序保持一致
class HomeTab {
  static const int watch = 0;   // 一起看
  static const int library = 1; // 片库
  static const int source = 2;  // 片源
  static const int profile = 3; // 我的
}

/// 首页「继续看」要续播的目标记录。
///
/// 为什么需要这个中转：
///   首页点「继续看」后要先进房间，而房间页是另一个 Widget，
///   它的 initState 拿不到首页的点击参数。用 ValueNotifier 传过去，
///   房间页 initState 里读一次就清空。
///
/// 红果/夸克这类远端源的续播必须走这条路：它们的 fileId 是
/// `hongguo:<vid>` / `remote:<path>`，服务端 files 里查不到，
/// 不能用普通的 selectFile。
final ValueNotifier<Map<String, dynamic>?> homeResumeTarget =
    ValueNotifier<Map<String, dynamic>?>(null);
