import 'package:PiliPlus/utils/debug_log.dart';
import 'package:hive_ce/hive.dart';

/// 写穿 Box：每次写操作后立即 flush 落盘
///
/// Hive 的写入默认是异步的：Future 完成前进程被终止可能丢失最后一次操作。
/// 这里给所有写操作接上 flush，并跟踪未完成的写入，供退出 / 切后台前
/// 通过 [flushPending] 统一等待，保证本地关注、收藏、稍后再看、设置项、
/// 黑名单等操作都能立即落盘。
class DurableBox<E> implements Box<E> {
  DurableBox(this._box);

  final Box<E> _box;

  static final Set<Future<dynamic>> _pending = {};

  static void _track(Future<dynamic> future) {
    _pending.add(future);
    future.then(
      (_) => _pending.remove(future),
      onError: (_) => _pending.remove(future),
    );
  }

  /// 等待所有写穿操作完成落盘
  static Future<void> flushPending() async {
    DebugLog.log('DurableBox', 'flushPending START pending=${_pending.length}');
    while (_pending.isNotEmpty) {
      try {
        await Future.wait(_pending.toList());
      } catch (_) {
        // 单次写入失败不阻塞退出流程，剩余任务继续等待
      }
    }
    DebugLog.log('DurableBox', 'flushPending DONE');
  }

  bool _flushRequested = false;
  Future<void>? _flushLoop;

  /// 排队一次 flush：同一时间只跑一个 flush 循环，写入期间到达的新写请求
  /// 会在循环下一轮再 flush 一次，保证每个写操作之后都落过盘
  Future<void> _requestFlush() {
    _flushRequested = true;
    final loop = _flushLoop;
    if (loop != null) return loop;
    late final Future<void> future;
    future = () async {
      try {
        while (_flushRequested) {
          _flushRequested = false;
          await _box.flush();
        }
      } finally {
        _flushLoop = null;
      }
    }();
    _flushLoop = future;
    return future;
  }

  Future<T> _durable<T>(Future<T> write, String op) {
    DebugLog.log('DurableBox', '${_box.name} $op START');
    final future = write.then(
      (value) async {
        await _requestFlush();
        DebugLog.log('DurableBox', '${_box.name} $op FLUSHED');
        return value;
      },
      onError: (Object e, StackTrace st) {
        DebugLog.error('DurableBox', '${_box.name} $op FAILED', e, st);
        Error.throwWithStackTrace(e, st);
      },
    );
    _track(future);
    return future;
  }

  @override
  String get name => _box.name;

  @override
  bool get isOpen => _box.isOpen;

  @override
  String? get path => _box.path;

  @override
  bool get lazy => _box.lazy;

  @override
  Iterable<dynamic> get keys => _box.keys;

  @override
  int get length => _box.length;

  @override
  bool get isEmpty => _box.isEmpty;

  @override
  bool get isNotEmpty => _box.isNotEmpty;

  @override
  Iterable<E> get values => _box.values;

  @override
  Iterable<E> valuesBetween({dynamic startKey, dynamic endKey}) =>
      _box.valuesBetween(startKey: startKey, endKey: endKey);

  @override
  E? get(dynamic key, {E? defaultValue}) =>
      _box.get(key, defaultValue: defaultValue);

  @override
  E? getAt(int index) => _box.getAt(index);

  @override
  Map<dynamic, E> toMap() => _box.toMap();

  @override
  dynamic keyAt(int index) => _box.keyAt(index);

  @override
  Stream<BoxEvent> watch({dynamic key}) => _box.watch(key: key);

  @override
  bool containsKey(dynamic key) => _box.containsKey(key);

  @override
  Future<void> put(dynamic key, E value) =>
      _durable(_box.put(key, value), 'put($key)');

  @override
  Future<void> putAt(int index, E value) =>
      _durable(_box.putAt(index, value), 'putAt($index)');

  @override
  Future<void> putAll(Map<dynamic, E> entries) =>
      _durable(_box.putAll(entries), 'putAll(${entries.keys.join(',')})');

  @override
  Future<int> add(E value) => _durable(_box.add(value), 'add');

  @override
  Future<Iterable<int>> addAll(Iterable<E> values) =>
      _durable(_box.addAll(values), 'addAll');

  @override
  Future<void> delete(dynamic key) =>
      _durable(_box.delete(key), 'delete($key)');

  @override
  Future<void> deleteAt(int index) =>
      _durable(_box.deleteAt(index), 'deleteAt($index)');

  @override
  Future<void> deleteAll(Iterable<dynamic> keys) =>
      _durable(_box.deleteAll(keys), 'deleteAll(${keys.join(',')})');

  @override
  Future<int> clear() => _durable(_box.clear(), 'clear');

  @override
  Future<void> flush() => _box.flush();

  @override
  Future<void> compact() => _box.compact();

  @override
  Future<void> close() async {
    await flushPending();
    await _box.close();
  }

  @override
  Future<void> deleteFromDisk() async {
    await flushPending();
    await _box.deleteFromDisk();
  }
}
