import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:PiliPlus/models/local/local_fav_item.dart';
import 'package:PiliPlus/models/local/local_follow_item.dart';
import 'package:PiliPlus/pages/webdav/feedback.dart';
import 'package:PiliPlus/pages/webdav/sync_status.dart';
import 'package:PiliPlus/pages/webdav/task_lock.dart';
import 'package:PiliPlus/pages/webdav/webdav.dart';
import 'package:PiliPlus/utils/debug_log.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/local_blacklist.dart';
import 'package:PiliPlus/utils/local_library.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/foundation.dart'
    show debugPrint, listEquals, mapEquals, setEquals;
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';

const _syncFileVersion = 1;

/// 墓碑保留时长：超过后不再参与合并，避免文件无限增长
const _tombstoneTtlMs = 180 * 24 * 60 * 60 * 1000;

/// 首页推荐分类在同步文件中的固定记录键（分类整体作为一条记录同步）
const _rcmdCatsKey = 'homeRcmdCats';

/// 直播分类在同步文件中的固定记录键
const _liveCatsKey = 'liveCats';

/// WebDAV 跨设备同步
///
/// 同步本地关注 / 本地收藏 / 本地黑名单到 `<WebDAV 地址>/PiliPlus/Sync_Piliplus.json`，
/// 全平台共用一份数据。按条目合并：修改时间较新者生效，删除以墓碑记录传播。
///
/// 任务在静态服务层执行，与页面生命周期无关，切换页面不会中断；
/// 自动同步、手动同步与备份共用 [WebDavTaskLock] 串行执行。
abstract final class WebDavAutoSync {
  /// 冷启动后延迟同步（非精确定时）
  static const _appStartDelay = Duration(minutes: 1);

  /// 连续修改合并为一次同步
  static const _debounce = Duration(seconds: 30);

  /// 两次同步之间的最小间隔
  static const _minInterval = Duration(minutes: 5);

  /// 同步写回本地后忽略自身引发的变更事件
  static const _ignoreWindow = Duration(seconds: 2);

  static Timer? _timer;
  static bool _running = false;
  static bool _paused = false;
  static bool _applying = false;
  static bool _pendingBeforePause = false;
  static bool _scheduleAfterResume = false;
  static DateTime? _lastSyncAt;
  static DateTime? _ignoreChangesBefore;
  static int? _restoreBasis;
  static final List<StreamSubscription<dynamic>> _subs = [];

  static void init() {
    if (_subs.isNotEmpty) return;
    for (final box in [GStorage.localFollow, GStorage.localFav]) {
      _subs.add(box.watch().listen((_) => schedule()));
    }
    // 黑名单 / 推荐分类 / 直播分类存在 localCache，其它键（WBI、弹幕过滤等）不属于同步内容
    _subs.add(
      GStorage.localCache.watch().listen((event) {
        final key = event.key;
        if (key == LocalCacheKey.blackMids ||
            key == LocalCacheKey.blackNames ||
            key == LocalCacheKey.rcmdCategories ||
            key == LocalCacheKey.liveCategories) {
          schedule();
        }
      }),
    );
    // 每次冷启动后同步一次
    _timer?.cancel();
    _timer = Timer(_appStartDelay, _run);
  }

  /// 自动同步只依赖「自动同步」开关与 WebDAV 地址，
  /// 不要求开启自动备份，避免备份关闭时同步整体失效
  static bool get _enabled => Pref.webdavAutoSync && WebDav().isConfigured;

  /// 恢复备份期间暂停，避免同步与恢复写回互相覆盖
  static void pause() {
    _pendingBeforePause = _timer != null || _scheduleAfterResume;
    _paused = true;
    _timer?.cancel();
    _timer = null;
  }

  static void resume() {
    _paused = false;
    final pending = _pendingBeforePause || _scheduleAfterResume;
    _pendingBeforePause = false;
    _scheduleAfterResume = false;
    if (pending) schedule(force: true);
  }

  /// 记录恢复备份的时间基准：恢复出的旧数据在冲突时不覆盖云端较新记录
  static void markRestored(int basisMillis) {
    _restoreBasis = basisMillis;
    _scheduleAfterResume = true;
  }

