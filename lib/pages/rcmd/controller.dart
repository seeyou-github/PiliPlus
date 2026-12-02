import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/rcmd_category.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/rcmd_source.dart';
import 'package:PiliPlus/pages/common/common_controller.dart'
    show RefreshImplMixin;
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/pages/rcmd/category_controller.dart';
import 'package:PiliPlus/utils/extension/scroll_controller_ext.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';

class RcmdController extends CommonListController with RefreshImplMixin {
  late bool enableSaveLastData = Pref.enableSaveLastData;

  /// 可在设置页切换后立即生效，无需重启
  RcmdSource rcmdSource = Pref.rcmdSource;

  int? lastRefreshAt;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  /// 顶部分类栏状态；切换分类后走分区推荐接口
  RcmdCategoryController get categoryCtr =>
      Get.isRegistered<RcmdCategoryController>()
      ? Get.find<RcmdCategoryController>()
      : Get.put(RcmdCategoryController());

  /// 当前是否处于「主页」（默认个性化推荐流）分类
  bool get isHomeTab => categoryCtr.selectedSlug.value == null;

  /// 分区推荐流可正常结束；主页推荐流保持无限加载
  bool _regionEnd = false;

  @override
  bool get isEnd => isHomeTab ? false : _regionEnd;

  @override
  set isEnd(bool value) => _regionEnd = value;

  @override
  void onInit() {
    super.onInit();
    page = 0;
    // 切换分类后清空列表并重新拉取。
    // 连续快速切换时，上一次请求可能仍在飞行中，此时解除 isLoading 让新分类
    // 立即发起请求；旧请求晚到会短暂覆盖，最终以最后返回的结果为准。
    ever(categoryCtr.selectedSlug, (_) {
      lastRefreshAt = null;
      page = 0;
      _regionEnd = false;
      isLoading = false;
      loadingState.value = LoadingState<List<dynamic>?>.loading();
      queryData();
    });
    queryData();
  }

  @override
  Future<LoadingState> customGetData() {
    // 选中具体分区时使用分区推荐接口（display_id 从 1 开始）
    if (categoryCtr.selected?.tid case final tid?) {
      return RcmdCategoryHttp.regionFeed(tid: tid, page: page + 1, ps: 20);
    }
    return switch (rcmdSource) {
      RcmdSource.app => VideoHttp.rcmdVideoListApp(freshIdx: page),
      // 桌面端：与官方 Windows 客户端一致，每次请求 30 条
      RcmdSource.desktop => VideoHttp.rcmdVideoList(
        freshIdx: page,
        ps: 30,
        desktop: true,
      ),
      RcmdSource.web => VideoHttp.rcmdVideoList(freshIdx: page, ps: 20),
    };
  }

  @override
  bool handleError(String? errMsg) {
    // 分区接口失败：后台重新抓取分类（可能是分类 ID 已变化），
    // 同时不保留「上次看到这里」的旧数据
    if (!isHomeTab) {
      categoryCtr.refreshIfStale();
      return false;
    }
    return enableSaveLastData;
  }

  @override
  void handleListResponse(List dataList) {
    if (!isHomeTab) return;
    if (enableSaveLastData && page == 0) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    page = 0;
    isEnd = false;
    return queryData();
  }

  void toTopAndRefresh() {
    scrollController.jumpToTop();
    showRefresh();
  }
}
