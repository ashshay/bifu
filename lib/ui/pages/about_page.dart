import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';

import '../../data/update.dart';
import '../routes.dart';
import '../widgets/common.dart';

/// 关于页：应用版本、重温 2.0 欢迎页、项目主页与开源协议。
class AboutPage extends StatelessWidget {
  const AboutPage({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    return BifuPage(
      title: '关于 Bifu',
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 12,
          bottom: MediaQuery.paddingOf(context).bottom + 24,
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Column(
                children: [
                  const SizedBox(height: 4),
                  const BifuAppIcon(size: 68),
                  const SizedBox(height: 12),
                  Text(
                    'Bifu for Zhihu',
                    style: AppTextStyle.title2
                        .of(context)
                        .copyWith(fontWeight: FontWeight.w700),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'v${Updater.versionLabel} · Flutter + MD Glass · 基于 Zhihu++ 协议重写',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: scheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 10),
                ],
              ),
            ),
          ),
          const BifuSectionTitle('MD Glass 2.0'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(SettingsGlyphs.about, size: 20),
                title: const Text('重温 2.0 欢迎页与使用指南'),
                subtitle: const Text('再次体验 MD Glass 双风格实时对比与使用小贴士'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openV2Onboarding(context),
              ),
            ],
          ),
          const BifuSectionTitle('开源与项目'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(SettingsGlyphs.network, size: 20),
                title: const Text('项目主页（GitHub Pages）'),
                subtitle: const Text(Updater.homepage),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () =>
                    openWebPage(context, Updater.homepage, title: 'Bifu 发布页'),
              ),
              const ListRow(
                leading: GlyphIcon(SettingsGlyphs.about, size: 20),
                title: Text('开源协议'),
                subtitle: Text('AGPL-3.0 / PrismUI (GPL-3.0)'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