  static void schedule({bool force = false}) {
    if (_paused || _applying || !_enabled) {
      DebugLog.log(
        'Sync',
        'schedule SKIP paused=$_paused applying=$_applying enabled=$_enabled',
      );
      return;
    }
    final now = DateTime.now();
    final ignoreBefore = _ignoreChangesBefore;
    if (ignoreBefore != null && now.isBefore(ignoreBefore)) {
      DebugLog.log('Sync', 'schedule SKIP: in ignore window until $ignoreBefore');
      return;
    }

    var delay = _debounce;
    final last = _lastSyncAt;
    if (!force && last != null) {
      final earliest = last.add(_minInterval);
      if (earliest.isAfter(now.add(delay))) {
        delay = earliest.difference(now);
      }
    }
    DebugLog.log(
      'Sync',
      'schedule force=$force lastSyncAt=$last delay=${delay.inSeconds}s',
    );
    _timer?.cancel();
    _timer = Timer(delay, _run);
  }

  static Future<void> _run() async {
    _timer = null;
    if (_paused || !_enabled) {
      DebugLog.log('Sync', '_run SKIP paused=$_paused enabled=$_enabled');
      return;
    }
    if (_running) {
      // 上一次同步尚未结束，稍后重试，避免丢弃这次变更
      DebugLog.log('Sync', '_run BUSY: previous sync still running');
      _timer = Timer(_debounce, _run);
      return;
    }
    DebugLog.log('Sync', '_run START automatic');
    final result = await _sync(automatic: true);
    DebugLog.log(
      'Sync',
      '_run RESULT outcome=${result.outcome} message=${result.message}',
    );
    if (result.outcome == WebDavSyncOutcome.success) {
      SmartDialog.showToast('自动同步成功');
    } else if (result.outcome == WebDavSyncOutcome.failure) {
      showWebDavFailure('自动同步失败', result.message ?? '未知错误');
    }
  }

  /// 手动「立即同步」：不受自动同步开关、防抖与最小间隔限制
  static Future<WebDavSyncResult> syncNow() async {
    DebugLog.log(
      'Sync',
      'syncNow START paused=$_paused running=$_running configured=${WebDav().isConfigured}',
    );
    if (_paused) {
      DebugLog.log('Sync', 'syncNow SKIP: paused (restoring backup)');
      return const WebDavSyncResult.skipped('正在恢复备份，请稍后再试');
    }
    if (!WebDav().isConfigured) {
      DebugLog.log('Sync', 'syncNow SKIP: webdav not configured');
      return const WebDavSyncResult.failure('请先在「设置 - 备份还原」中配置 WebDAV 地址');
    }
    if (_running) {
      DebugLog.log('Sync', 'syncNow SKIP: sync already running');
      return const WebDavSyncResult.skipped('同步进行中，请稍候');
    }
    return _sync(automatic: false);
  }

  static Future<WebDavSyncResult> _sync({required bool automatic}) async {
    final task = WebDavTask(WebDavTaskKind.sync, automatic: automatic);
    WebDavTaskCenter.start(task);
    // 先占住「同步中」，排队等待锁期间也不会再起第二次同步
    _running = true;
    try {
      return await WebDavTaskLock.run(() {
        WebDavTaskCenter.begin(task);
        return _perform(automatic: automatic);
      });
    } finally {
      _running = false;
      WebDavTaskCenter.finish(task);
      DebugLog.log('Sync', '_sync finished automatic=$automatic');
    }
  }

