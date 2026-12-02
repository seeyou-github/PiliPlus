import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/http/live.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/common/live_category.dart';
import 'package:PiliPlus/models_new/live/live_feed_index/card_list.dart';
import 'package:PiliPlus/models_new/live/live_feed_index/data.dart';
import 'package:PiliPlus/models_new/live/live_second_list/data.dart';
import 'package:PiliPlus/pages/common/common_controller.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/pages/live/category_controller.dart';
import 'package:PiliPlus/services/account_service.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:flutter/widgets.dart' show ScrollController;
import 'package:get/get.dart';

class LiveController extends CommonListController
    with AccountMixin, RefreshImplMixin {
  @override
  void onInit() {
    super.onInit();
    // 分类切换后重新拉取（含同步 / 恢复备份把选中项重置为「推荐」）。
    // 「推荐 / 人气 / 具体分区」三者互斥，切换时可能先后改动两个 Rx，
    // 这里用签名去重，保证一次切换只触发一次请求。
    ever(categoryCtr.selected, (_) => _onSelectCategory());
    ever(categoryCtr.popularity, (_) => _onSelectCategory());
    queryData();
  }

  /// 直播分类状态（固定分类 + 当前选中）
  LiveCategoryController get categoryCtr =>
      Get.isRegistered<LiveCategoryController>()
      ? Get.find<LiveCategoryController>()
      : Get.put(LiveCategoryController());

  int? count;

  double _topHeight = 0.0;
  void onTopHeightChanged(double value) {
    _topHeight = value;
  }

  final Rx<Pair<LiveCardList?, LiveCardList?>> topState =
      Pair<LiveCardList?, LiveCardList?>(first: null, second: null).obs;

  final followController = ScrollController();

  bool showFirstFrame = false;

  /// 当前是否处于「推荐」分类
  bool get isRecommend =>
      categoryCtr.selected.value == null && !categoryCtr.popularity.value;

  @override
  void checkIsEnd(int length) {
    if (count != null && length >= count!) {
      isEnd = true;
    }
  }

  @override
  List? getDataList(response) {
    return response.cardList;
  }

  @override
  bool customHandleResponse(bool isRefresh, Success response) {
    if (isRefresh) {
      final res = response.response;
      if (res is LiveIndexData) {
        if (res.hasMore == 0) {
          isEnd = true;
        }
        topState.value = Pair(
          first: res.followItem,
          second: res.areaItem,
        );
      } else if (res is LiveSecondData) {
        count = res.count;
      }
    }
    return false;
  }

  @override
  Future<LoadingState> customGetData() {
    // 「人气」：沿用改版前的接口调用方式。
    // 旧版分类栏来自 liveFeedIndex 的 area_entrance_v3，
    // 其中「人气」一项的 area_v2_id / area_v2_parent_id 均为 0，
    // 走 liveSecondList 且不传 sort_type。
    if (categoryCtr.popularity.value) {
      return LiveHttp.liveSecondList(
        pn: page,
        areaId: 0,
        parentAreaId: 0,
      );
    }
    final category = categoryCtr.selected.value;
    if (category != null) {
      return LiveHttp.liveSecondList(
        pn: page,
        areaId: category.id,
        parentAreaId: category.parentId,
      );
    }
    return LiveHttp.liveFeedIndex(pn: page);
  }

  @override
  Future<void> onRefresh() {
    count = null;
    page = 1;
    isEnd = false;
    if (!isRecommend) {
      queryTop().whenComplete(followController.jumpToTop);
      return queryData();
    }
    return queryData().whenComplete(followController.jumpToTop);
  }

  Future<void> queryTop() async {
    final res = await LiveHttp.liveFeedIndex(pn: page, moduleSelect: true);
    if (res case Success(:final response)) {
      topState.value = Pair(
        first: response.followItem,
        second: response.areaItem,
      );
    }
  }

  /// 切换分类（[category] 为 null 表示「推荐」）
  void selectCategory(LiveCategory? category) => categoryCtr.select(category);

  /// 切换到「人气」
  void selectPopularity() => categoryCtr.selectPopularity();

  /// 当前分类签名，用于去重（推荐 / 人气 / 具体分区互斥）
  String get _tabSig => categoryCtr.popularity.value
      ? 'popularity'
      : (categoryCtr.selected.value?.key ?? 'recommend');

  String _lastTabSig = '';

  /// 分类变化后的统一处理：重置分页并重新拉取。
  /// 上一次请求可能仍在飞行中，这里解除 isLoading 让新分类立即生效；
  /// 旧请求晚到会短暂覆盖，最终以最后返回的结果为准。
  void _onSelectCategory() {
    final sig = _tabSig;
    // 一次切换可能先后改动 selected / popularity，签名相同则忽略
    if (sig == _lastTabSig) return;
    _lastTabSig = sig;
    count = null;
    page = 1;
    isEnd = false;
    isLoading = false;
    loadingState.value = LoadingState<List<dynamic>?>.loading();
    queryData().whenComplete(_jumpToListTop);
  }

  void _jumpToListTop() {
    if (scrollController.hasClients &&
        scrollController.position.pixels > _topHeight) {
      scrollController.jumpTo(_topHeight);
    }
  }

  @override
  void onChangeAccount(bool isLogin) => onReload();

  @override
  void onClose() {
    followController.dispose();
    super.onClose();
  }
}
