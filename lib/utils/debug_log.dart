import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart';

/// 详细调试日志
///
/// 默认关闭；只有打开「设置 - 关于 - 详细日志」后才会输出到终端（stdout / logcat），
/// 用于一次性排查本地关注 / 收藏的修改、写盘、WebDAV 同步与重启加载链路。
abstract final class DebugLog {
  static bool get enabled {
    try {
      return Pref.enableDebugLog;
    } catch (_) {
      return false;
    }
  }

  static String _time() {
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    final ms = now.millisecond.toString().padLeft(3, '0');
    return '${two(now.hour)}:${two(now.minute)}:${two(now.second)}.$ms';
  }

  static void log(String tag, Object? message) {
    if (!enabled) return;
    debugPrint('[${_time()}][$tag] $message');
  }

  static void error(
    String tag,
    Object? message, [
    Object? error,
    StackTrace? stackTrace,
  ]) {
    if (!enabled) return;
    final detail = error == null ? '' : ': $error';
    debugPrint('[${_time()}][$tag] ERROR $message$detail');
    if (stackTrace != null) {
      debugPrint('[${_time()}][$tag] $stackTrace');
    }
  }

  /// 输出可能较长的条目列表，按条数拆行，避免单行过长被终端 / logcat 截断
  static void logItems(String tag, String label, Iterable<String> items) {
    if (!enabled) return;
    final list = items.toList();
    if (list.isEmpty) {
      debugPrint('[${_time()}][$tag] $label: (empty)');
      return;
    }
    const chunkSize = 8;
    final totalChunks = (list.length + chunkSize - 1) ~/ chunkSize;
    for (var i = 0; i < list.length; i += chunkSize) {
      final end = i + chunkSize < list.length ? i + chunkSize : list.length;
      final suffix = totalChunks > 1 ? '#${i ~/ chunkSize + 1}' : '';
      debugPrint(
        '[${_time()}][$tag] $label$suffix: ${list.sublist(i, end).join(', ')}',
      );
    }
  }
}
