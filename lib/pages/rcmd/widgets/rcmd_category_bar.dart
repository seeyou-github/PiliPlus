import 'package:PiliPlus/pages/rcmd/category_controller.dart';
import 'package:PiliPlus/pages/rcmd/widgets/rcmd_category_sheet.dart';
import 'package:PiliPlus/pages/search/widgets/search_text.dart';
import 'package:PiliPlus/utils/feed_back.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

/// 首页推荐页顶部分类栏。
///
/// 结构：[主页] [已固定分类…] + 右侧「全部分类」入口。
/// 「主页」固定第一位且默认选中，内容即原推荐流；
/// 右侧按钮从底部弹出全部分类选择框。
class RcmdCategoryBar extends StatelessWidget {
  const RcmdCategoryBar({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = ColorScheme.of(context);
    final controller = Get.find<RcmdCategoryController>();
    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: SizedBox(
        height: 42,
        child: Row(
          children: [
            Expanded(
              child: Obx(() {
                // 取快照：读取全部元素以建立依赖，固定分类增删 / 重排后能刷新
                final pinned = controller.pinned.toList();
                final selected = controller.selectedSlug.value;
                return ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(left: 12, right: 8),
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: pinned.length + 1,
                  itemBuilder: (context, index) {
                    if (index == 0) {
                      return _buildChip(
                        context,
                        label: '主页',
                        selected: selected == null,
                        onTap: () {
                          feedBack();
                          controller.selectHome();
                        },
                      );
                    }
                    final item = pinned[index - 1];
                    return _buildChip(
                      context,
                      label: item.name,
                      selected: selected == item.key,
                      onTap: () {
                        feedBack();
                        openRcmdCategory(controller, item);
                      },
                    );
                  },
                );
              }),
            ),
            // 全部分类入口
            Padding(
              padding: const EdgeInsets.only(right: 12, left: 4),
              child: SizedBox(
                width: 30,
                height: 30,
                child: IconButton(
                  padding: EdgeInsets.zero,
                  iconSize: 18,
                  tooltip: '全部分类',
                  style: IconButton.styleFrom(
                    backgroundColor: colorScheme.onInverseSurface,
                    foregroundColor: colorScheme.onSurfaceVariant,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: const Icon(Icons.widgets_outlined),
                  onPressed: () => showRcmdCategorySheet(context, controller),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChip(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final colorScheme = ColorScheme.of(context);
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Center(
        widthFactor: 1,
        child: SearchText(
          height: 1,
          fontSize: 14,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          text: label,
          bgColor: selected
              ? colorScheme.secondaryContainer
              : Colors.transparent,
          textColor: selected ? colorScheme.onSecondaryContainer : null,
          onTap: (_) => onTap(),
        ),
      ),
    );
  }
}