  static Future<WebDavSyncResult> _perform({required bool automatic}) async {
    DebugLog.log(
      'Sync',
      '_perform START automatic=$automatic paused=$_paused enabled=$_enabled '
          'restoreBasis=$_restoreBasis ignoreBefore=$_ignoreChangesBefore',
    );
    try {
      // 排队期间可能进入恢复备份流程，拿到锁后再确认一次
      if (_paused || (automatic && !_enabled)) {
        DebugLog.log(
          'Sync',
          '_perform SKIP before start paused=$_paused enabled=$_enabled',
        );
        return const WebDavSyncResult.skipped();
      }
      final baseline = _SyncState.load();
      DebugLog.log(
        'Sync',
        'baseline local cache=${baseline == null ? 'null' : baseline.summary()}',
      );

      // 先拉取远端，再读取本机数据，避免下载期间的本机修改被旧快照覆盖
      final bytes = await WebDav().downloadIfExists(WebDav.syncFileName);
      if (_paused || (automatic && !_enabled)) {
        DebugLog.log(
          'Sync',
          '_perform SKIP after download paused=$_paused enabled=$_enabled',
        );
        return const WebDavSyncResult.skipped();
      }
      final remote = bytes == null ? null : _SyncState.decode(bytes);
      DebugLog.log(
        'Sync',
        'remote bytes=${bytes?.length ?? 0} '
            '${remote == null ? 'null (no remote file)' : remote.summary()}',
      );

      final now = DateTime.now().millisecondsSinceEpoch;
      final pendingFollowDeletes = LocalLibrary.pendingFollowDeletes;
      final pendingFavDeletes = LocalLibrary.pendingFavDeletes;
      DebugLog.log(
        'Sync',
        'now=$now pendingFollowDeletes=$pendingFollowDeletes '
            'pendingFavDeletes=$pendingFavDeletes',
      );
      final local = _SyncState.fromLocal(
        baseline,
        now: now,
        restoreBasis: _restoreBasis,
      );
      DebugLog.log('Sync', 'local state=${local.summary()}');
      final merged = _SyncState.merge(local, remote);
      DebugLog.log('Sync', 'merged before prune=${merged.summary()}');
      merged.prune(now - _tombstoneTtlMs);
      DebugLog.log('Sync', 'merged after prune=${merged.summary()}');

      if (_paused) {
        DebugLog.log('Sync', '_perform SKIP before apply: paused');
        return const WebDavSyncResult.skipped();
      }
      _applying = true;
      try {
        merged.applyToLocal();
      } finally {
        _applying = false;
        _ignoreChangesBefore = DateTime.now().add(_ignoreWindow);
      }
      DebugLog.log(
        'Sync',
        'applyToLocal DONE follows=${LocalLibrary.follows.map((e) => e.mid).toList()} '
            'favs=${LocalLibrary.favs.map((e) => e.key).toList()}',
      );

      await merged.save();
      DebugLog.log('Sync', 'save baseline to localCache DONE');
      _restoreBasis = null;

      if (remote == null || !merged.sameAs(remote)) {
        final uploadBytes = merged.encode();
        DebugLog.log(
          'Sync',
          'uploadBackup START bytes=${uploadBytes.length} remoteNull=${remote == null}',
        );
        await WebDav().uploadBackup(uploadBytes, WebDav.syncFileName);
        DebugLog.log('Sync', 'uploadBackup DONE');
      } else {
        DebugLog.log('Sync', 'uploadBackup SKIP: merged same as remote');
      }
      // 远端已写入墓碑后再确认删除记录，失败时下次同步仍可重试
      final confirmedFollowDeletes = <int, int>{};
      final revivedFollows = <int>{};
      for (final entry in pendingFollowDeletes.entries) {
        final record = merged.follows['${entry.key}'];
        if (record != null && !record.deleted) {
          revivedFollows.add(entry.key);
        } else {
          confirmedFollowDeletes[entry.key] = entry.value;
        }
      }
      final confirmedFavDeletes = <String, int>{};
      final revivedFavs = <String>{};
      for (final entry in pendingFavDeletes.entries) {
        final record = merged.favs[entry.key];
        if (record != null && !record.deleted) {
          revivedFavs.add(entry.key);
        } else {
          confirmedFavDeletes[entry.key] = entry.value;
        }
      }
      DebugLog.log(
        'Sync',
        'ack pending deletes: confirmedFollows=$confirmedFollowDeletes '
            'revivedFollows=$revivedFollows '
            'confirmedFavs=$confirmedFavDeletes revivedFavs=$revivedFavs',
      );
      LocalLibrary.ackPendingDeletes(
        follows: confirmedFollowDeletes,
        favs: confirmedFavDeletes,
        revivedFollows: revivedFollows,
        revivedFavs: revivedFavs,
      );
      DebugLog.log('Sync', 'ackPendingDeletes DONE');
      _lastSyncAt = DateTime.now();
      DebugLog.log('Sync', '_perform SUCCESS');
      return const WebDavSyncResult.success();
    } catch (e, st) {
      DebugLog.error(
        'Sync',
        '_perform FAILED automatic=$automatic',
        e,
        st,
      );
      debugPrint('[WebDavAutoSync] 同步失败: $e');
      return WebDavSyncResult.failure(describeWebDavError(e));
    }
  }
}

/// 一次同步的结果
enum WebDavSyncOutcome { success, skipped, failure }

