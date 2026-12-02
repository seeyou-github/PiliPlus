import 'dart:async';
import 'dart:convert';

import 'package:PiliPlus/http/rcmd_category.dart';
import 'package:PiliPlus/models/common/rcmd_category.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:get/get.dart';

/// 处理分类点击：
/// - 普通分区（有 v2 tid）切换推荐流；
/// - 番剧 / 国创 / 综艺 / 电影 / 电视剧 / 纪录片 等 PGC 分类
///   在网页版没有推荐流，改用内嵌网页打开对应分区页。
void openRcmdCategory(
  RcmdCategoryController controller,
  RcmdCategory category,
) {
  if (category.isRegion) {
    controller.selectCategory(category);
    return;
  }
  var url = category.url ?? '';
  if (url.isEmpty) return;
  if (url.startsWith('//')) url = 'https:$url';
  Get.toNamed('/webview', parameters: {'url': url});
}

/// 首页推荐页分类数据：全部分类缓存 + 用户固定的分类。
///
/// 全部分类首次从网页版 B 站首页抓取后写入本地；后续打开分类弹框时
/// 直接读缓存，只有抓取 / 解析出错时才重新请求。
///
/// 固定分类与全部分类都会参与 WebDAV 跨设备同步，
/// 同步键为 [LocalCacheKey.rcmdCategories]。
class RcmdCategoryController extends GetxController {
  /// 全部分类（按网页版分类栏顺序）
  final RxList<RcmdCategory> all = <RcmdCategory>[].obs;

  /// 用户固定到分类栏的分类（不含「主页」）
  final RxList<RcmdCategory> pinned = <RcmdCategory>[].obs;

  /// 当前选中的分类标识；null 表示「主页」（默认推荐流）
  final Rx<String?> selectedSlug = Rx<String?>(null);

  bool _loaded = false;
  bool _fetching = false;

  /// 本地最近一次写入的时间戳，用于区分自身写入与外部（同步 / 恢复备份）写入
  int _lastPersistAt = 0;
  StreamSubscription<dynamic>? _sub;

  /// 当前选中分类；null 表示主页
  RcmdCategory? get selected {
    final slug = selectedSlug.value;
    if (slug == null) return null;
    for (final item in all) {
      if (item.key == slug) return item;
    }
    for (final item in pinned) {
      if (item.key == slug) return item;
    }
    return null;
  }

  bool isPinned(RcmdCategory category) =>
      pinned.any((e) => e.key == category.key);

  /// 分类列表变化后校正选中项：选中的分类已不存在时回到「主页」
  void _ensureSelectionValid() {
    final slug = selectedSlug.value;
    if (slug == null) return;
    final exists =
        all.any((e) => e.key == slug) || pinned.any((e) => e.key == slug);
    if (!exists) selectedSlug.value = null;
  }

  /// 从本地读取分类缓存，没有缓存则先用内置表兜底
  void loadLocal() {
    if (_loaded) return;
    _loaded = true;
    final data = _readStorage();
    all.assignAll(data.$1);
    pinned.assignAll(data.$2);
    _lastPersistAt = _readUpdatedAt();
    _listenExternalChanges();
    _ensureSelectionValid();
  }

  /// 监听存储变化：WebDAV 同步 / 恢复备份写入新分类后自动刷新分类栏
  void _listenExternalChanges() {
    _sub ??= GStorage.localCache.watch().listen((event) {
      if (event.key != LocalCacheKey.rcmdCategories) return;
      final ts = _readUpdatedAt();
      if (ts == _lastPersistAt) return;
      _lastPersistAt = ts;
      final data = _readStorage();
      all.assignAll(data.$1);
      pinned.assignAll(data.$2);
      _ensureSelectionValid();
    });
  }

