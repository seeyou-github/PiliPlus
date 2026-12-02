import 'package:PiliPlus/models/common/rank_type.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:PiliPlus/utils/storage_key.dart';

/// 分区tab显示与排序配置
/// 独立成类，避免与上游 RankType/RankController 改动产生冲突
class ZoneTabUtils {
  ZoneTabUtils._();

  /// 分区编辑页的存储键
  static const String storageKey = SettingBoxKey.zoneTabSort;

  /// 旧配置兼容标记：标记后不再自动补入新增的内置榜单
  static const String migratedKey = SettingBoxKey.zoneTabSortMigrated;

  static bool get popularTypesMigrated =>
      GStorage.setting.get(migratedKey, defaultValue: false) == true;

  /// 全部分区
  static List<RankType> get allTypes => RankType.values;

  /// 默认开启的内置榜单（周榜、必刷）
  static const List<RankType> popularTypes = [
    RankType.popularSeries,
    RankType.popularPrecious,
  ];

  /// 默认勾选并显示的分区及顺序（无用户配置时生效）
  static const List<RankType> defaultTypes = [
    RankType.all,
    RankType.animal,
    RankType.music,
    RankType.knowledge,
    RankType.tech,
    RankType.sports,
    RankType.kichiku,
    RankType.dance,
    RankType.popularSeries,
    RankType.popularPrecious,
  ];

  /// 分区编辑页的默认列表：勾选分区在前，其余分区保持枚举顺序
  static List<RankType> get defaultList => [
    ...defaultTypes,
    ...allTypes.where((e) => !defaultTypes.contains(e)),
  ];

  /// 读取用户配置的分区列表（已过滤 + 已排序）
  /// 未配置或配置异常时回退为默认分区
  static List<RankType> get visibleTypes {
    final cache = GStorage.setting.get(storageKey);
    if (cache is List) {
      final list = <RankType>[];
      for (final e in cache) {
        if (e is int && e >= 0 && e < RankType.values.length) {
          final type = RankType.values[e];
          if (!list.contains(type)) list.add(type);
        }
      }
      if (list.isNotEmpty) {
        if (popularTypesMigrated) return list;
        // 兼容旧配置：内置榜单默认开启，并插入舞蹈之后
        final danceIndex = list.indexOf(RankType.dance);
        var insertIndex = danceIndex == -1 ? list.length : danceIndex + 1;
        for (final type in popularTypes) {
          if (list.contains(type)) continue;
          list.insert(insertIndex++, type);
        }
        return list;
      }
    }
    return defaultTypes;
  }

  /// 将配置保存为分区枚举 index 列表
  static List<int> toIndexList(List<RankType> types) =>
      types.map((e) => e.index).toList();
}
