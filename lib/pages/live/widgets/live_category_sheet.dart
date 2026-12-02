import 'package:PiliPlus/common/widgets/image/network_img_layer.dart';
import 'package:PiliPlus/models/common/image_type.dart';
import 'package:PiliPlus/models/common/live_category.dart';
import 'package:PiliPlus/pages/live/category_controller.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 从底部弹出直播全部分类选择框。
///
/// 桌面端宽高均为窗口的 60%；移动端宽度占满屏幕、高度为屏幕的 60%。
Future<void> showLiveCategorySheet(
  BuildContext context,
  LiveCategoryController controller,
) async {
  final size = MediaQuery.sizeOf(context);
  final width = PlatformUtils.isMobile ? size.width : size.width * 0.6;
  final height = size.height * 0.6;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: ColorScheme.of(context).surface,
    constraints: BoxConstraints(minWidth: width, maxWidth: width),
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => SizedBox(
      width: width,
      height: height,
      child: _LiveCategorySheet(controller: controller),
    ),
  );
}

class _LiveCategorySheet extends StatefulWidget {
  const _LiveCategorySheet({required this.controller});

  final LiveCategoryController controller;

  @override
  State<_LiveCategorySheet> createState() => _LiveCategorySheetState();
}

class _LiveCategorySheetState extends State<_LiveCategorySheet> {
  LiveCategoryController get controller => widget.controller;

  bool _refreshing = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 首次打开时从接口拉取分类；已有缓存则直接展示
  Future<void> _load() async {
    await controller.prepareForPicker();
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _refresh() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final ok = await controller.fetchFromServer();
    if (!mounted) return;
    setState(() => _refreshing = false);
    SmartDialog.showToast(ok ? '分类已更新' : '获取分类失败，请稍后重试');
  }

  void _onSelect(LiveCategory category) {
    feedBack();
    Navigator.of(context).pop();
    controller.select(category);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              const Text(
                '全部分类',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  '长按分类可固定到分类栏',
                  style: TextStyle(
                    fontSize: 12,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              IconButton(
                tooltip: '刷新分类',
                iconSize: 20,
                onPressed: _refreshing ? null : _refresh,
                icon: _refreshing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
              ),
              IconButton(
                tooltip: '关闭',
                iconSize: 20,
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Obx(() {
          final pinned = controller.pinned.toList();
          if (pinned.isEmpty) return const SizedBox.shrink();
          return _buildPinnedRow(colorScheme, pinned);
        }),
        Expanded(
          child: Obx(() {
            // 取快照：读取全部元素以建立依赖，分类刷新后网格同步更新
            final groups = controller.groups.toList();
            final pinnedKeys = {for (final e in controller.pinned) e.key};
            if (groups.isEmpty) {
              if (_loading) {
                return const Center(child: CircularProgressIndicator());
              }
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('分类加载失败'),
                    const SizedBox(height: 8),
                    TextButton(onPressed: _refresh, child: const Text('重试')),
                  ],
                ),
              );
            }
            return ListView.builder(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              itemCount: groups.length,
              itemBuilder: (context, index) {
                final group = groups[index];
                return _buildGroup(colorScheme, group, pinnedKeys);
              },
            );
          }),
        ),
      ],
    );
  }

  /// 第一排：已固定分类，左侧删除、右侧拖动排序
  Widget _buildPinnedRow(ColorScheme colorScheme, List<LiveCategory> pinned) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 2),
      child: SizedBox(
        height: 36,
        child: ReorderableListView.builder(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.zero,
          buildDefaultDragHandles: false,
          itemCount: pinned.length,
          onReorder: controller.reorder,
          proxyDecorator: (child, index, animation) {
            return AnimatedBuilder(
              animation: animation,
              builder: (_, child) => Material(
                elevation: 2,
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(16),
                child: child,
              ),
              child: child,
            );
          },
          itemBuilder: (context, index) {
            final item = pinned[index];
            return Padding(
              key: ValueKey('live_pinned_${item.key}'),
              padding: const EdgeInsets.only(right: 8),
              child: _buildPinnedChip(colorScheme, item, index),
            );
          },
        ),
      ),
    );
  }

  Widget _buildPinnedChip(
    ColorScheme colorScheme,
    LiveCategory item,
    int index,
  ) {
    return Container(
      height: 32,
      padding: const EdgeInsets.only(left: 3, right: 4),
      decoration: BoxDecoration(
        // 不透明实色：拖动浮起的胶囊不会与下方文字透出重叠
        color: Color.alphaBlend(
          colorScheme.primary.withValues(alpha: 0.14),
          colorScheme.surface,
        ),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          GestureDetector(
            onTap: () => controller.unpin(item),
            child: Padding(
              padding: const EdgeInsets.all(5),
              child: Container(
                width: 16,
                height: 16,
                decoration: BoxDecoration(
                  color: colorScheme.error,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.close_rounded,
                  size: 11,
                  color: Colors.white,
                ),
              ),
            ),
          ),
          const SizedBox(width: 2),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13, color: colorScheme.onSurface),
            ),
          ),
          ReorderableDragStartListener(
            index: index,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Padding(
                padding: const EdgeInsets.only(left: 4, right: 2),
                child: Icon(
                  Icons.drag_handle_rounded,
                  size: 15,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGroup(
    ColorScheme colorScheme,
    LiveCategoryGroup group,
    Set<String> pinnedKeys,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            group.name,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 12,
            children: [
              for (final item in group.items)
                _buildItem(
                  colorScheme,
                  item,
                  pinnedKeys.contains(item.key),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildItem(
    ColorScheme colorScheme,
    LiveCategory item,
    bool pinned,
  ) {
    return GestureDetector(
      onTap: () => _onSelect(item),
      onLongPress: () {
        feedBack();
        controller.togglePin(item);
      },
      onSecondaryTap: PlatformUtils.isMobile
          ? null
          : () => controller.togglePin(item),
      child: SizedBox(
        width: 76,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Stack(
              clipBehavior: Clip.none,
              children: [
                NetworkImgLayer(
                  width: 40,
                  height: 40,
                  src: item.pic,
                  type: ImageType.emote,
                ),
                if (pinned)
                  Positioned(
                    right: -6,
                    top: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: colorScheme.primary,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        '固定',
                        style: TextStyle(
                          fontSize: 9,
                          height: 1.2,
                          color: colorScheme.onPrimary,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12),
            ),
          ],
        ),
      ),
    );
  }
}
