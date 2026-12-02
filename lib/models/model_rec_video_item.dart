import 'package:PiliPlus/models/model_owner.dart';
import 'package:PiliPlus/models/model_video.dart';
import 'package:PiliPlus/utils/upower_exclusive.dart';

abstract class BaseRcmdVideoItemModel extends BaseVideoItemModel {
  String? goto;
  String? uri;
  String? rcmdReason;
  bool isUpowerExclusive = false;

  // app推荐专属
  int? param;
  String? pgcBadge;
}

class RcmdVideoItemModel extends BaseRcmdVideoItemModel {
  RcmdVideoItemModel.fromJson(Map<String, dynamic> json) {
    aid = json["id"];
    bvid = json["bvid"];
    cid = json["cid"];
    goto = json["goto"];
    uri = json["uri"];
    cover = json["pic"];
    title = json["title"];
    duration = json["duration"];
    pubdate = json["pubdate"];
    owner = Owner.fromJson(json["owner"]);
    stat = Stat.fromJson(json["stat"]);
    isFollowed = json["is_followed"] == 1;
    isUpowerExclusive = UpowerExclusive.fromJson(json);
    // rcmdReason = json["rcmd_reason"] != null
    //     ? RcmdReason.fromJson(json["rcmd_reason"])
    //     : RcmdReason(content: '');
    rcmdReason = json["rcmd_reason"]?['content'];
  }

  /// 分区推荐接口 `/x/web-interface/region/feed/rcmd` 的 archives 结构。
  /// 注意该接口用 `cover` / `author`，而普通视频列表用 `pic` / `owner`。
  RcmdVideoItemModel.fromRegionJson(Map<String, dynamic> json) {
    aid = json['aid'];
    bvid = json['bvid'];
    cid = json['cid'];
    goto = 'av';
    cover = json['cover'] ?? json['pic'];
    title = json['title'];
    duration = json['duration'];
    pubdate = json['pubdate'];
    final ownerJson = json['author'] ?? json['owner'];
    owner = ownerJson is Map
        ? Owner.fromJson(Map<String, dynamic>.from(ownerJson))
        : Owner();
    final statJson = json['stat'];
    stat = statJson is Map
        ? Stat.fromJson(Map<String, dynamic>.from(statJson))
        : Stat.fromJson(const <String, dynamic>{});
    isUpowerExclusive = UpowerExclusive.fromJson(json);
  }

  // @override
  // String? get desc => null;
}

// @HiveType(typeId: 2)
// class RcmdReason {
//   RcmdReason({
//     this.reasonType,
//     this.content,
//   });
// //   int? reasonType;
// //   String? content;
//
//   RcmdReason.fromJson(Map<String, dynamic> json) {
//     reasonType = json["reason_type"];
//     content = json["content"] ?? '';
//   }
// }
