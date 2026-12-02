/// 直播分区分类。
///
/// 数据来自 `/xlive/app-interface/v2/index/getAreaList`（`LiveHttp.liveAreaList`），
/// 按父分区（网游 / 手游 / 娱乐…）分组，[id] 对应 `area_id`，
/// [parentId] 对应 `parent_area_id`，用于直播分区列表请求。
class LiveCategory {
  const LiveCategory({
    required this.id,
    required this.parentId,
    required this.name,
    this.pic,
  });

  /// 分区 ID（area_id）
  final int id;

  /// 父分区 ID（parent_area_id）
  final int parentId;

  /// 分区名称
  final String name;

  /// 分区图标
  final String? pic;

  /// 唯一标识：父分区 + 分区，避免不同父分区下同名分区冲突
  String get key => '${parentId}_$id';

  Map<String, dynamic> toJson() => {
    'id': id,
    'parentId': parentId,
    'name': name,
    if (pic != null) 'pic': pic,
  };

  static LiveCategory? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = (json['id'] as num?)?.toInt();
    final parentId = (json['parentId'] as num?)?.toInt();
    final name = json['name']?.toString() ?? '';
    if (id == null || parentId == null || name.isEmpty) return null;
    return LiveCategory(
      id: id,
      parentId: parentId,
      name: name,
      pic: json['pic']?.toString(),
    );
  }

  static List<LiveCategory> listFromJson(Object? json) {
    if (json is! List) return const [];
    return [
      for (final item in json)
        if (fromJson(item) case final category?) category,
    ];
  }
}

/// 按父分区聚合的一组直播分类（弹框里按分组展示）
class LiveCategoryGroup {
  const LiveCategoryGroup({required this.name, required this.items});

  final String name;
  final List<LiveCategory> items;

  Map<String, dynamic> toJson() => {
    'name': name,
    'items': items.map((e) => e.toJson()).toList(),
  };

  static LiveCategoryGroup? fromJson(Object? json) {
    if (json is! Map) return null;
    final name = json['name']?.toString() ?? '';
    final items = LiveCategory.listFromJson(json['items']);
    if (name.isEmpty || items.isEmpty) return null;
    return LiveCategoryGroup(name: name, items: items);
  }

  static List<LiveCategoryGroup> listFromJson(Object? json) {
    if (json is! List) return const [];
    return [
      for (final item in json)
        if (fromJson(item) case final group?) group,
    ];
  }
}