  int _readUpdatedAt() {
    try {
      final raw = GStorage.localCache.get(LocalCacheKey.rcmdCategories);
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

  /// 从网页版首页抓取最新分类。
  /// 抓取失败时保留现有数据，返回 false 供调用方提示。
  Future<bool> fetchFromWeb({bool force = false}) async {
    if (_fetching) return false;
    _fetching = true;
    try {
      final list = await RcmdCategoryHttp.fetchCategories();
      if (list.isEmpty) {
        if (all.isEmpty) all.assignAll(RcmdCategory.defaults);
        _persist();
        return false;
      }
      all.assignAll(list);
      // 固定分类同步名称与 tid，但保留用户顺序与已删除项
      final refreshed = <RcmdCategory>[];
      for (final old in pinned) {
        for (final match in list) {
          if (match.key == old.key) {
            refreshed.add(match);
            break;
          }
        }
      }
      pinned.assignAll(refreshed);
      _persist();
      _ensureSelectionValid();
      return true;
    } catch (e) {
      debugPrint('[RcmdCategory] 抓取分类失败: $e');
      if (all.isEmpty) {
        all.assignAll(RcmdCategory.defaults);
        _persist();
      }
      return false;
    } finally {
      _fetching = false;
    }
  }

  /// 打开分类弹框时调用：有缓存直接用，没有才抓取
  Future<void> prepareForPicker() async {
    loadLocal();
    if (all.isEmpty) await fetchFromWeb();
  }

  DateTime? _lastAutoFetchAt;

  /// 分区接口出错时后台重新抓取分类（5 分钟内只尝试一次，避免频繁请求）
  Future<void> refreshIfStale() async {
    final now = DateTime.now();
    final last = _lastAutoFetchAt;
    if (last != null && now.difference(last) < const Duration(minutes: 5)) {
      return;
    }
    _lastAutoFetchAt = now;
    await fetchFromWeb();
  }

  void selectCategory(RcmdCategory? category) {
    final slug = category?.key;
    if (selectedSlug.value == slug) return;
    selectedSlug.value = slug;
  }

  void selectHome() => selectCategory(null);

  /// 固定 / 取消固定
  Future<void> togglePin(RcmdCategory category) async {
    if (isPinned(category)) {
      pinned.removeWhere((e) => e.key == category.key);
      if (selectedSlug.value == category.key) selectedSlug.value = null;
    } else {
      pinned.add(category);
    }
    _persist();
  }

  Future<void> unpin(RcmdCategory category) async {
    pinned.removeWhere((e) => e.key == category.key);
    if (selectedSlug.value == category.key) selectedSlug.value = null;
    _persist();
  }

  Future<void> reorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    final item = pinned.removeAt(oldIndex);
    pinned.insert(newIndex, item);
    _persist();
  }

  (List<RcmdCategory>, List<RcmdCategory>) _readStorage() {
    try {
      final raw = GStorage.localCache.get(LocalCacheKey.rcmdCategories);
      if (raw is! String || raw.isEmpty) {
        return (RcmdCategory.defaults, const []);
      }
      final json = jsonDecode(raw);
      if (json is! Map) return (RcmdCategory.defaults, const []);
      // 旧缓存可能包含已隐藏的分类（番剧 / 公益等），读取时剔除
      final all = RcmdCategory.listFromJson(
        json['all'],
      ).where((e) => !e.isHidden).toList();
      final pinned = RcmdCategory.listFromJson(
        json['pinned'],
      ).where((e) => !e.isHidden).toList();
      return (
        all.isEmpty ? RcmdCategory.defaults : all,
        pinned.where((e) => all.any((a) => a.key == e.key)).toList(),
      );
    } catch (e) {
      debugPrint('[RcmdCategory] 读取分类缓存失败: $e');
      return (RcmdCategory.defaults, const []);
    }
  }

  void _persist() {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      _lastPersistAt = now;
      final payload = jsonEncode({
        'all': all.map((e) => e.toJson()).toList(),
        'pinned': pinned.map((e) => e.toJson()).toList(),
        'updatedAt': now,
      });
      GStorage.localCache.put(LocalCacheKey.rcmdCategories, payload);
    } catch (e) {
      debugPrint('[RcmdCategory] 保存分类缓存失败: $e');
    }
  }
}
