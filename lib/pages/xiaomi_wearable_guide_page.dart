import 'package:flutter/material.dart';

import '../content/xiaomi_wearable_guide.dart';
import '../theme/theme.dart';
import '../widgets/blurred_app_bar.dart';
import '../widgets/design_system/design_system.dart';

/// Local help stays available before pairing and does not start a connection.
class XiaomiWearableGuidePage extends StatelessWidget {
  const XiaomiWearableGuidePage({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        backgroundColor: colors.canvas,
        appBar: BlurredAppBar(
          title: const Text('小米穿戴使用教程'),
          bottom: TabBar(
            labelColor: colors.brandInk,
            unselectedLabelColor: colors.textSecondary,
            indicatorColor: colors.brand,
            tabs: const [
              Tab(text: '连接步骤'),
              Tab(text: '日常使用'),
              Tab(text: '问题排查'),
            ],
          ),
        ),
        body: const SafeArea(
          top: false,
          child: TabBarView(
            children: [
              _GuideList(kind: _GuideKind.connect),
              _GuideList(kind: _GuideKind.use),
              _GuideList(kind: _GuideKind.faq),
            ],
          ),
        ),
      ),
    );
  }
}

enum _GuideKind { connect, use, faq }

class _GuideList extends StatelessWidget {
  const _GuideList({required this.kind});
  final _GuideKind kind;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final items = switch (kind) {
      _GuideKind.connect => xiaomiGuideConnect,
      _GuideKind.use => xiaomiGuideUse,
      _GuideKind.faq => xiaomiGuideFaq,
    };
    return ListView(
      key: PageStorageKey('xiaomi-guide-${kind.name}'),
      padding: const EdgeInsets.all(TpTokens.pageHorizontalPadding),
      children: [
        TpPageBody(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (kind == _GuideKind.connect) ...[
                const TpStateCard(
                  icon: TpIcons.watch,
                  title: '先配对，再授权，最后验证同步',
                  message: xiaomiGuideIntro,
                ),
                const SizedBox(height: TpTokens.sectionGap),
                _GuideCard(
                  title: '开始前准备',
                  body: xiaomiGuidePrepare.join('\n\n'),
                ),
                const SizedBox(height: TpTokens.sectionGap),
              ],
              if (kind == _GuideKind.faq) ...[
                const TpStateCard(
                  icon: TpIcons.info,
                  title: '按失败的步骤排查',
                  message: '配对、通信授权、应用往返和数据同步分别确认。优先刷新与核对版本，保留现有配对和数据。',
                ),
                const SizedBox(height: TpTokens.sectionGap),
              ],
              for (var i = 0; i < items.length; i++) ...[
                if (kind == _GuideKind.faq)
                  TpCard(
                    child: ExpansionTile(
                      key: PageStorageKey('xiaomi-guide-faq-${items[i].id}'),
                      title: Text(
                        items[i].title,
                        style: TpTypography.itemTitle(colors),
                      ),
                      iconColor: colors.brandInk,
                      collapsedIconColor: colors.textMuted,
                      tilePadding: const EdgeInsets.symmetric(
                        horizontal: TpTokens.cardPaddingHorizontal,
                        vertical: TpTokens.space1,
                      ),
                      childrenPadding: const EdgeInsets.fromLTRB(
                        TpTokens.cardPaddingHorizontal,
                        0,
                        TpTokens.cardPaddingHorizontal,
                        TpTokens.cardPaddingVertical,
                      ),
                      children: [_GuideBody(body: items[i].body, hint: items[i].hint)],
                    ),
                  )
                else
                  _GuideCard(
                    title:
                        kind == _GuideKind.connect ? '${i + 1}. ${items[i].title}' : items[i].title,
                    body: items[i].body,
                    hint: items[i].hint,
                  ),
                const SizedBox(height: TpTokens.sectionGap),
              ],
              if (kind == _GuideKind.faq) ...[
                const _GuideCard(title: '反馈时带上这些信息', body: xiaomiGuideFeedback),
                const SizedBox(height: TpTokens.sectionGap),
              ],
              Text(
                '本地教程 · 内容更新 $xiaomiGuideUpdated',
                style: TpTypography.cardMeta(colors),
              ),
              const SizedBox(height: TpTokens.space5),
            ],
          ),
        ),
      ],
    );
  }
}

class _GuideCard extends StatelessWidget {
  const _GuideCard({required this.title, required this.body, this.hint});
  final String title;
  final String body;
  final String? hint;

  @override
  Widget build(BuildContext context) => TpCard(
        padding: const EdgeInsets.symmetric(
          horizontal: TpTokens.cardPaddingHorizontal,
          vertical: TpTokens.cardPaddingVertical,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: TpTypography.cardTitle(context.tpColors)),
            const SizedBox(height: TpTokens.space3),
            _GuideBody(body: body, hint: hint),
          ],
        ),
      );
}

class _GuideBody extends StatelessWidget {
  const _GuideBody({required this.body, this.hint});
  final String body;
  final String? hint;

  @override
  Widget build(BuildContext context) {
    final colors = context.tpColors;
    final style = TpTypography.itemTitle(colors).copyWith(
      color: colors.textSecondary,
      fontWeight: FontWeight.w400,
      height: 1.65,
    );
    return SelectionArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(body, style: style),
          if (hint != null) ...[
            const SizedBox(height: TpTokens.space3),
            Text(hint!, style: style.copyWith(color: colors.textMuted)),
          ],
        ],
      ),
    );
  }
}
