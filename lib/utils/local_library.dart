import 'dart:convert';

import 'package:PiliPlus/models/local/local_fav_item.dart';
import 'package:PiliPlus/models/local/local_follow_item.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/debug_log.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:get/get.dart';
import 'package:hive_ce/hive.dart';

/// 本地关注 / 本地收藏的统一读写入口
///
/// 设计要点：
/// - 只读写独立的 `localFollow` / `localFav` 两个 box，与在线数据完全隔离；
/// - 内存中维护 `Map` 作为索引，UI 通过 [followCount] / [favCount] 响应式刷新；
/// - 登录态下这些数据仍然保留但不再展示（由调用方用 [isGuest] 判断）。
class LocalLibrary {
  LocalLibrary._();

  static bool _loaded = false;

  /// 等待本地关注 / 收藏及其删除记录的写入全部落盘
  static Future<void> flush() => GStorage.flush();

  static final Map<int, LocalFollowItem> _follows = {};
  static final Map<String, LocalFavItem> _favs = {};

  /// 待同步的本地删除记录：mid -> 删除时间（毫秒）
  ///
  /// 与同步基线无关，只要用户主动取关就会落盘，避免「基线里没有该条目」时
  /// 删除无法被同步识别（例如恢复备份 / 导入后立即取关），被云端旧记录重新加回。
  static final Map<int, int> _followDeletes = {};

  /// 待同步的本地收藏删除记录：item.key -> 删除时间（毫秒）
  static final Map<String, int> _favDeletes = {};

  /// 本地关注数量
  static final followCount = 0.obs;

  /// 本地收藏数量
  static final favCount = 0.obs;

  /// 当前是否为「未登录」状态，只有未登录才使用本地数据
  static bool get isGuest => !Accounts.main.isLogin;

  static Box<dynamic> get _followBox => GStorage.localFollow;
  static Box<dynamic> get _favBox => GStorage.localFav;

  static List<String> _followItems() => [
    for (final e in _follows.entries) '${e.key}(add=${e.value.addTime})',
  ];

  static List<String> _favItems() => [
    for (final e in _favs.entries) '${e.key}(add=${e.value.addTime})',
  ];

  static List<String> _followDeleteItems() => [
    for (final e in _followDeletes.entries) '${e.key}(del=${e.value})',
  ];

  static List<String> _favDeleteItems() => [
    for (final e in _favDeletes.entries) '${e.key}(del=${e.value})',
  ];

  static void _logState(String tag, String message) {
    if (!DebugLog.enabled) return;
    DebugLog.log('LocalLibrary', '$tag $message');
    DebugLog.logItems('LocalLibrary', '$tag follows', _followItems());
    DebugLog.logItems('LocalLibrary', '$tag followDeletes', _followDeleteItems());
    DebugLog.logItems('LocalLibrary', '$tag favs', _favItems());
    DebugLog.logItems('LocalLibrary', '$tag favDeletes', _favDeleteItems());
  }

  /// 预加载（应用启动时调用，保证计数正确）
  static void ensureLoaded() => _ensureLoaded();

