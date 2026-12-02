import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/sliver_single_child_delegate.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/button/icon_button.dart';
import 'package:PiliPlus/common/widgets/button/more_btn.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/pair.dart';
import 'package:PiliPlus/common/widgets/sliver/sliver_pinned_header.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/live/live_feed_index/card_data_list_item.dart';
import 'package:PiliPlus/models_new/live/live_feed_index/card_list.dart';
import 'package:PiliPlus/pages/live/controller.dart';
import 'package:PiliPlus/pages/live/widgets/live_category_sheet.dart';
import 'package:PiliPlus/pages/live/widgets/live_item_app.dart';
import 'package:PiliPlus/pages/live/widgets/sliver_pinned_header.dart';
import 'package:PiliPlus/pages/live_follow/view.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/utils/extension/theme_ext.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/page_utils.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:PiliPlus/utils/theme_utils.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:material_ui/material_ui.dart';

class LivePage extends StatefulWidget {
  const LivePage({super.key});

  @override
  State<LivePage> createState() => _LivePageState();
}

class _LivePageState extends State<LivePage>
    with AutomaticKeepAliveClientMixin {
  final LiveController controller = Get.put(LiveController());
  late TextScaler textScaler;
  late ColorScheme colorScheme;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // 分类栏需要本地固定的分类，先读缓存再构建
    controller.categoryCtr.loadLocal();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    textScaler = MediaQuery.textScalerOf(context);
    colorScheme = ColorScheme.of(context);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Container(
      clipBehavior: Clip.hardEdge,
      margin: const EdgeInsets.symmetric(horizontal: Style.safeSpace),
      decoration: const BoxDecoration(borderRadius: Style.mdRadius),
      child: refreshIndicator(
        key: controller.refreshKey,
        onRefresh: controller.onRefresh,
        child: CustomScrollView(
          controller: controller.scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            Obx(() => _buildTop(controller.topState.value)),
            Obx(() => _buildBody(controller.loadingState.value)),
            const SliverPadding(padding: .only(bottom: 100)),
          ],
        ),
      ),
    );
  }

  Widget _buildTop(Pair<LiveCardList?, LiveCardList?> data) {
    final areaHeight = 10.0 + textScaler.scale(14);
    final area = _buildLiveArea(areaHeight);

    final follow = data.first;
    if (follow != null) {
      return LiveSliverPinnedHeader(
        areaHeight: areaHeight + 16 /* padding */,
        backgroundColor: colorScheme.surface,
        callback: controller.onTopHeightChanged,
        child: Column(
          children: [..._buildFollowList(follow), area],
        ),
      );
    }

    controller.onTopHeightChanged(0.0);
    return SliverPinnedHeader(
      backgroundColor: colorScheme.surface,
      child: area,
    );
  }

  Widget _buildLiveArea(double areaHeight) {
    final categoryCtr = controller.categoryCtr;
    return Padding(
      padding: const .symmetric(vertical: 8.0),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              // 10+14*textScaler
              height: areaHeight,
              child: Obx(() {
                // 取快照：读取全部元素以建立依赖，固定分类增删 / 重排后能刷新
                final pinned = categoryCtr.pinned.toList();
                final isPopularity = categoryCtr.popularity.value;
                final selectedKey = categoryCtr.selected.value?.key;
                final isRecommend = !isPopularity && selectedKey == null;
                return ListView.builder(
                  scrollDirection: .horizontal,
                  padding: const .only(right: 8),
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: pinned.length + 2,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _buildAreaChip(
                        '推荐',
                        isRecommend,
                        () => controller.selectCategory(null),
                      );
                    }
                    if (index == 1) {
                      return _buildAreaChip(
                        '人气',
                        isPopularity,
                        controller.selectPopularity,
                      );
                    }
                    final item = pinned[index - 2];
                    return _buildAreaChip(
                      item.name,
                      !isPopularity && selectedKey == item.key,
                      () => controller.selectCategory(item),
                    );
                  },
                );
              }),
            ),
          ),
          iconButton(
            size: 26,
            iconSize: 18,
            context: context,
            tooltip: '切换${controller.showFirstFrame ? '封面' : '首帧'}',
            icon: controller.showFirstFrame
                ? const Icon(MdiIcons.alphaFBox)
                : const Icon(MdiIcons.image),
            onPressed: () {
              controller.showFirstFrame = !controller.showFirstFrame;
              setState(() {});
            },
          ),
          const SizedBox(width: 8),
          iconButton(
            size: 26,
            iconSize: 16,
            context: context,
            tooltip: '游戏赛事',
            icon: const Icon(Icons.gamepad),
            onPressed: () => Get.toNamed(
              '/webview',
              parameters: {
                'uaType': 'mob',
                'url':
                    'https://www.bilibili.com/h5/match/data/home?navhide=1&${ThemeUtils.themeUrl(colorScheme.isDark)}',
              },
            ),
          ),
          const SizedBox(width: 8),
          iconButton(
            size: 26,
            iconSize: 16,
            context: context,
            tooltip: '全部分类',
            icon: const Icon(Icons.widgets),
            onPressed: () => showLiveCategorySheet(context, categoryCtr),
          ),
        ],
      ),
    );
  }

  Widget _buildAreaChip(String text, bool isCurr, VoidCallback onTap) {
    return Padding(
      padding: const .only(right: 12),
      child: Center(
        widthFactor: 1,
        child: SearchText(
          height: 1,
          fontSize: 14,
          padding: const .symmetric(horizontal: 8, vertical: 5),
          text: text,
          bgColor: isCurr
              ? colorScheme.secondaryContainer
              : Colors.transparent,
          textColor: isCurr ? colorScheme.onSecondaryContainer : null,
          onTap: (_) {
            feedBack();
            onTap();
          },
        ),
      ),
    );
  }

  late final gridDelegate = SliverGridDelegateWithExtentAndRatio(
    mainAxisSpacing: Style.cardSpace,
    crossAxisSpacing: Style.cardSpace,
    maxCrossAxisExtent: Grid.smallCardWidth,
    childAspectRatio: Style.aspectRatio,
    mainAxisExtent: textScaler.scale(68),
  );

  Widget _buildBody(LoadingState<List?> loadingState) {
    return switch (loadingState) {
      Loading() => SliverPadding(
        padding: const .only(top: Style.cardSpace),
        sliver: SliverGrid(
          gridDelegate: gridDelegate,
          delegate: const SliverSingleChildDelegate(
            child: VideoCardVSkeleton(),
            count: 10,
          ),
        ),
      ),
      Success(:final response) => SliverMainAxisGroup(
        slivers: [
          response != null && response.isNotEmpty
              ? SliverGrid.builder(
                  gridDelegate: gridDelegate,
                  itemBuilder: (context, index) {
                    if (index == response.length - 1) {
                      controller.onLoadMore();
                    }
                    final item = response[index];
                    void onRemove() {
                      if (index < response.length) {
                        response.removeAt(index);
                      }
                      setState(() {});
                    }

                    if (item is LiveCardList) {
                      return LiveCardVApp(
                        item: item.cardData!.smallCardV1!,
                        showFirstFrame: controller.showFirstFrame,
                        onRemove: onRemove,
                      );
                    }
                    return LiveCardVApp(
                      item: item,
                      showFirstFrame: controller.showFirstFrame,
                      onRemove: onRemove,
                    );
                  },
                  itemCount: response.length,
                )
              : HttpError(onReload: controller.onReload),
        ],
      ),
      Error(:final errMsg) => HttpError(
        errMsg: errMsg,
        onReload: controller.onReload,
      ),
    };
  }

  Iterable<Widget> _buildFollowList(LiveCardList item) sync* {
    final totalCount = item.cardData?.myIdolV1?.extraInfo?.totalCount ?? 0;
    final list = item.cardData?.myIdolV1?.list;
    final hasFollow = list != null && list.isNotEmpty;
    yield Padding(
      padding: hasFollow
          ? const .symmetric(vertical: 8.0)
          : const .only(top: 8),
      child: Row(
        mainAxisAlignment: .spaceBetween,
        children: [
          Text.rich(
            TextSpan(
              children: [
                const TextSpan(text: '我的关注  '),
                TextSpan(
                  text: totalCount.toString(),
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.primary,
                  ),
                ),
                TextSpan(
                  text: '人正在直播',
                  style: TextStyle(
                    fontSize: 13,
                    color: colorScheme.outline,
                  ),
                ),
              ],
            ),
          ),
          moreTextButton(
            onTap: () => Get.to(const LiveFollowPage()),
            color: colorScheme.outline,
          ),
        ],
      ),
    );
    if (hasFollow) {
      yield _buildFollowBody(list, totalCount);
    }
  }

  Widget _buildFollowBody(
    List<CardLiveItem> followList,
    int totalCount,
  ) {
    final listLength = followList.length;
    return SizedBox(
      // 3+4+45+6+2+12*textScaler
      height: 60.0 + textScaler.scale(12),
      child: CustomScrollView(
        scrollDirection: Axis.horizontal,
        controller: controller.followController,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverFixedExtentList.builder(
            itemExtent: 70,
            itemCount: totalCount > listLength ? listLength + 1 : listLength,
            itemBuilder: (context, index) {
              if (index == listLength) {
                return Align(
                  alignment: const Alignment(0, -0.3),
                  child: GestureDetector(
                    onTap: () => Get.to(const LiveFollowPage()),
                    child: Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: .circle,
                        color: colorScheme.onInverseSurface,
                      ),
                      child: Icon(
                        Icons.keyboard_arrow_right,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                );
              }
              final item = followList[index];
              return Padding(
                padding: const .only(right: 5),
                child: SizedBox(
                  width: 65,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => PageUtils.toLiveRoom(item.roomid),
                    onLongPress: () {
                      Feedback.forLongPress(context);
                      Get.toNamed('/member?mid=${item.uid}');
                    },
                    onSecondaryTap: PlatformUtils.isMobile
                        ? null
                        : () => Get.toNamed('/member?mid=${item.uid}'),
                    child: Column(
                      spacing: 6,
                      mainAxisSize: .min,
                      children: [
                        Container(
                          padding: const .all(2),
                          decoration: BoxDecoration(
                            border: Border.all(
                              width: 1.5,
                              color: colorScheme.primary,
                              strokeAlign: BorderSide.strokeAlignInside,
                            ),
                            shape: .circle,
                          ),
                          child: NetworkImgLayer(
                            type: .avatar,
                            width: 45,
                            height: 45,
                            src: item.face,
                          ),
                        ),
                        Text(
                          item.uname!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12, height: 1),
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
