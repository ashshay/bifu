import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../data/account_store.dart';
import '../data/native_channels.dart';
import '../data/settings.dart';
import '../data/update.dart';
import 'chrome.dart';
import 'pages/discover_page.dart';
import 'pages/follow_page.dart';
import 'pages/home_page.dart';
import 'pages/people_page.dart';
import 'routes.dart';
import 'widgets/common.dart';
import 'widgets/glyphs.dart';
import 'widgets/remote_image.dart';
import 'widgets/update_dialog.dart';

/// 应用主壳：四栏页面（首页 / 关注 / 发现 / 我的）+ Prism 液态玻璃悬浮底栏。
class BifuShell extends StatefulWidget {
  const BifuShell({super.key});

  @override
  State<BifuShell> createState() => _BifuShellState();
}

class _BifuShellState extends State<BifuShell> {
  int _index = 0;
  final GlobalKey _dockKey = GlobalKey();
  DateTime? _lastHomeTapAt;
  Timer? _longPressTimer;
  Offset? _pressStart;
  bool _autoUpdateTriggered = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_startupChecks());
    });
  }

  Future<void> _startupChecks() async {
    if (!mounted) return;
    // 1. 启动预刷新即将过期的移动端 RefreshToken（仅剩不足 1 天时发 1 次请求，否则 0 请求）
    final accounts = context.read<AccountStore>();
    if (accounts.session.hasMobileRefreshCredential) {
      unawaited(accounts.refreshCredentials(force: false));
    }
    // 2. 处理冷启动 DeepLink
    final link = await NativeChannels.consumeInitialDeepLink();
    if (link != null && link.isNotEmpty && mounted) {
      unawaited(openZhihuUrl(context, link));
    }
    // 3. 首页静默自动检测 GitHub Releases 新版本（6 小时 ETag 节流，有新版且未跳过时弹窗）
    if (mounted) {
      unawaited(_checkAutoUpdate());
    }
  }

  /// 冷启动后在首页静默检测一次更新；有新版本且未勾选「不再提醒」时弹出更新窗口。
  Future<void> _checkAutoUpdate() async {
    if (_autoUpdateTriggered || !mounted) return;
    _autoUpdateTriggered = true;
    final settings = context.read<BifuSettings>();
    if (!settings.autoCheckUpdate) return;
    await Future<void>.delayed(const Duration(milliseconds: 600));
    if (!mounted) return;
    final result = await Updater.checkForUpdate(settings: settings);
    if (!mounted || !result.shouldPrompt) return;
    // 只在首页本身处于前台顶层时弹窗，避免盖住登录页、详情页或看图页。
    if (_index != 0) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final info = result.update!;
    final action = await showUpdateDialog(
      context,
      info,
      currentVersion: result.currentVersion,
      showDontRemind: true,
    );
    if (!mounted) return;
    if (action.dontRemind) {
      settings.applySkippedUpdate(info.version);
    }
    if (action.update) {
      await openReleasePage(context, info);
    }
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  void _onDockSelected(int index) {
    context.read<ChromeController>().setHidden(false);
    setState(() => _index = index);
  }

  void _handleDockPointerDown(PointerDownEvent event) {
    _cancelLongPress();
    final box = _dockKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    _pressStart = event.position;
    if (_dockIndexAt(box.globalToLocal(event.position), box.size) != 3) return;
    if (!context.read<BifuSettings>().quickSwitchAccount) return;
    if (!context.read<AccountStore>().isLoggedIn) return;
    _longPressTimer = Timer(const Duration(milliseconds: 480), () {
      _longPressTimer = null;
      _pressStart = null;
      if (mounted) unawaited(_quickSwitchAccount());
    });
  }

  void _handleDockPointerMove(PointerMoveEvent event) {
    final start = _pressStart;
    if (start == null) return;
    if ((event.position - start).distance > 12) _cancelLongPress();
  }

  void _cancelLongPress() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _pressStart = null;
  }

  void _handleDockPointerUp(PointerUpEvent event) {
    _cancelLongPress();
    final box = _dockKey.currentContext?.findRenderObject();
    if (box is! RenderBox) return;
    if (_dockIndexAt(box.globalToLocal(event.position), box.size) != 0) {
      _lastHomeTapAt = null;
      return;
    }
    final now = DateTime.now();
    final last = _lastHomeTapAt;
    if (last != null &&
        now.difference(last) <= const Duration(milliseconds: 320)) {
      _lastHomeTapAt = null;
      final chrome = context.read<ChromeController>();
      chrome.setHidden(false);
      if (_index != 0) setState(() => _index = 0);
      chrome.requestHomeRefresh();
    } else {
      _lastHomeTapAt = now;
    }
  }

  Future<void> _quickSwitchAccount() async {
    final store = context.read<AccountStore>();
    final list = store.accounts;
    if (list.length < 2) {
      showBifuToast(context, '只有一个账号，可在「设置 → 账号」添加更多账号');
      return;
    }
    HapticFeedback.mediumImpact();
    final activeId = store.activeAccountId;
    final picked = await showBifuChoices<String>(
      context,
      title: '快速切换账号',
      choices: [
        for (final acc in list)
          BifuChoice(
            value: acc.id,
            label: acc.session.displayName,
            subtitle: acc.id == activeId ? '当前账号' : acc.id,
            leading: Avatar(
              url: acc.session.profile?.avatarUrl ?? '',
              size: 28,
            ),
            selected: acc.id == activeId,
          ),
      ],
    );
    if (picked == null || picked == activeId || !mounted) return;
    await store.switchAccount(picked);
    if (mounted) {
      showBifuToast(context, '已切换到 ${store.session.displayName}');
    }
  }

  int _dockIndexAt(Offset local, Size size) {
    const count = 4;
    const edge = 21.0;
    const barPadding = 4.0;
    const maxBar = 360.0;
    const minLens = 84.0;
    final barWidth = math.min(size.width - edge * 2, maxBar);
    final barLeft = (size.width - barWidth) / 2;
    final span = barWidth - barPadding * 2;
    final pitch = (span - barPadding * 2) / count;
    final double itemWidth;
    final double inset;
    if (pitch + barPadding * 2 >= minLens) {
      itemWidth = pitch;
      inset = barPadding;
    } else {
      final lens = math.min(minLens, span);
      itemWidth = (span - lens) / (count - 1);
      inset = (lens - itemWidth) / 2;
    }
    final x = local.dx - barLeft - barPadding - inset;
    if (x < 0) return -1;
    return (x / itemWidth).floor().clamp(0, count - 1);
  }

  @override
  Widget build(BuildContext context) {
    // 仅订阅壳层真正关心的标量字段，避免滚动显隐底栏或无关设置/Cookie 更新重建整棵四栏页面树。
    final (:activeAccountId, :isLoggedIn, :selfToken, :displayName, :avatarUrl) =
        context.select<
          AccountStore,
          ({
            String? activeAccountId,
            bool isLoggedIn,
            String selfToken,
            String displayName,
            String avatarUrl,
          })
        >((accounts) {
          final profile = accounts.session.profile;
          final token = profile?.urlToken.isNotEmpty == true
              ? profile!.urlToken
              : profile?.id ?? '';
          return (
            activeAccountId: accounts.activeAccountId,
            isLoggedIn: accounts.isLoggedIn,
            selfToken: token,
            displayName: accounts.session.displayName,
            avatarUrl: profile?.avatarUrl ?? '',
          );
        });
    final (:profileTabAvatar, :blurEffects, :dockGlassStyle, :glassStyle) =
        context.select<
          BifuSettings,
          ({
            bool profileTabAvatar,
            bool blurEffects,
            DockGlassPreset dockGlassStyle,
            NavigationDockGlassStyle glassStyle,
          })
        >(
          (s) => (
            profileTabAvatar: s.profileTabAvatar,
            blurEffects: s.blurEffects,
            dockGlassStyle: s.dockGlassStyle,
            glassStyle: s.navigationDockGlassStyle,
          ),
        );
    final dockAvatar = profileTabAvatar && isLoggedIn ? avatarUrl : '';

    final pages = <Widget>[
      HomePage(key: ValueKey('home-${activeAccountId ?? 'guest'}')),
      FollowPage(key: ValueKey('follow-${activeAccountId ?? 'guest'}')),
      const DiscoverPage(showBack: false),
      isLoggedIn && selfToken.isNotEmpty
          ? PeoplePage(
              key: ValueKey('me-$selfToken'),
              tokenOrId: selfToken,
              initialName: displayName,
              showBack: false,
            )
          : const _GuestMePage(),
    ];

    final dock = Listener(
      onPointerDown: _handleDockPointerDown,
      onPointerMove: _handleDockPointerMove,
      onPointerUp: _handleDockPointerUp,
      onPointerCancel: (_) => _cancelLongPress(),
      child: NavigationDock(
        key: _dockKey,
        destinations: [
          const NavigationDockDestination(
            glyph: BifuGlyphs.home,
            label: '首页',
          ),
          const NavigationDockDestination(
            glyph: BifuGlyphs.follow,
            label: '关注',
          ),
          const NavigationDockDestination(
            glyph: BifuGlyphs.explore,
            label: '发现',
          ),
          NavigationDockDestination(
            glyph: BifuGlyphs.person,
            label: '我的',
            icon: dockAvatar.isEmpty ? null : Avatar(url: dockAvatar, size: 28),
          ),
        ],
        selectedIndex: _index,
        onSelected: _onDockSelected,
        tintSelection:
            blurEffects && dockGlassStyle == DockGlassPreset.crystal,
        glassStyle: glassStyle,
      ),
    );

    return Surface(
      color: SurfaceLevel.page.colorOf(context.colorScheme),
      child: Stack(
        children: [
          Positioned.fill(
            child: BottomInsetScope(
              inset: NavigationDock.insetOf(context),
              child: IndexedStack(index: _index, children: pages),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Selector<ChromeController, bool>(
              selector: (_, chrome) => chrome.hidden,
              child: dock,
              builder: (_, hidden, child) => IgnorePointer(
                ignoring: hidden,
                child: AnimatedSlide(
                  offset: hidden ? const Offset(0, 1) : Offset.zero,
                  duration: const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: AnimatedLiquidGlassFade(
                    opacity: hidden ? 0 : 1,
                    duration: const Duration(milliseconds: 160),
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _GuestMePage extends StatelessWidget {
  const _GuestMePage();

  @override
  Widget build(BuildContext context) {
    return PrismScaffold(
      bar: BifuAppBar(
        title: Text(
          '我的',
          style: AppTextStyle.title2.of(context, emphasized: true),
        ),
        actions: [
          IconButton(
            onPressed: () => openSettings(context),
            tooltip: '设置',
            icon: const GlyphIcon(BifuGlyphs.wrench, size: 20),
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.only(
          top: pageTopInset(context) + 12,
          bottom: pageBottomInset(context),
        ),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: BifuCard(
              child: Column(
                children: [
                  const SizedBox(height: 8),
                  GlyphIcon(
                    BifuGlyphs.person,
                    size: 42,
                    color: context.colorScheme.primary,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    '欢迎使用 Bifu',
                    style: AppTextStyle.title3.of(context).copyWith(
                      fontWeight: FontWeightScope.resolve(
                        context,
                        FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '无广告、去盐选、支持手机验证码 / 扫码 / 网页 / Cookie 多种登录与自动续期',
                    textAlign: TextAlign.center,
                    style: AppTextStyle.footnote
                        .of(context)
                        .copyWith(color: context.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: 180,
                    child: FilledButton(
                      onPressed: () => openLogin(context),
                      child: const Text('登录知乎'),
                    ),
                  ),
                  const SizedBox(height: 6),
                ],
              ),
            ),
          ),
          const BifuSectionTitle('本地功能'),
          BifuSettingsGroup(
            children: [
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.clock, size: 19),
                title: const Text('本地浏览历史'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openHistory(context),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.shield, size: 19),
                title: const Text('屏蔽词与内容净化'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openBlocklist(context),
              ),
              BifuListRow(
                leading: const GlyphIcon(BifuGlyphs.wrench, size: 19),
                title: const Text('外观与阅读设置'),
                trailing: const GlyphIcon(Glyphs.chevronForward, size: 16),
                onPressed: () => openSettings(context),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
