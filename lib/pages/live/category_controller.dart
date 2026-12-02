import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/http/live.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/live_category.dart';
import 'package:PiliPlus/models_new/live/live_area_list/area_list.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:get/get.dart';

/// 直播页分类数据：全部分类（按父分区聚合）+ 用户固定的分类。
///
/// 分类栏默认只有「推荐」，其余需要用户在全部分类弹框中长按固定；
/// 「推荐」不可取消，固定列表默认空。
///
/// 全部分类与固定列表都会参与 WebDAV 跨设备同步，
/// 同步键为 [LocalCacheKey.liveCategories]。
class LiveCategoryController extends GetxController {
  /// 全部分类（按父分区聚合），首次打开弹框时从接口拉取并缓存
  final RxList<LiveCategoryGroup> groups = <LiveCategoryGroup>[].obs;

  /// 用户固定到分类栏的分类
  final RxList<LiveCategory> pinned = <LiveCategory>[].obs;

  /// 当前选中的分类；null 表示「推荐」
  final Rx<LiveCategory?> selected = Rx<LiveCategory?>(null);

  /// 是否处于「人气」分类（对应 area_entrance 中 area_v2_id / parent_id 均为 0 的项）
  final RxBool popularity = false.obs;

  bool _loaded = false;
  bool _fetching = false;

  /// 本地最近一次写入的时间戳，用于区分自身写入与外部（同步 / 恢复备份）写入
  int _lastPersistAt = 0;
  StreamSubscription<dynamic>? _sub;

  /// 当前选中的分类 key；null 表示推荐
  String? get selectedKey => selected.value?.key;

  bool isPinned(LiveCategory category) =>
      pinned.any((e) => e.key == category.key);

  /// 从本地读取固定分类与分类缓存
  void loadLocal() {
    if (_loaded) return;
    _loaded = true;
    final data = _readStorage();
    groups.assignAll(data.$1);
    pinned.assignAll(data.$2);
    _lastPersistAt = _readUpdatedAt();
    _listenExternalChanges();
    _ensureSelectionValid();
  }

  /// 监听存储变化：WebDAV 同步 / 恢复备份写入新分类后自动刷新分类栏
  void _listenExternalChanges() {
    _sub ??= GStorage.localCache.watch().listen((event) {
      if (event.key != LocalCacheKey.liveCategories) return;
      final ts = _readUpdatedAt();
      if (ts == _lastPersistAt) return;
      _lastPersistAt = ts;
      final data = _readStorage();
      groups.assignAll(data.$1);
      pinned.assignAll(data.$2);
      _ensureSelectionValid();
    });
  }

  int _readUpdatedAt() {
    try {
      final raw = GStorage.localCache.get(LocalCacheKey.liveCategories);
      if (raw is! String || raw.isEmpty) return 0;
      final json = jsonDecode(raw);
      if (json is! Map) return 0;
      return (json['updatedAt'] as num?)?.toInt() ?? 0;
    } catch (_) {
      return 0;
    }
  }

  @override
  void onClose() {
    _sub?.cancel();
    _sub = null;
    super.onClose();
  }

  /// 打开弹框时调用：有缓存直接用，没有才拉取
  Future<void> prepareForPicker() async {
    loadLocal();
    if (groups.isEmpty) await fetchFromServer();
  }

  /// 从接口拉取全部分类。
  /// 失败时保留现有数据，返回 false 供调用方提示。
  Future<bool> fetchFromServer() async {
    if (_fetching) return false;
    _fetching = true;
    try {
      final res = await LiveHttp.liveAreaList();
      if (res case Success(:final response)) {
        final groups = _toGroups(response);
        if (groups.isNotEmpty) {
          this.groups.assignAll(groups);
          // 固定分类同步名称与图标，保留用户顺序
          final refreshed = <LiveCategory>[];
          for (final old in pinned) {
            for (final group in groups) {
              for (final item in group.items) {
                if (item.key == old.key) {
                  refreshed.add(item);
                  break;
                }
              }
            }
          }
          pinned.assignAll(refreshed);
          _persist();
          _ensureSelectionValid();
          return true;
        }
      }
      return false;
    } catch (e) {
      debugPrint('[LiveCategory] 拉取直播分类失败: $e');
      return false;
    } finally {
      _fetching = false;
    }
  }

