import 'dart:math' as math;

import 'package:PiliPlus/models/common/rcmd_category.dart';
import 'package:PiliPlus/pages/rcmd/category_controller.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 从底部弹出全部分类选择框。
///
/// 桌面端宽高均为窗口的 60%；移动端宽度占满屏幕、高度为屏幕的 60%。
Future<void> showRcmdCategorySheet(
  BuildContext context,
  RcmdCategoryController controller,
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
      child: _RcmdCategorySheet(controller: controller),
    ),
  );
}

class _RcmdCategorySheet extends StatefulWidget {
  const _RcmdCategorySheet({required this.controller});

  final RcmdCategoryController controller;

  @override
  State<_RcmdCategorySheet> createState() => _RcmdCategorySheetState();
}

class _RcmdCategorySheetState extends State<_RcmdCategorySheet> {
  RcmdCategoryController get controller => widget.controller;

  bool _refreshing = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// 首次打开时从网页版抓取分类；已有缓存则直接展示
  Future<void> _load() async {
    await controller.prepareForPicker();
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _refreshFromWeb() async {
    if (_refreshing) return;
    setState(() => _refreshing = true);
    final ok = await controller.fetchFromWeb(force: true);
    if (!mounted) return;
    setState(() => _refreshing = false);
    SmartDialog.showToast(ok ? '分类已更新' : '获取分类失败，已使用本地数据');
  }

  void _onSelect(RcmdCategory category) {
    feedBack();
    Navigator.of(context).pop();
    openRcmdCategory(controller, category);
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
                onPressed: _refreshing ? null : _refreshFromWeb,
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
            final all = controller.all.toList();
            // 显式读取 pinned，确保固定状态变化时网格同步刷新
            final pinnedKeys = {for (final e in controller.pinned) e.key};
            if (all.isEmpty) {
              if (_loading) {
                return const Center(child: CircularProgressIndicator());
              }
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('分类加载失败'),
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _refreshFromWeb,
                      child: const Text('重试'),
                    ),
                  ],
                ),
              );
            }
            return _buildAllGrid(colorScheme, all, pinnedKeys);
          }),
        ),
      ],
    );
  }

  /// 第一排：已固定分类，左侧删除、右侧拖动排序
  Widget _buildPinnedRow(ColorScheme colorScheme, List<RcmdCategory> pinned) {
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
              key: ValueKey('pinned_${item.key}'),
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
    RcmdCategory item,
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

  /// 全部分类：自适应列宽的 chip 网格
  Widget _buildAllGrid(
    ColorScheme colorScheme,
    List<RcmdCategory> all,
    Set<String> pinnedKeys,
  ) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const itemWidth = 88.0;
        const spacing = 8.0;
        final columns = math.max(
          1,
          ((constraints.maxWidth - 32 + spacing) / (itemWidth + spacing))
              .floor(),
        );
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 10,
            crossAxisSpacing: spacing,
            mainAxisExtent: 36,
          ),
          itemCount: all.length,
          itemBuilder: (context, index) {
            final item = all[index];
            return _buildItem(colorScheme, item, pinnedKeys.contains(item.key));
          },
        );
      },
    );
  }

  Widget _buildItem(ColorScheme colorScheme, RcmdCategory item, bool pinned) {
    return GestureDetector(
      onTap: () => _onSelect(item),
      onLongPress: () {
        feedBack();
        controller.togglePin(item);
      },
      onSecondaryTap: PlatformUtils.isMobile
          ? null
          : () => controller.togglePin(item),
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        decoration: BoxDecoration(
          color: pinned
              ? colorScheme.primaryContainer.withValues(alpha: 0.6)
              : colorScheme.onInverseSurface,
          borderRadius: BorderRadius.circular(8),
          border: pinned
              ? Border.all(color: colorScheme.primary, width: 1)
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Flexible(
              child: Text(
                item.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: pinned
                      ? colorScheme.onPrimaryContainer
                      : colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            if (pinned) ...[
              const SizedBox(width: 2),
              Icon(Icons.push_pin, size: 12, color: colorScheme.primary),
            ],
          ],
        ),
      ),
    );
  }
}
