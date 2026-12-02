/// 首页推荐页顶部可切换的分区分类。
///
/// 数据来源有两层：
/// 1. 首次打开分类弹框时，从网页版 B 站首页 HTML 抓取真实分类列表；
/// 2. 抓取失败时退回 [RcmdCategory.defaults] 内置表。
///
/// [tid] 为 B 站 v2 分区 ID（对应 `/x/web-interface/region/feed/rcmd` 的
/// `from_region` 参数）。番剧 / 国创 / 综艺 / 电影 / 电视剧 / 纪录片等 PGC
/// 分类没有 v2 分区，[tid] 为 null，点击后跳转对应 PGC 页面。
class RcmdCategory {
  const RcmdCategory({
    required this.name,
    required this.slug,
    this.tid,
    this.url,
  });

  /// 展示名称，例如「科技数码」
  final String name;

  /// 网页版 URL 中的分区标识，例如 `tech`
  final String slug;

  /// v2 分区 ID；null 表示该分类不是普通视频分区
  final int? tid;

  /// 原始链接（仅用于 PGC 等特殊分类的兜底跳转）
  final String? url;

  /// 是否是可参与推荐流的分区
  bool get isRegion => tid != null;

  String get key => slug;

  /// 不参与推荐页分类栏的分类。
  /// 这些分类要么是 PGC（番剧 / 国创 / 综艺 / 电影 / 电视剧 / 纪录片），
  /// 要么是独立站点 / 专题页（公益 / 超高清 / 视频播客），
  /// 没有对应的 v2 分区推荐流，统一在分类栏与弹框中隐藏。
  static const Set<String> hiddenSlugs = {
    'anime',
    'guochuang',
    'variety',
    'movie',
    'tv',
    'documentary',
    'site_love.bilibili.com',
    'bb_Vp41b8bsU9Wkog3X.html',
    'bb_jpyPhRRrMn3fmZ2B.html',
  };

  /// 是否被隐藏（不出现在推荐页分类中）
  bool get isHidden => hiddenSlugs.contains(slug);

  Map<String, dynamic> toJson() => {
    'name': name,
    'slug': slug,
    if (tid != null) 'tid': tid,
    if (url != null) 'url': url,
  };

  static RcmdCategory? fromJson(Object? json) {
    if (json is! Map) return null;
    final slug = json['slug']?.toString() ?? '';
    final name = json['name']?.toString() ?? '';
    if (slug.isEmpty || name.isEmpty) return null;
    return RcmdCategory(
      name: name,
      slug: slug,
      tid: (json['tid'] as num?)?.toInt(),
      url: json['url']?.toString(),
    );
  }

  static List<RcmdCategory> listFromJson(Object? json) {
    if (json is! List) return const [];
    return [
      for (final item in json)
        if (fromJson(item) case final category?) category,
    ];
  }

  /// 内置分类表，顺序与网页版首页分类栏一致。
  /// 只保留有 v2 分区推荐流的分类（[hiddenSlugs] 中的项已剔除），
  /// 抓取网页失败时使用，保证功能可用。
  static const List<RcmdCategory> defaults = [
    RcmdCategory(name: '动画', slug: 'douga', tid: 1005),
    RcmdCategory(name: '鬼畜', slug: 'kichiku', tid: 1007),
    RcmdCategory(name: '舞蹈', slug: 'dance', tid: 1004),
    RcmdCategory(name: '娱乐', slug: 'ent', tid: 1002),
    RcmdCategory(name: '科技数码', slug: 'tech', tid: 1012),
    RcmdCategory(name: '美食', slug: 'food', tid: 1020),
    RcmdCategory(name: '游戏', slug: 'game', tid: 1008),
    RcmdCategory(name: '音乐', slug: 'music', tid: 1003),
    RcmdCategory(name: '影视', slug: 'cinephile', tid: 1001),
    RcmdCategory(name: '知识', slug: 'knowledge', tid: 1010),
    RcmdCategory(name: '资讯', slug: 'information', tid: 1009),
    RcmdCategory(name: '小剧场', slug: 'shortplay', tid: 1021),
    RcmdCategory(name: '动物', slug: 'animal', tid: 1024),
    RcmdCategory(name: '家装房产', slug: 'home', tid: 1015),
    RcmdCategory(name: '旅游出行', slug: 'travel', tid: 1022),
    RcmdCategory(name: '情感', slug: 'emotion', tid: 1027),
    RcmdCategory(name: '汽车', slug: 'car', tid: 1013),
    RcmdCategory(name: 'vlog', slug: 'vlog', tid: 1029),
    RcmdCategory(name: '户外', slug: 'outdoors', tid: 1016),
    RcmdCategory(name: '三农', slug: 'rural', tid: 1023),
    RcmdCategory(name: '生活兴趣', slug: 'life_joy', tid: 1030),
    RcmdCategory(name: '时尚美妆', slug: 'fashion', tid: 1014),
    RcmdCategory(name: '绘画', slug: 'painting', tid: 1006),
    RcmdCategory(name: '健身', slug: 'gym', tid: 1017),
    RcmdCategory(name: '亲子', slug: 'parenting', tid: 1025),
    RcmdCategory(name: '生活经验', slug: 'life_experience', tid: 1031),
    RcmdCategory(name: '体育运动', slug: 'sports', tid: 1018),
    RcmdCategory(name: '人工智能', slug: 'ai', tid: 1011),
    RcmdCategory(name: '手工', slug: 'handmake', tid: 1019),
    RcmdCategory(name: '健康', slug: 'health', tid: 1026),
  ];
}