  List<LiveCategoryGroup> _toGroups(List<AreaList>? list) {
    if (list == null) return const [];
    final result = <LiveCategoryGroup>[];
    for (final item in list) {
      final groupName = item.name ?? '';
      final areaList = item.areaList;
      if (areaList == null) continue;
      final items = <LiveCategory>[];
      for (final area in areaList) {
        final id = _toInt(area.id);
        final parentId = _toInt(area.parentId);
        final name = area.name;
        // id 为 0 的是「全部」占位项，跳过
        if (id == null || id == 0 || name == null || name.isEmpty) continue;
        items.add(
          LiveCategory(
            id: id,
            parentId: parentId ?? 0,
            name: name,
            pic: area.pic,
          ),
        );
      }
      if (items.isEmpty) continue;
      result.add(
        LiveCategoryGroup(
          name: groupName.isEmpty ? '其他' : groupName,
          items: items,
        ),
      );
    }
    return result;
  }

  static int? _toInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  void select(LiveCategory? category) {
    if (selected.value?.key == category?.key && !popularity.value) return;
    // 先改 selected 再关掉 popularity，保证「签名去重」只触发一次刷新
    selected.value = category;
    popularity.value = false;
  }

  void selectRecommend() => select(null);

  /// 切换到「人气」：全部直播按人气排序
  void selectPopularity() {
    if (popularity.value) return;
    // 先打开 popularity 再清空 selected，同样只为触发一次刷新
    popularity.value = true;
    selected.value = null;
  }

  /// 固定 / 取消固定
  Future<void> togglePin(LiveCategory category) async {
    if (isPinned(category)) {
      pinned.removeWhere((e) => e.key == category.key);
      if (selected.value?.key == category.key) selected.value = null;
    } else {
      pinned.add(category);
    }
    _persist();
  }

  Future<void> unpin(LiveCategory category) async {
    pinned.removeWhere((e) => e.key == category.key);
    if (selected.value?.key == category.key) selected.value = null;
    _persist();
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    final item = pinned.removeAt(oldIndex);
    pinned.insert(newIndex, item);
    _persist();
  }

  /// 分类列表变化后校正选中项：选中的分类已不存在时回到「推荐」
  void _ensureSelectionValid() {
    final current = selected.value;
    if (current == null) return;
    if (!pinned.any((e) => e.key == current.key)) selected.value = null;
  }

  (List<LiveCategoryGroup>, List<LiveCategory>) _readStorage() {
    try {
      final raw = GStorage.localCache.get(LocalCacheKey.liveCategories);
      if (raw is! String || raw.isEmpty) return (const [], const []);
      final json = jsonDecode(raw);
      if (json is! Map) return (const [], const []);
      final groups = LiveCategoryGroup.listFromJson(json['groups']);
      final pinned = LiveCategory.listFromJson(json['pinned']);
      return (groups, pinned);
    } catch (e) {
      debugPrint('[LiveCategory] 读取直播分类缓存失败: $e');
      return (const [], const []);
    }
  }

  void _persist() {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      _lastPersistAt = now;
      final payload = jsonEncode({
        'groups': groups.map((e) => e.toJson()).toList(),
        'pinned': pinned.map((e) => e.toJson()).toList(),
        'updatedAt': now,
      });
      GStorage.localCache.put(LocalCacheKey.liveCategories, payload);
    } catch (e) {
      debugPrint('[LiveCategory] 保存直播分类缓存失败: $e');
    }
  }
}