  static void _ensureLoaded() {
    if (_loaded) return;
    _loaded = true;
    final followBoxRaw = _followBox.toMap();
    final favBoxRaw = _favBox.toMap();
    final rawFollowDeletes = GStorage.localCache.get(
      LocalCacheKey.localFollowDeletes,
    );
    final rawFavDeletes = GStorage.localCache.get(
      LocalCacheKey.localFavDeletes,
    );
    DebugLog.log(
      'LocalLibrary',
      'load START guest=$isGuest followBoxKeys=${followBoxRaw.keys.toList()} '
          'followBoxAddTimes=${[
            for (final e in followBoxRaw.entries)
              '${e.key}(add=${(e.value is Map ? e.value['addTime'] : null)})',
          ]} favBoxKeys=${favBoxRaw.keys.toList()} '
          'rawFollowDeletes=$rawFollowDeletes rawFavDeletes=$rawFavDeletes',
    );
    for (final entry in followBoxRaw.entries) {
      final item = LocalFollowItem.fromMap(entry.key, entry.value);
      if (item.mid > 0) _follows[item.mid] = item;
    }
    for (final entry in favBoxRaw.entries) {
      final item = LocalFavItem.fromMap(entry.key, entry.value);
      if (item.oid > 0) _favs[item.key] = item;
    }
    for (final entry in _decodeDeletes(rawFollowDeletes).entries) {
      final mid = int.tryParse(entry.key);
      if (mid != null && mid > 0) _followDeletes[mid] = entry.value;
    }
    _favDeletes.addAll(_decodeDeletes(rawFavDeletes));
    _logState('load BEFORE_RECONCILE', 'follows=${_follows.length} favs=${_favs.length}');
    _reconcileDeletes();
    _logState('load DONE', 'follows=${_follows.length} favs=${_favs.length}');
    followCount.value = _follows.length;
    favCount.value = _favs.length;
  }

  /// 上次退出时写盘可能被截断：以待同步删除记录为准修复本地数据
  ///
  /// - 删除记录晚于条目关注 / 收藏时间：说明删除已发生但条目写盘丢失，补删；
  /// - 条目时间更晚：说明之后重新关注 / 收藏过，删除记录作废。
  static void _reconcileDeletes() {
    if (_followDeletes.isNotEmpty) {
      var changedDeletes = false;
      for (final entry in _followDeletes.entries.toList()) {
        final item = _follows[entry.key];
        if (item == null) {
          DebugLog.log(
            'LocalLibrary',
            'reconcile follow mid=${entry.key} del=${entry.value} '
                'local=null -> keep delete record',
          );
          continue;
        }
        if (entry.value >= item.addTime) {
          DebugLog.log(
            'LocalLibrary',
            'reconcile follow mid=${entry.key} del=${entry.value} '
                'addTime=${item.addTime} -> REMOVE_LOCAL',
          );
          _follows.remove(entry.key);
          _followBox.delete(entry.key);
        } else {
          DebugLog.log(
            'LocalLibrary',
            'reconcile follow mid=${entry.key} del=${entry.value} '
                'addTime=${item.addTime} -> DROP_STALE_DELETE',
          );
          _followDeletes.remove(entry.key);
          changedDeletes = true;
        }
      }
      if (changedDeletes) _saveFollowDeletes();
    }
    if (_favDeletes.isNotEmpty) {
      var changedDeletes = false;
      for (final entry in _favDeletes.entries.toList()) {
        final item = _favs[entry.key];
        if (item == null) {
          DebugLog.log(
            'LocalLibrary',
            'reconcile fav key=${entry.key} del=${entry.value} '
                'local=null -> keep delete record',
          );
          continue;
        }
        if (entry.value >= item.addTime) {
          DebugLog.log(
            'LocalLibrary',
            'reconcile fav key=${entry.key} del=${entry.value} '
                'addTime=${item.addTime} -> REMOVE_LOCAL',
          );
          _favs.remove(entry.key);
          _favBox.delete(entry.key);
        } else {
          DebugLog.log(
            'LocalLibrary',
            'reconcile fav key=${entry.key} del=${entry.value} '
                'addTime=${item.addTime} -> DROP_STALE_DELETE',
          );
          _favDeletes.remove(entry.key);
          changedDeletes = true;
        }
      }
      if (changedDeletes) _saveFavDeletes();
    }
  }

  static Map<String, int> _decodeDeletes(Object? raw) {
    if (raw is! String || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final result = <String, int>{};
      for (final entry in decoded.entries) {
        final at = (entry.value as num?)?.toInt();
        if (at != null && at > 0) result['${entry.key}'] = at;
      }
      return result;
    } catch (_) {
      return const {};
    }
  }

  static void _saveFollowDeletes() {
    final raw = jsonEncode({
      for (final e in _followDeletes.entries) '${e.key}': e.value,
    });
    DebugLog.log('LocalLibrary', 'saveFollowDeletes -> $raw');
    GStorage.localCache
        .put(LocalCacheKey.localFollowDeletes, raw)
        .then(
          (_) => DebugLog.log('LocalLibrary', 'saveFollowDeletes FLUSHED'),
          onError: (Object e) =>
              DebugLog.error('LocalLibrary', 'saveFollowDeletes failed', e),
        );
  }

  static void _saveFavDeletes() {
    final raw = jsonEncode({
      for (final e in _favDeletes.entries) e.key: e.value,
    });
    DebugLog.log('LocalLibrary', 'saveFavDeletes -> $raw');
    GStorage.localCache
        .put(LocalCacheKey.localFavDeletes, raw)
        .then(
          (_) => DebugLog.log('LocalLibrary', 'saveFavDeletes FLUSHED'),
          onError: (Object e) =>
              DebugLog.error('LocalLibrary', 'saveFavDeletes failed', e),
        );
  }

  // ---------------- 本地关注 ----------------

  /// 全部本地关注（按关注时间倒序）
  static List<LocalFollowItem> get follows {
    _ensureLoaded();
    final list = _follows.values.toList()
      ..sort((a, b) => b.addTime.compareTo(a.addTime));
    return list;
  }

  static LocalFollowItem? followItemOf(int? mid) {
    if (mid == null) return null;
    _ensureLoaded();
    return _follows[mid];
  }

  static bool isFollowing(int? mid) => followItemOf(mid) != null;

  /// 新增或更新本地关注，返回是否为新增
  static bool follow(LocalFollowItem item) {
    _ensureLoaded();
    final exists = _follows.containsKey(item.mid);
    _follows[item.mid] = item;
    final clearedDelete = _followDeletes.remove(item.mid) != null;
    DebugLog.log(
      'LocalLibrary',
      'follow mid=${item.mid} name=${item.name} addTime=${item.addTime} '
          'existed=$exists clearedDelete=$clearedDelete',
    );
    _followBox.put(item.mid, item.toMap()).then(
      (_) => DebugLog.log(
        'LocalLibrary',
        'followBox.put(${item.mid}) FLUSHED contains=${_followBox.containsKey(item.mid)}',
      ),
      onError: (Object e) =>
          DebugLog.error('LocalLibrary', 'followBox.put(${item.mid}) failed', e),
    );
    if (clearedDelete) {
      _saveFollowDeletes();
    }
    followCount.value = _follows.length;
    _logState('after follow(${item.mid})', 'follows=${_follows.length}');
    return !exists;
  }

  /// 取消本地关注
  ///
  /// [recordDeletion] 为 true 时记录待同步删除（用户主动取关）；
  /// 同步写回远端删除时应传 false，避免把远端墓碑当成新的本地删除再上传。
  static bool unfollow(int mid, {bool recordDeletion = true}) {
    _ensureLoaded();
    final had = _follows.containsKey(mid);
    if (!had) {
      DebugLog.log(
        'LocalLibrary',
        'unfollow mid=$mid recordDeletion=$recordDeletion SKIP: '
            'not in memory follows=${_followItems()}',
      );
      return false;
    }
    _follows.remove(mid);
    // 先记录待同步删除再删条目：即使进程在两次写盘之间被终止，
    // 启动时也能依据删除记录补删本地条目
    if (recordDeletion) {
      _followDeletes[mid] = DateTime.now().millisecondsSinceEpoch;
      _saveFollowDeletes();
    }
    DebugLog.log(
      'LocalLibrary',
      'unfollow mid=$mid recordDeletion=$recordDeletion deleteTs=${_followDeletes[mid]} '
          'boxContainsBeforeDelete=${_followBox.containsKey(mid)}',
    );
    _followBox.delete(mid).then(
      (_) => DebugLog.log(
        'LocalLibrary',
        'followBox.delete($mid) FLUSHED contains=${_followBox.containsKey(mid)}',
      ),
      onError: (Object e) =>
          DebugLog.error('LocalLibrary', 'followBox.delete($mid) failed', e),
    );
    followCount.value = _follows.length;
    _logState('after unfollow($mid)', 'follows=${_follows.length}');
    return true;
  }

  static void clearFollows() {
    _ensureLoaded();
    DebugLog.log(
      'LocalLibrary',
      'clearFollows before follows=${_followItems()}',
    );
    if (_follows.isNotEmpty) {
      final now = DateTime.now().millisecondsSinceEpoch;
      for (final mid in _follows.keys) {
        _followDeletes[mid] = now;
      }
      _saveFollowDeletes();
    }
    _follows.clear();
    _followBox.clear();
    followCount.value = 0;
    _logState('after clearFollows', 'follows=0');
  }

  // ---------------- 本地收藏 ----------------

  /// 全部本地收藏（按收藏时间倒序）
  static List<LocalFavItem> get favs {
    _ensureLoaded();
    final list = _favs.values.toList()
      ..sort((a, b) => b.addTime.compareTo(a.addTime));
    return list;
  }

  static List<LocalFavItem> favsOf(LocalFavType type) =>
      favs.where((e) => e.type == type).toList();

  /// 各类型的收藏数量
  static Map<LocalFavType, int> get favTypeCount {
    _ensureLoaded();
    final map = <LocalFavType, int>{};
    for (final item in _favs.values) {
      map[item.type] = (map[item.type] ?? 0) + 1;
    }
    return map;
  }

  static bool isFaved(LocalFavType type, int? oid) {
    if (oid == null || oid == 0) return false;
    _ensureLoaded();
    return _favs.containsKey('${type.name}:$oid');
  }

  /// 新增本地收藏，返回是否为新增
  static bool addFav(LocalFavItem item) {
    _ensureLoaded();
    final exists = _favs.containsKey(item.key);
    _favs[item.key] = item;
    final clearedDelete = _favDeletes.remove(item.key) != null;
    DebugLog.log(
      'LocalLibrary',
      'addFav key=${item.key} addTime=${item.addTime} existed=$exists '
          'clearedDelete=$clearedDelete',
    );
    _favBox.put(item.key, item.toMap()).then(
      (_) => DebugLog.log(
        'LocalLibrary',
        'favBox.put(${item.key}) FLUSHED contains=${_favBox.containsKey(item.key)}',
      ),
      onError: (Object e) =>
          DebugLog.error('LocalLibrary', 'favBox.put(${item.key}) failed', e),
    );
    if (clearedDelete) {
      _saveFavDeletes();
    }
    favCount.value = _favs.length;
    _logState('after addFav(${item.key})', 'favs=${_favs.length}');
    return !exists;
  }

  /// 移除本地收藏，[recordDeletion] 同 [unfollow]
  static bool removeFav(
    LocalFavType type,
    int oid, {
    bool recordDeletion = true,
  }) {
    _ensureLoaded();
    final key = '${type.name}:$oid';
    if (!_favs.containsKey(key)) {
      DebugLog.log(
        'LocalLibrary',
        'removeFav key=$key recordDeletion=$recordDeletion SKIP: '
            'not in memory favs=${_favItems()}',
      );
      return false;
    }
    _favs.remove(key);
    if (recordDeletion) {
      _favDeletes[key] = DateTime.now().millisecondsSinceEpoch;
      _saveFavDeletes();
    }
    DebugLog.log(
      'LocalLibrary',
      'removeFav key=$key recordDeletion=$recordDeletion '
          'deleteTs=${_favDeletes[key]} boxContainsBeforeDelete=${_favBox.containsKey(key)}',
    );
    _favBox.delete(key).then(
      (_) => DebugLog.log(
        'LocalLibrary',
        'favBox.delete($key) FLUSHED contains=${_favBox.containsKey(key)}',
      ),
      onError: (Object e) =>
          DebugLog.error('LocalLibrary', 'favBox.delete($key) failed', e),
    );
    favCount.value = _favs.length;
    _logState('after removeFav($key)', 'favs=${_favs.length}');
    return true;
  }

  static void removeFavItem(LocalFavItem item) =>
      removeFav(item.type, item.oid);

  static void clearFavs([LocalFavType? type]) {
    _ensureLoaded();
    DebugLog.log(
      'LocalLibrary',
      'clearFavs type=$type before favs=${_favItems()}',
    );
    final now = DateTime.now().millisecondsSinceEpoch;
    if (type == null) {
      for (final key in _favs.keys) {
        _favDeletes[key] = now;
      }
      _saveFavDeletes();
      _favs.clear();
      _favBox.clear();
    } else {
      final prefix = '${type.name}:';
      final boxKeys = _favBox.keys
          .where((k) => '$k'.startsWith(prefix))
          .toList();
      _favs.removeWhere((key, v) {
        if (v.type != type) return false;
        _favDeletes[key] = now;
        return true;
      });
      _saveFavDeletes();
      for (final key in boxKeys) {
        _favBox.delete(key);
      }
    }
    favCount.value = _favs.length;
    _logState('after clearFavs($type)', 'favs=${_favs.length}');
  }

  // ---------------- 待同步删除记录 ----------------

  /// 待同步的本地关注删除记录（mid -> 删除时间）
  static Map<int, int> get pendingFollowDeletes {
    _ensureLoaded();
    return Map<int, int>.unmodifiable(_followDeletes);
  }

  /// 待同步的本地收藏删除记录（item.key -> 删除时间）
  static Map<String, int> get pendingFavDeletes {
    _ensureLoaded();
    return Map<String, int>.unmodifiable(_favDeletes);
  }

  /// 同步成功写入远端后记录删除确认结果
  ///
  /// [follows] / [favs]：同步结果仍为墓碑的删除记录，保留不清理，作为本地
  /// 对账依据（即使条目写盘丢失，重启时 [_reconcileDeletes] 仍能补删；
  /// 重复同步生成时间戳相同的墓碑不会重复上传）。
  /// [revivedFollows] / [revivedFavs]：云端存在更新的「未删除」记录并已写回
  /// 本地的条目，删除记录作废并清除。
  static void ackPendingDeletes({
    Map<int, int>? follows,
    Map<String, int>? favs,
    Set<int>? revivedFollows,
    Set<String>? revivedFavs,
  }) {
    _ensureLoaded();
    DebugLog.log(
      'LocalLibrary',
      'ackPendingDeletes follows=$follows favs=$favs '
          'revivedFollows=$revivedFollows revivedFavs=$revivedFavs '
          'memoryFollows=${_followItems()} memoryFavs=${_favItems()}',
    );
    for (final entry in (follows ?? const <int, int>{}).entries) {
      final inMemory = _follows.containsKey(entry.key);
      final inBox = _followBox.containsKey(entry.key);
      if (inMemory || inBox) {
        DebugLog.log(
          'LocalLibrary',
          'ackPendingDeletes follow mid=${entry.key} STILL_LOCAL '
              'inMemory=$inMemory inBox=$inBox -> remove local & keep record',
        );
        if (inMemory) {
          _follows.remove(entry.key);
          followCount.value = _follows.length;
        }
        if (inBox) {
          _followBox.delete(entry.key);
        }
      }
    }
    for (final entry in (favs ?? const <String, int>{}).entries) {
      final inMemory = _favs.containsKey(entry.key);
      final inBox = _favBox.containsKey(entry.key);
      if (inMemory || inBox) {
        DebugLog.log(
          'LocalLibrary',
          'ackPendingDeletes fav key=${entry.key} STILL_LOCAL '
              'inMemory=$inMemory inBox=$inBox -> remove local & keep record',
        );
        if (inMemory) {
          _favs.remove(entry.key);
          favCount.value = _favs.length;
        }
        if (inBox) {
          _favBox.delete(entry.key);
        }
      }
    }
    var changedFollowDeletes = false;
    for (final mid in revivedFollows ?? const <int>{}) {
      if (_followDeletes.remove(mid) != null) {
        DebugLog.log(
          'LocalLibrary',
          'ackPendingDeletes follow mid=$mid REVIVED by remote -> drop delete record',
        );
        changedFollowDeletes = true;
      }
    }
    if (changedFollowDeletes) _saveFollowDeletes();
    var changedFavDeletes = false;
    for (final key in revivedFavs ?? const <String>{}) {
      if (_favDeletes.remove(key) != null) {
        DebugLog.log(
          'LocalLibrary',
          'ackPendingDeletes fav key=$key REVIVED by remote -> drop delete record',
        );
        changedFavDeletes = true;
      }
    }
    if (changedFavDeletes) _saveFavDeletes();
    _logState('after ackPendingDeletes', 'follows=${_follows.length}');
  }

  // ---------------- 导入 / 导出 ----------------

  /// 导出结构：{ follows: [...], favs: [...] }
  static Map<String, dynamic> exportJson() {
    _ensureLoaded();
    return {
      'follows': [for (final e in follows) e.toMap()],
      'favs': [for (final e in favs) e.toMap()],
    };
  }

  /// 导入（合并式），同名项以导入数据为准
  ///
  /// 兼容只含其中一项的结构：缺失的那一项保持原样，不会被清空。
  static Future<void> importJson(Object? json) async {
    _ensureLoaded();
    if (json is! Map) return;
    final follows = json['follows'];
    final favs = json['favs'];
    DebugLog.log(
      'LocalLibrary',
      'importJson follows=${follows is List ? follows.length : follows} '
          'favs=${favs is List ? favs.length : favs}',
    );

    if (follows is List) {
      var changed = false;
      for (final e in follows) {
        final item = LocalFollowItem.fromMap(null, e);
        if (item.mid > 0) {
          _follows[item.mid] = item;
          changed = _followDeletes.remove(item.mid) != null || changed;
          await _followBox.put(item.mid, item.toMap());
        }
      }
      if (changed) _saveFollowDeletes();
    }
    if (favs is List) {
      var changed = false;
      for (final e in favs) {
        final item = LocalFavItem.fromMap(null, e);
        if (item.oid > 0) {
          _favs[item.key] = item;
          changed = _favDeletes.remove(item.key) != null || changed;
          await _favBox.put(item.key, item.toMap());
        }
      }
      if (changed) _saveFavDeletes();
    }
    followCount.value = _follows.length;
    favCount.value = _favs.length;
    _logState('after importJson', 'follows=${_follows.length} favs=${_favs.length}');
  }
}