class WebDavSyncResult {
  const WebDavSyncResult.success()
    : outcome = WebDavSyncOutcome.success,
      message = null;
  const WebDavSyncResult.skipped([this.message])
    : outcome = WebDavSyncOutcome.skipped;
  const WebDavSyncResult.failure(String message)
    : outcome = WebDavSyncOutcome.failure,
      message = message;

  final WebDavSyncOutcome outcome;

  /// 失败 / 跳过原因（成功时为 null）
  final String? message;
}

class _Record {
  const _Record({required this.updatedAt, this.deleted = false, this.data});

  /// 修改时间（毫秒时间戳）
  final int updatedAt;

  /// 墓碑：表示该条目已被删除
  final bool deleted;

  /// 关注 / 收藏的数据；黑名单没有数据
  final Map<String, dynamic>? data;

  bool sameAs(_Record other) =>
      updatedAt == other.updatedAt &&
      deleted == other.deleted &&
      mapEquals(data, other.data);

  Map<String, dynamic> toJson() => {
    'u': updatedAt,
    if (deleted) 'd': true else if (data != null) 'm': data,
  };

  static _Record? fromJson(Object? json) {
    if (json is! Map) return null;
    final updatedAt = (json['u'] as num?)?.toInt() ?? 0;
    final deleted = json['d'] == true;
    final data = json['m'];
    if (data != null && data is! Map) return null;
    return _Record(
      updatedAt: updatedAt,
      deleted: deleted,
      data: data is Map ? Map<String, dynamic>.from(data) : null,
    );
  }
}

class _SyncState {
  _SyncState({
    Map<String, _Record>? follows,
    Map<String, _Record>? favs,
    Map<String, _Record>? blackMids,
    Map<String, _Record>? blackNames,
    Map<String, _Record>? cats,
    Map<String, _Record>? liveCats,
  }) : follows = follows ?? {},
       favs = favs ?? {},
       blackMids = blackMids ?? {},
       blackNames = blackNames ?? {},
       cats = cats ?? {},
       liveCats = liveCats ?? {};

  final Map<String, _Record> follows;
  final Map<String, _Record> favs;
  final Map<String, _Record> blackMids;
  final Map<String, _Record> blackNames;

  /// 首页推荐分类（全部分类缓存 + 固定分类），固定单条记录
  final Map<String, _Record> cats;

  /// 直播分类（全部分类缓存 + 固定分类），固定单条记录
  final Map<String, _Record> liveCats;

  /// 日志用摘要：列出各集合的键、状态与时间戳
  String summary() {
    String part(String label, Map<String, _Record> map) {
      if (map.isEmpty) return '$label=[]';
      final items = [
        for (final e in map.entries)
          '${e.key}=${e.value.deleted ? 'DEL' : 'OK'}@${e.value.updatedAt}'
              '${e.value.data?['name'] is String ? '(${e.value.data!['name']})' : ''}',
      ];
      return '$label=[${items.join(', ')}]';
    }

    return '${part('follows', follows)} ${part('favs', favs)} '
        '${part('blackMids', blackMids)} ${part('blackNames', blackNames)} '
        '${part('cats', cats)} ${part('liveCats', liveCats)}';
  }

  static _SyncState? load() {
    final raw = GStorage.localCache.get(LocalCacheKey.webdavSyncState);
    if (raw is! String || raw.isEmpty) return null;
    try {
      return decode(utf8.encode(raw));
    } catch (_) {
      return null;
    }
  }

  static _SyncState decode(List<int> bytes) {
    final json = jsonDecode(utf8.decode(bytes));
    if (json is! Map) {
      throw const FormatException('同步文件格式不正确');
    }
    final version = (json['version'] as num?)?.toInt() ?? 0;
    if (version != _syncFileVersion) {
      throw FormatException('同步文件版本不支持：$version');
    }
    return _SyncState(
      follows: _decodeMap(json['follows']),
      favs: _decodeMap(json['favs']),
      blackMids: _decodeMap(json['blackMids']),
      blackNames: _decodeMap(json['blackNames']),
      cats: _decodeMap(json['cats']),
      liveCats: _decodeMap(json['liveCats']),
    );
  }

  static Map<String, _Record> _decodeMap(Object? value) {
    final result = <String, _Record>{};
    if (value == null) return result;
    if (value is! Map) {
      throw const FormatException('同步文件记录格式不正确');
    }
    for (final entry in value.entries) {
      final record = _Record.fromJson(entry.value);
      if (record == null) {
        throw const FormatException('同步文件记录损坏');
      }
      result['${entry.key}'] = record;
    }
    return result;
  }

