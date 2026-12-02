import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/http/browser_ua.dart';
import 'package:PiliPlus/http/constants.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/rcmd_category.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/utils/extension/string_ext.dart';
import 'package:PiliPlus/utils/local_blacklist.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:dio/dio.dart';

/// 首页推荐分区相关接口
abstract final class RcmdCategoryHttp {
  /// 从网页版首页 HTML 解析分区分类。
  ///
  /// 网页版分类栏的结构为：
  /// `<a class="channel-link" href="//www.bilibili.com/c/douga/">
  ///    <span class="channel-link__text">动画</span></a>`
  ///
  /// 分区 ID 来自同一份 HTML 里的 `channelConfigMap`：
  /// `douga:{channelId:7,tid:1005,route:"...",name:"动画",...}`
  ///
  /// 解析失败（页面改版 / 网络异常）时返回空列表，由调用方退回内置表。
  static Future<List<RcmdCategory>> fetchCategories() async {
    final res = await Request().get<String>(
      HttpString.baseUrl,
      options: Options(
        responseType: ResponseType.plain,
        // 用浏览器 UA 请求网页版首页，避免被风控拦截
        headers: {'user-agent': BrowserUa.pc},
      ),
    );
    final data = res.data;
    final html = data is String ? data : null;
    if (html == null || html.isEmpty) return const [];

    final tidMap = _parseTidMap(html);
    // 网页版首页 HTML 只渲染分类栏，不包含 v2 分区 ID；
    // 用内置表补齐（分区 ID 长期稳定，网页解析到的值优先）
    for (final item in RcmdCategory.defaults) {
      final tid = item.tid;
      if (tid != null) tidMap.putIfAbsent(item.slug, () => (tid, item.name));
    }
    final list = <RcmdCategory>[];
    final seen = <String>{};
    // href 指向分区页，文字为展示名
    final linkReg = RegExp(
      r'class="channel-link"\s+href="([^"]+)"[^>]*>\s*<span class="channel-link__text"[^>]*>([^<]+)</span>',
    );
    for (final match in linkReg.allMatches(html)) {
      final href = match.group(1)?.trim() ?? '';
      final name = _decodeEntities(match.group(2)?.trim() ?? '');
      if (href.isEmpty || name.isEmpty) continue;
      final slug = _slugFromHref(href);
      if (slug.isEmpty || !seen.add(slug)) continue;
      // 番剧 / 电影 / 公益等没有分区推荐流的分类不展示
      if (RcmdCategory.hiddenSlugs.contains(slug)) continue;
      list.add(
        RcmdCategory(
          name: name,
          slug: slug,
          tid: tidMap[slug]?.$1,
          url: href,
        ),
      );
    }
    if (list.isEmpty) return const [];
    // 补上 tid 表里有、但分类栏未展示的分区，保证数据完整
    for (final entry in tidMap.entries) {
      if (!seen.add(entry.key)) continue;
      if (RcmdCategory.hiddenSlugs.contains(entry.key)) continue;
      list.add(
        RcmdCategory(name: entry.value.$2, slug: entry.key, tid: entry.value.$1),
      );
    }
    return list;
  }

  /// 解析 `slug:{channelId:N,tid:N,route:..,name:"中文"}` 形式的分区配置。
  static Map<String, (int, String)> _parseTidMap(String html) {
    final result = <String, (int, String)>{};
    final reg = RegExp(
      r'([a-z_0-9]+):\{channelId:\d+,tid:(\d+),route:[^,]+,name:"([^"]+)"',
    );
    for (final match in reg.allMatches(html)) {
      final slug = match.group(1);
      final tid = int.tryParse(match.group(2) ?? '');
      final name = _decodeEntities(match.group(3) ?? '');
      if (slug == null || tid == null || name.isEmpty) continue;
      result[slug] = (tid, name);
    }
    return result;
  }

  /// 从分类链接中取出分区标识：
  /// `//www.bilibili.com/c/tech/` -> `tech`
  /// `//www.bilibili.com/anime/` -> `anime`
  /// `//love.bilibili.com` -> `site_love.bilibili.com`
  static String _slugFromHref(String href) {
    final uri = Uri.tryParse(href.startsWith('//') ? 'https:$href' : href);
    if (uri == null) return '';
    final segments = uri.pathSegments.where((e) => e.isNotEmpty).toList();
    if (segments.isEmpty) {
      // 无路径的独立站点（如公益）
      return uri.host.isEmpty ? '' : 'site_${uri.host}';
    }
    // /c/xxx/ 形式
    if (segments.first == 'c' && segments.length > 1) return segments[1];
    // 专题页（超高清 / 视频播客）等特殊路径
    if (segments.first == 'blackboard') {
      return 'bb_${segments.last}';
    }
    // /anime/ 形式
    return segments.first;
  }

  static String _decodeEntities(String input) {
    if (!input.contains('&')) return input;
    return input
        .replaceAll('&amp;', '&')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'");
  }

  /// 拉取指定 v2 分区的推荐视频。
  ///
  /// [tid] 为 `from_region`，[page] 从 1 开始；接口用 62013 表示已无更多。
  static Future<LoadingState<List<RcmdVideoItemModel>>> regionFeed({
    required int tid,
    required int page,
    int ps = 20,
  }) async {
    final res = await Request().get(
      Api.regionFeedRcmd,
      queryParameters: {
        'display_id': page,
        'request_cnt': ps,
        'from_region': tid,
        'device': 'web',
        'plat': 30,
      },
      options: Options(
        headers: {'Referer': '${HttpString.baseUrl}/'},
      ),
    );
    final body = res.data;
    if (body is! Map) return const Error('加载失败');
    final code = body['code'];
    if (code == 0) {
      final archives = body['data']?['archives'];
      final list = <RcmdVideoItemModel>[];
      if (archives is List) {
        for (final item in archives) {
          if (item is! Map) continue;
          final video = RcmdVideoItemModel.fromRegionJson(
            Map<String, dynamic>.from(item),
          );
          if (video.bvid.isNullOrEmpty || video.title.isNullOrEmpty) continue;
          // 与主页推荐流保持一致：过滤本地黑名单 UP、充电专属、关键词/时长/点赞率
          if (LocalBlacklist.blocked(
            mid: video.owner?.mid,
            name: video.owner?.name,
          )) {
            continue;
          }
          if (Pref.hideUpowerExclusiveVideo && video.isUpowerExclusive) {
            continue;
          }
          if (RecommendFilter.filterWithExempt(video)) continue;
          list.add(video);
        }
      }
      return Success(list);
    }
    // 62013：该分区已无更多内容
    if (code == 62013) return const Success(<RcmdVideoItemModel>[]);
    return Error(body['message']?.toString() ?? '加载失败');
  }
}