  /// 以「本地数据 + 上次同步基线」生成当前记录，识别本地新增、修改与删除
  static _SyncState fromLocal(
    _SyncState? baseline, {
    required int now,
    int? restoreBasis,
  }) {
    final state = _SyncState();
    // 恢复备份的时间基准不能晚于当前时间，否则之后的本机删除会输给这些未来时间戳
    final restoreAt = restoreBasis == null
        ? null
        : (restoreBasis > now ? now : restoreBasis);

    final follows = {
      for (final item in LocalLibrary.follows) '${item.mid}': item,
    };
    for (final entry in follows.entries) {
      final map = entry.value.toMap();
      final base = baseline?.follows[entry.key];
      if (base != null && !base.deleted && mapEquals(base.data, map)) {
        state.follows[entry.key] = base;
      } else if (base != null) {
        state.follows[entry.key] = _Record(
          updatedAt: restoreAt ?? now,
          data: map,
        );
      } else {
        state.follows[entry.key] = _Record(
          updatedAt: entry.value.addTime > 0
              ? entry.value.addTime
              : (restoreAt ?? now),
          data: map,
        );
      }
    }
    _carryTombstones(state.follows, baseline?.follows, follows.keys, now);
    _applyPendingDeletes(state.follows, LocalLibrary.pendingFollowDeletes);

    final favs = {for (final item in LocalLibrary.favs) item.key: item};
    for (final entry in favs.entries) {
      final map = entry.value.toMap();
      final base = baseline?.favs[entry.key];
      if (base != null && !base.deleted && mapEquals(base.data, map)) {
        state.favs[entry.key] = base;
      } else if (base != null) {
        state.favs[entry.key] = _Record(
          updatedAt: restoreAt ?? now,
          data: map,
        );
      } else {
        state.favs[entry.key] = _Record(
          updatedAt: entry.value.addTime > 0
              ? entry.value.addTime
              : (restoreAt ?? now),
          data: map,
        );
      }
    }
    _carryTombstones(state.favs, baseline?.favs, favs.keys, now);
    _applyPendingDeletes(state.favs, LocalLibrary.pendingFavDeletes);

    final mids = GlobalData().blackMids;
    for (final mid in mids) {
      final key = '$mid';
      final base = baseline?.blackMids[key];
      state.blackMids[key] = base != null && !base.deleted
          ? base
          : _Record(updatedAt: restoreAt ?? now);
    }
    _carryTombstones(
      state.blackMids,
      baseline?.blackMids,
      mids.map((e) => '$e'),
      now,
    );

    final names = <String>{
      for (final name in LocalBlacklist.names)
        if (name.trim().isNotEmpty) name.trim(),
    };
    for (final name in names) {
      final base = baseline?.blackNames[name];
      state.blackNames[name] = base != null && !base.deleted
          ? base
          : _Record(updatedAt: restoreAt ?? now);
    }
    _carryTombstones(state.blackNames, baseline?.blackNames, names, now);

    // 首页推荐分类 / 直播分类：整体作为一条记录，按内容中的 updatedAt 判定新旧
    _collectCategoryRecord(
      state.cats,
      _rcmdCatsKey,
      LocalCacheKey.rcmdCategories,
      baseline?.cats,
      now: now,
      restoreBasis: restoreAt,
    );
    _collectCategoryRecord(
      state.liveCats,
      _liveCatsKey,
      LocalCacheKey.liveCategories,
      baseline?.liveCats,
      now: now,
      restoreBasis: restoreAt,
    );

    return state;
  }

  /// 把一份分类 JSON 收进同步状态（整体一条记录）
  static void _collectCategoryRecord(
    Map<String, _Record> target,
    String recordKey,
    String cacheKey,
    Map<String, _Record>? baseline, {
    required int now,
    int? restoreBasis,
  }) {
    final raw = GStorage.localCache.get(cacheKey);
    if (raw is! String || raw.isEmpty) return;
    var updatedAt = 0;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        updatedAt = (decoded['updatedAt'] as num?)?.toInt() ?? 0;
      }
    } catch (_) {
      updatedAt = 0;
    }
    final data = <String, dynamic>{'raw': raw};
    final base = baseline?[recordKey];
    if (base != null && !base.deleted && mapEquals(base.data, data)) {
      target[recordKey] = base;
    } else {
      target[recordKey] = _Record(
        updatedAt: updatedAt > 0 ? updatedAt : (restoreBasis ?? now),
        data: data,
      );
    }
  }

  /// 把本机记录的待同步删除写成墓碑
  ///
  /// 即使同步基线里没有对应条目（例如恢复备份 / 导入后立即取关），也能把删除传播出去。
  static void _applyPendingDeletes(
    Map<String, _Record> target,
    Map<Object, int> pending,
  ) {
    for (final entry in pending.entries) {
      final key = '${entry.key}';
      final current = target[key];
      // 本机仍有该项说明已重新关注 / 收藏，交给正常的新增流程处理
      if (current != null && !current.deleted) {
        DebugLog.log(
          'Sync',
          '_applyPendingDeletes key=$key del=${entry.value} SKIP: '
              'local still has record ${current.deleted ? 'DEL' : 'OK'}@${current.updatedAt}',
        );
        continue;
      }
      if (current != null &&
          current.deleted &&
          current.updatedAt >= entry.value) {
        DebugLog.log(
          'Sync',
          '_applyPendingDeletes key=$key del=${entry.value} SKIP: '
              'tombstone already newer ${current.updatedAt}',
        );
        continue;
      }
      DebugLog.log(
        'Sync',
        '_applyPendingDeletes key=$key del=${entry.value} -> WRITE_TOMBSTONE '
            '(current=${current == null ? 'null' : '${current.deleted ? 'DEL' : 'OK'}@${current.updatedAt}'})',
      );
      target[key] = _Record(updatedAt: entry.value, deleted: true);
    }
  }

  static void _carryTombstones(
    Map<String, _Record> target,
    Map<String, _Record>? baseline,
    Iterable<String> liveKeys,
    int now,
  ) {
    if (baseline == null) return;
    final live = liveKeys.toSet();
    for (final entry in baseline.entries) {
      if (live.contains(entry.key)) continue;
      target[entry.key] = entry.value.deleted
          ? entry.value
          : _Record(updatedAt: now, deleted: true);
    }
  }

  static _SyncState merge(_SyncState local, _SyncState? remote) {
    if (remote == null) return local;
    return _SyncState(
      follows: _mergeMap(local.follows, remote.follows),
      favs: _mergeMap(local.favs, remote.favs),
      blackMids: _mergeMap(local.blackMids, remote.blackMids),
      blackNames: _mergeMap(local.blackNames, remote.blackNames),
      cats: _mergeMap(local.cats, remote.cats),
      liveCats: _mergeMap(local.liveCats, remote.liveCats),
    );
  }

  static Map<String, _Record> _mergeMap(
    Map<String, _Record> local,
    Map<String, _Record> remote,
  ) {
    final result = Map<String, _Record>.from(remote);
    for (final entry in local.entries) {
      final other = result[entry.key];
      if (other == null ||
          entry.value.updatedAt > other.updatedAt ||
          // 时间戳相同时删除优先，避免本地刚取关被同一毫秒的旧记录覆盖
          (entry.value.updatedAt == other.updatedAt &&
              entry.value.deleted &&
              !other.deleted)) {
        result[entry.key] = entry.value;
      }
    }
    return result;
  }

  void prune(int cutoff) {
    _pruneMap(follows, cutoff);
    _pruneMap(favs, cutoff);
    _pruneMap(blackMids, cutoff);
    _pruneMap(blackNames, cutoff);
    _pruneMap(cats, cutoff);
    _pruneMap(liveCats, cutoff);
  }

  static void _pruneMap(Map<String, _Record> map, int cutoff) {
    map.removeWhere((_, record) => record.deleted && record.updatedAt < cutoff);
  }

  bool sameAs(_SyncState other) =>
      _sameMap(follows, other.follows) &&
      _sameMap(favs, other.favs) &&
      _sameMap(blackMids, other.blackMids) &&
      _sameMap(blackNames, other.blackNames) &&
      _sameMap(cats, other.cats) &&
      _sameMap(liveCats, other.liveCats);

  static bool _sameMap(Map<String, _Record> a, Map<String, _Record> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      final other = b[entry.key];
      if (other == null || !entry.value.sameAs(other)) return false;
    }
    return true;
  }

  void applyToLocal() {
    final currentFollows = {
      for (final item in LocalLibrary.follows) '${item.mid}': item,
    };
    for (final entry in follows.entries) {
      final record = entry.value;
      final current = currentFollows[entry.key];
      if (record.deleted) {
        if (current != null) {
          DebugLog.log(
            'Sync',
            'applyToLocal follow mid=${entry.key} remote DEL@${record.updatedAt} '
                '-> unfollow local',
          );
          LocalLibrary.unfollow(current.mid, recordDeletion: false);
        } else {
          DebugLog.log(
            'Sync',
            'applyToLocal follow mid=${entry.key} remote DEL@${record.updatedAt} '
                '-> already absent locally',
          );
        }
        continue;
      }
      final data = record.data;
      if (data == null) continue;
      if (current != null && mapEquals(current.toMap(), data)) continue;
      final item = LocalFollowItem.fromMap(entry.key, data);
      if (item.mid > 0) {
        DebugLog.log(
          'Sync',
          'applyToLocal follow mid=${entry.key} remote OK@${record.updatedAt} '
              '-> write local (current=${current == null ? 'null' : 'changed'})',
        );
        LocalLibrary.follow(item);
      }
    }

    final currentFavs = {for (final item in LocalLibrary.favs) item.key: item};
    for (final entry in favs.entries) {
      final record = entry.value;
      final current = currentFavs[entry.key];
      if (record.deleted) {
        if (current != null) {
          DebugLog.log(
            'Sync',
            'applyToLocal fav key=${entry.key} remote DEL@${record.updatedAt} '
                '-> remove local',
          );
          LocalLibrary.removeFav(
            current.type,
            current.oid,
            recordDeletion: false,
          );
        } else {
          DebugLog.log(
            'Sync',
            'applyToLocal fav key=${entry.key} remote DEL@${record.updatedAt} '
                '-> already absent locally',
          );
        }
        continue;
      }
      final data = record.data;
      if (data == null) continue;
      if (current != null && mapEquals(current.toMap(), data)) continue;
      final item = LocalFavItem.fromMap(entry.key, data);
      if (item.oid > 0) {
        DebugLog.log(
          'Sync',
          'applyToLocal fav key=${entry.key} remote OK@${record.updatedAt} '
              '-> write local (current=${current == null ? 'null' : 'changed'})',
        );
        LocalLibrary.addFav(item);
      }
    }

    final mids = <int>{};
    for (final entry in blackMids.entries) {
      if (entry.value.deleted) continue;
      final mid = int.tryParse(entry.key);
      if (mid != null && mid > 0) mids.add(mid);
    }
    if (!setEquals(mids, GlobalData().blackMids)) {
      Pref.blackMids = GlobalData().blackMids
        ..clear()
        ..addAll(mids);
    }

    final names = <String>[
      for (final entry in blackNames.entries)
        if (!entry.value.deleted) entry.key,
    ];
    if (!listEquals(names, LocalBlacklist.names)) {
      LocalBlacklist.setNames(names);
    }

    // 首页推荐分类 / 直播分类：云端较新则写回本地
    _applyCategoryRecord(
      cats[_rcmdCatsKey],
      LocalCacheKey.rcmdCategories,
    );
    _applyCategoryRecord(
      liveCats[_liveCatsKey],
      LocalCacheKey.liveCategories,
    );
  }

  /// 把同步结果中的分类写回本地缓存
  static void _applyCategoryRecord(_Record? record, String cacheKey) {
    if (record == null || record.deleted) return;
    final raw = record.data?['raw'];
    if (raw is! String || raw.isEmpty) return;
    final current = GStorage.localCache.get(cacheKey);
    if (current != raw) {
      GStorage.localCache.put(cacheKey, raw);
    }
  }

  String _encodeString() => jsonEncode({
    'version': _syncFileVersion,
    'savedAt': DateTime.now().millisecondsSinceEpoch,
    'follows': _encodeMap(follows),
    'favs': _encodeMap(favs),
    'blackMids': _encodeMap(blackMids),
    'blackNames': _encodeMap(blackNames),
    'cats': _encodeMap(cats),
    'liveCats': _encodeMap(liveCats),
  });

  static Map<String, dynamic> _encodeMap(Map<String, _Record> map) => {
    for (final entry in map.entries) entry.key: entry.value.toJson(),
  };

  Uint8List encode() => utf8.encoder.convert(_encodeString());

  Future<void> save() async {
    await GStorage.localCache.put(
      LocalCacheKey.webdavSyncState,
      _encodeString(),
    );
  }
}
