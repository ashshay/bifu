import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:prism_ui/icons/icons.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';

import '../core/zhihu_links.dart';
import '../data/account_store.dart';
import '../data/custom_images.dart';
import '../data/native_channels.dart';
import '../data/notice_center.dart';
import '../data/notice_notifier.dart';
import '../data/settings.dart';
import '../data/update.dart';
import '../data/update_controller.dart';
import 'chrome.dart';
import 'pages/community_group_page.dart';
import 'pages/discover_page.dart';
import 'pages/follow_page.dart';
import 'pages/home_page.dart';
import 'pages/library_pages.dart';
import 'pages/nav_bar_settings_page.dart';
import 'pages/notice_center_page.dart';
import 'pages/onboarding_page.dart';
import 'pages/people_page.dart';
import 'routes.dart';
import 'widgets/common.dart';
import 'widgets/glyphs.dart';
import 'widgets/remote_image.dart';
import 'widgets/tab_transition.dart';
import 'widgets/update_dialog.dart';

/// 应用主壳：四栏页面（首页 / 关注 / 发现 / 我的）。
///
/// 导航形态跟着窗口走：手机是底部液态玻璃药丸；平板（短边 ≥ 600dp）换成左侧栏，
/// 再够宽（≥ 720dp）就开左右双栏 —— 列表点一条，右栏就地展开详情，不必退出页面。
class BifuShell extends StatefulWidget {
  const BifuShell({super.key});

  @override
  State<BifuShell> createState() => _BifuShellState();
}

class _BifuShellState extends State<BifuShell> with WidgetsBindingObserver {
  BifuNavItem _activeItem = BifuNavItem.home;
  final Set<BifuNavItem> _activatedItems = {BifuNavItem.home};
  AccountStore? _watchedAccounts;
  String? _lastAccountId;
  bool _homeFirstLoadDone = false;
  Completer<void>? _homeFirstLoadCompleter;
  bool _autoUpdateTriggered = false;
  bool _promptsScheduled = false;
  DateTime? _lastBackPressAt;
  String _lastClipboardUrl = '';
  static const _exitConfirmWindow = Duration(seconds: 2);

  /// 平板右栏：详情类页面写进这里，而不是整页盖住左边的列表。
  final DetailPaneController _detailPane = DetailPaneController();

  /// 通知中心：定时拉取、横幅与系统通知都挂在它上面。
  NoticeCenter? _notices;
  StreamSubscription<NoticePayload>? _noticeTapSub;
  StreamSubscription<String>? _deepLinkSub;

  /// 应用内更新下载器：下载在弹窗关掉之后继续跑，下完在这里弹横幅提醒安装。
  UpdateController? _updater;
  UpdatePhase _lastUpdatePhase = UpdatePhase.idle;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // 通知中心起来以后自己排定时拉取，新通知同时接入前台横幅与系统通知栏。
      final center = context.read<NoticeCenter>();
      _notices = center
        ..onHeadsUp = _onHeadsUp
        ..onSystemNotify = _onSystemNotify
        ..onClearSystemNotices = () => unawaited(noticeNotifier.cancel());
      center.bootstrap();
      unawaited(_handleInitialNotificationLaunch());
      unawaited(_startupChecks());
    });
    // 应用内更新下载器：下载完成 / 失败都在这里收口，弹横幅提示安装。
    _updater = context.read<UpdateController>()..addListener(_onUpdateChanged);
    // 点系统通知（前台热启动）与冷启动两条路都交给同一个分发器。
    _noticeTapSub = noticeNotifier.taps.listen((payload) {
      if (mounted) unawaited(_handleNoticePayload(payload));
    });
    // 热启动深链（如 iOS SceneDelegate 收到 zhihu:// 链接）。
    _deepLinkSub = NativeChannels.deepLinks.listen((link) {
      if (mounted && link.isNotEmpty) {
        unawaited(openZhihuUrl(context, link));
      }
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
    // 3. 交流群首次提示与自动更新检查由 _scheduleStartupPrompts 在壳层就绪后
    //    串行触发（欢迎页结束前不弹，避免与欢迎页 / 更新弹窗叠加）。
  }

  /// 更新后首次启动先显示一次软件交流群提示，关闭后再检查更新，避免两个
  /// 弹窗叠在一起。新装用户会等欢迎页结束后再走到这里。
  void _scheduleStartupPrompts() {
    if (_promptsScheduled) return;
    _promptsScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_runStartupPrompts());
    });
  }

  Future<void> _runStartupPrompts() async {
    final settings = context.read<BifuSettings>();
    if (!settings.communityGroupPromptSeen) {
      settings.applyCommunityGroupPromptSeen(true);
      await showCommunityGroupDialog(context);
    }
    if (!mounted) return;
    await _checkAutoUpdate();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final accounts = context.read<AccountStore>();
    if (!identical(_watchedAccounts, accounts)) {
      _watchedAccounts?.removeListener(_onAccountChanged);
      _watchedAccounts = accounts;
      _lastAccountId = accounts.activeAccountId;
      accounts.addListener(_onAccountChanged);
    }
  }

  void _onAccountChanged() {
    final nextId = _watchedAccounts?.activeAccountId;
    if (nextId == _lastAccountId) return;
    _lastAccountId = nextId;
    if (!mounted) return;
    // 切换账号时只重置非当前页签的激活标记，避免后台隐藏页签立即并发拉接口抢占首页带宽。
    setState(() {
      _activatedItems
        ..clear()
        ..add(_activeItem);
    });
  }

  void _onHomeFirstLoadComplete() {
    if (_homeFirstLoadDone) return;
    _homeFirstLoadDone = true;
    final completer = _homeFirstLoadCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
  }

  Future<void> _waitForHomeFirstLoad() {
    if (_homeFirstLoadDone) return Future<void>.value();
    final completer = _homeFirstLoadCompleter ??= Completer<void>();
    return completer.future.timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );
  }

  /// 冷启动后在首页静默检测一次更新；等待推荐流首屏完成（最多 5 秒）后再发请求，
  /// 避免在 iOS `bifu/http` 上与首屏推荐流抢占同一条原生网络通道。
  Future<void> _checkAutoUpdate() async {
    if (_autoUpdateTriggered || !mounted) return;
    _autoUpdateTriggered = true;
    final settings = context.read<BifuSettings>();
    if (!settings.autoCheckUpdate) return;
    await _waitForHomeFirstLoad();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    final result = await Updater.checkForUpdate(settings: settings);
    if (!mounted || !result.shouldPrompt) return;
    // 只在首页本身处于前台顶层时弹窗，避免盖住登录页、详情页或看图页。
    if (_activeItem != BifuNavItem.home) return;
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
    if (action.downloadStarted) {
      // 弹窗里点了「下载并安装」/「后台下载」：下载器自己跑，设置页能看到进度。
      showBifuToast(context, 'v${info.version} 正在后台下载，可在设置 → 更新里查看进度');
    }
    if (action.openPage) {
      await openReleasePage(context, info);
    }
  }

  /// 下载器状态变化：只在「本次会话里下载完的」时候弹横幅，冷启动扫到旧安装包不打扰。
  void _onUpdateChanged() {
    final updater = _updater;
    if (updater == null || !mounted) return;
    final previous = _lastUpdatePhase;
    _lastUpdatePhase = updater.phase;
    if (updater.phase != UpdatePhase.ready) return;
    if (previous != UpdatePhase.downloading &&
        previous != UpdatePhase.verifying &&
        previous != UpdatePhase.paused) {
      return;
    }
    // 弹窗还盖在最上面时不抢镜，用户自己会看到「安装包已就绪」。
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final info = updater.info;
    if (info == null) return;
    BannerHost.maybeOf(context)?.show(
      'Bifu v${info.version} 安装包已下载，点这里安装',
      onTap: () => unawaited(_installDownloadedUpdate()),
    );
  }

  /// 横幅点按：把已经下好的包交给系统安装器，缺权限就带用户去授权页。
  Future<void> _installDownloadedUpdate() async {
    final updater = _updater;
    if (updater == null) return;
    final result = await updater.install();
    if (!mounted) return;
    if (result.isStarted) {
      showBifuToast(context, '已打开系统安装器，按提示完成安装');
      return;
    }
    if (result.needsPermission) {
      final opened = await updater.openInstallPermission();
      if (!mounted) return;
      showBifuToast(
        context,
        opened ? '已打开系统设置：允许 Bifu 安装未知应用后返回，再点一次横幅即可' : '请在系统设置里允许 Bifu 安装未知应用',
        level: BannerLevel.warning,
      );
      return;
    }
    showBifuToast(
      context,
      result.message.isEmpty ? '启动系统安装器失败' : result.message,
      level: BannerLevel.error,
    );
  }

  /// 通知中心拉到新通知：顶部弹一条 prism 横幅，点开进通知中心。
  void _onHeadsUp(List<NoticeItem> fresh) {
    if (!mounted || fresh.isEmpty) return;
    // 只在主界面（没有盖着别的页面）上弹，别在图看页、登录页上面挡一层。
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final first = fresh.first;
    final text = fresh.length == 1
        ? '${first.userName} ${first.action}'
        : '${first.userName} ${first.action}，还有 ${fresh.length - 1} 条新通知';
    BannerHost.maybeOf(context)?.show(
      text,
      onTap: () {
        if (mounted) unawaited(openNoticeCenter(context));
      },
    );
  }

  /// 通知中心拉到新通知且开着系统通知：推到通知栏（后台任务也会走同一条路）。
  void _onSystemNotify(List<NoticeItem> fresh) {
    if (!mounted || fresh.isEmpty) return;
    unawaited(
      noticeNotifier.showNotices(
        fresh,
        accent: context.colorScheme.primary,
        requestPermission: false,
      ),
    );
  }

  Future<void> _handleInitialNotificationLaunch() async {
    final payload = await noticeNotifier.consumeLaunchPayload();
    if (payload != null && mounted) {
      await _handleNoticePayload(payload);
    }
  }

  Future<void> _handleNoticePayload(NoticePayload payload) async {
    if (!mounted) return;
    if (payload.noticeId.isNotEmpty) {
      _notices?.markSeen(payload.noticeId);
    }
    if (payload.isUrl) {
      // 先回一次通知中心的数据，点进来的那条要能看到最新的未读。
      unawaited(_notices?.reloadFromStorage() ?? Future<void>.value());
      await openZhihuUrl(context, payload.url);
      return;
    }
    await openNoticeCenter(context);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    _notices?.setForeground(resumed);
    if (resumed) {
      unawaited(_checkClipboardLink());
    }
  }

  Future<void> _checkClipboardLink() async {
    if (!mounted) return;
    final settings = context.read<BifuSettings?>();
    if (settings == null || !settings.clipboardLinkDetect) return;
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final text = data?.text ?? '';
      final url = extractFirstZhihuUrl(text);
      if (url == null || url.isEmpty || url == _lastClipboardUrl) return;
      if (resolveZhihuLink(url) == null) return;
      _lastClipboardUrl = url;
      if (!mounted) return;
      final open = await showBifuConfirm(
        context,
        title: '检测到知乎链接',
        message: url,
        confirmText: '打开链接',
        cancelText: '忽略',
      );
      if (open == true && mounted) {
        unawaited(openZhihuUrl(context, url));
      }
    } on Object {
      // 剪贴板读取失败时静默忽略
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _watchedAccounts?.removeListener(_onAccountChanged);
    final completer = _homeFirstLoadCompleter;
    if (completer != null && !completer.isCompleted) {
      completer.complete();
    }
    _noticeTapSub?.cancel();
    _deepLinkSub?.cancel();
    _updater?.removeListener(_onUpdateChanged);
    _detailPane.dispose();
    if (_notices?.onHeadsUp == _onHeadsUp) _notices?.onHeadsUp = null;
    if (_notices?.onSystemNotify == _onSystemNotify) {
      _notices?.onSystemNotify = null;
    }
    _notices?.onClearSystemNotices = null;
    super.dispose();
  }

  void _onDockSelected(int index, List<BifuNavItem> navItems) {
    final item = navItems[index.clamp(0, navItems.length - 1)];
    context.read<ChromeController>().setHidden(false);
    setState(() {
      _activeItem = item;
      _activatedItems.add(item);
    });
  }

  /// 单击已选中的当前格：首页回顶（已在顶部时刷新）；发现页展开并聚焦搜索框。
  void _onNavReselected(int index, List<BifuNavItem> navItems) {
    final item = navItems[index.clamp(0, navItems.length - 1)];
    final chrome = context.read<ChromeController>();
    if (item == BifuNavItem.home) {
      chrome.setHidden(false);
      chrome.requestHomeTop();
    } else if (item == BifuNavItem.discover) {
      chrome.setHidden(false);
      chrome.requestDiscoverSearch();
    }
  }

  /// 双击首页格回顶刷新首页；双击发现格展开并聚焦搜索框；其余格只做切页（与改版前一致）。
  void _onNavDoubleTap(int index, List<BifuNavItem> navItems) {
    final item = navItems[index.clamp(0, navItems.length - 1)];
    final chrome = context.read<ChromeController>();
    chrome.setHidden(false);
    if (_activeItem != item || !_activatedItems.contains(item)) {
      setState(() {
        _activeItem = item;
        _activatedItems.add(item);
      });
    }
    if (item == BifuNavItem.home) {
      chrome.requestHomeRefresh();
    } else if (item == BifuNavItem.discover) {
      chrome.requestDiscoverSearch();
    }
  }

  /// 长按「我的」快速切账号。
  void _onNavLongPress(int index, List<BifuNavItem> navItems) {
    if (navItems[index.clamp(0, navItems.length - 1)] != BifuNavItem.me) {
      return;
    }
    if (!context.read<BifuSettings>().quickSwitchAccount) return;
    if (!context.read<AccountStore>().isLoggedIn) return;
    if (mounted) unawaited(_quickSwitchAccount());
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

  @override
  Widget build(BuildContext context) {
    // 仅订阅壳层真正关心的标量字段，避免滚动显隐底栏或无关设置/Cookie 更新重建整棵四栏页面树。
    final (
      :activeAccountId,
      :isLoggedIn,
      :selfToken,
      :displayName,
      :avatarUrl,
    ) = context
        .select<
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
    final (
      :uiStyle,
      :v2WelcomeShown,
      :profileTabAvatar,
      :navItems,
      :glassStyle,
      :dockStyle,
      :autoHideBottomBar,
      :backdrop,
      :tintSelection,
    ) = context
        .select<
          BifuSettings,
          ({
            UiStyle uiStyle,
            bool v2WelcomeShown,
            bool profileTabAvatar,
            List<BifuNavItem> navItems,
            NavigationDockGlassStyle glassStyle,
            NavigationDockStyle dockStyle,
            bool autoHideBottomBar,
            bool backdrop,
            bool tintSelection,
          })
        >(
          (s) => (
            uiStyle: s.uiStyle,
            v2WelcomeShown: s.v2WelcomeShown,
            profileTabAvatar: s.profileTabAvatar,
            navItems: s.navBarItems,
            glassStyle: s.navigationDockGlassStyle,
            dockStyle: s.navigationDockStyle,
            autoHideBottomBar: s.bottomBarHidesOnScroll,
            backdrop: storedImageExists(s.backgroundImagePath),
            tintSelection:
                s.glassEnabled && s.dockGlassStyle == DockGlassPreset.crystal,
          ),
        );
    if (!v2WelcomeShown) {
      return const OnboardingPage();
    }
    _scheduleStartupPrompts();
    final isM3 = uiStyle == UiStyle.material3;
    final disabled = context.disableAnimations;
    final dockAvatar = profileTabAvatar && isLoggedIn ? avatarUrl : '';
    final foundIndex = navItems.indexOf(_activeItem);
    final activeIndex = foundIndex >= 0 ? foundIndex : 0;
    final effectiveItem = navItems[activeIndex];
    _activatedItems.add(effectiveItem);

    Widget buildTabPage(BifuNavItem item) {
      if (!_activatedItems.contains(item)) return const SizedBox.shrink();
      return switch (item) {
        BifuNavItem.home => HomePage(
          key: ValueKey('home-${activeAccountId ?? 'guest'}'),
          onFirstLoadComplete: _onHomeFirstLoadComplete,
        ),
        BifuNavItem.follow => FollowPage(
          key: ValueKey('follow-${activeAccountId ?? 'guest'}'),
        ),
        BifuNavItem.discover => const DiscoverPage(showBack: false),
        BifuNavItem.notice => NoticeCenterPage(
          key: ValueKey('notice-${activeAccountId ?? 'guest'}'),
          showBack: false,
        ),
        BifuNavItem.history => HistoryPage(
          key: ValueKey('history-${activeAccountId ?? 'guest'}'),
          showBack: false,
        ),
        BifuNavItem.collections =>
          isLoggedIn && selfToken.isNotEmpty
              ? CollectionsPage(
                  key: ValueKey('collections-$selfToken'),
                  tokenOrId: selfToken,
                  showBack: false,
                )
              : const _GuestCollectionsPage(),
        BifuNavItem.me =>
          isLoggedIn && selfToken.isNotEmpty
              ? PeoplePage(
                  key: ValueKey('me-$selfToken'),
                  tokenOrId: selfToken,
                  initialName: displayName,
                  showBack: false,
                )
              : const _GuestMePage(),
      };
    }

    final pages = <Widget>[for (final item in navItems) buildTabPage(item)];
    final tabs = TabCrossFadeHost(index: activeIndex, children: pages);
    // 宽屏（短边 ≥ 600dp 且 ≥ 720dp 宽）把详情放进右栏；手机形态这个分支不存在。
    final twoPane = context.canShowTwoPane;
    final noticeUnread = context.select<NoticeCenter, int>(
      (c) => c.unreadCount,
    );
    final noticeBadge = noticeUnread <= 0
        ? null
        : (noticeUnread > 99 ? '99+' : '$noticeUnread');
    final railLeadingActions = <SidebarAction>[
      SidebarAction(
        tooltip: isLoggedIn
            ? (displayName.isNotEmpty ? displayName : '我的')
            : '登录知乎',
        label: isLoggedIn
            ? (displayName.isNotEmpty ? displayName : '我的')
            : '登录知乎',
        glyph: BifuGlyphs.person,
        icon: isLoggedIn && avatarUrl.isNotEmpty
            ? Avatar(url: avatarUrl, size: 30)
            : null,
        onTap: () {
          final meIdx = navItems.indexOf(BifuNavItem.me);
          if (isLoggedIn && meIdx >= 0) {
            _onDockSelected(meIdx, navItems);
          } else if (isLoggedIn && selfToken.isNotEmpty) {
            unawaited(
              openPeople(
                context,
                tokenOrId: selfToken,
                initialName: displayName,
              ),
            );
          } else {
            unawaited(openLogin(context));
          }
        },
        onLongPress: isLoggedIn
            ? () {
                if (!context.read<BifuSettings>().quickSwitchAccount) return;
                if (mounted) unawaited(_quickSwitchAccount());
              }
            : null,
      ),
      SidebarAction(
        tooltip: '通知中心',
        glyph: BifuGlyphs.bell,
        badge: noticeBadge,
        onTap: () => unawaited(openNoticeCenter(context)),
      ),
      SidebarAction(
        tooltip: '搜索',
        glyph: BifuGlyphs.search,
        onTap: () => unawaited(openSearch(context)),
      ),
    ];
    return ListenableBuilder(
      listenable: _detailPane,
      builder: (context, child) {
        final hasDetail = twoPane && _detailPane.hasContent;
        return PopScope(
          // 双栏时先让右栏退：右栏自己的页面栈 → 清空右栏 → 才轮到根路由/退出。
          // 根路由退出前启用 2 秒内二次返回确认，防止误触直接退到桌面。
          canPop: false,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (hasDetail) {
              _detailPane.handleBack();
              return;
            }
            final now = DateTime.now();
            final last = _lastBackPressAt;
            if (last != null && now.difference(last) <= _exitConfirmWindow) {
              _lastBackPressAt = null;
              unawaited(SystemNavigator.pop());
              return;
            }
            _lastBackPressAt = now;
            showBifuToast(context, '再按一次退出 Bifu');
          },
          child: child!,
        );
      },
      child: Surface(
        // 背景图模式下壳层本身不再铺一层页面底色：页面只叠一层半透明表面，
        // 否则壳层 + 页面两层叠起来背景图几乎透不出来。
        color: backdrop
            ? const Color(0x00000000)
            : SurfaceLevel.page.colorOf(context.colorScheme, m3: isM3),
        child: AdaptiveShellScaffold(
          body: buildShellContent(
            twoPane: twoPane,
            pane: _detailPane,
            master: tabs,
          ),
          destinations: [
            for (final item in navItems)
              NavigationDockDestination(
                glyph: NavBarSettingsPage.glyphOf(item),
                label: item.label,
                badge: item == BifuNavItem.notice ? noticeBadge : null,
                icon: item == BifuNavItem.me && dockAvatar.isNotEmpty
                    ? Avatar(url: dockAvatar, size: 28)
                    : null,
              ),
          ],
          selectedIndex: activeIndex,
          onSelected: (i) => _onDockSelected(i, navItems),
          // 单击当前「首页」回顶、双击回顶刷新、长按「我的」切账号：底栏与侧栏共用同一套探针。
          onReselected: (i) => _onNavReselected(i, navItems),
          onDoubleTap: (i) => _onNavDoubleTap(i, navItems),
          onLongPress: (i) => _onNavLongPress(i, navItems),
          railLeadingActions: railLeadingActions,
          // 双栏时两栏各自够窄，再把整对框进 840 的内容列只会浪费平板给的空间。
          capped: !twoPane,
          tintSelection: tintSelection,
          glassStyle: glassStyle,
          dockStyle: dockStyle,
          // 滚动隐藏只对底栏有意义：侧栏收起来等于把导航收没了。
          dockWrapper: (context, dock) => Selector<ChromeController, bool>(
            selector: (_, chrome) => chrome.hidden,
            child: dock,
            builder: (_, hidden, child) {
              final hide = hidden && autoHideBottomBar;
              return IgnorePointer(
                ignoring: hide,
                child: BifuSlideHidden(
                  hidden: hide,
                  offset: const Offset(0, 1),
                  duration: disabled
                      ? Duration.zero
                      : const Duration(milliseconds: 220),
                  curve: Curves.easeOutCubic,
                  child: isM3
                      ? child!
                      : AnimatedLiquidGlassFade(
                          opacity: hide ? 0 : 1,
                          duration: disabled
                              ? Duration.zero
                              : const Duration(milliseconds: 160),
                          child: child!,
                        ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 壳层内容的组合：手机只有主格；平板把主格与右栏拼成两栏。
///
/// 单独抽出来是为了平板回归测试能直接复用同一份装配 —— 测试里再抄一遍双栏
/// 结构，抄出来的东西和真机跑的不是一回事，断言也就没意义了。
Widget buildShellContent({
  required bool twoPane,
  required DetailPaneController pane,
  required Widget master,
}) {
  if (!twoPane) return master;
  return DetailPaneScope(
    controller: pane,
    child: TwoPaneScaffold(
      master: master,
      detail: DetailPane(
        controller: pane,
        placeholder: const _DetailPlaceholder(),
      ),
    ),
  );
}

/// 双栏右栏还空着时的占位：告诉人点左边就行，不用找「返回」。
class _DetailPlaceholder extends StatelessWidget {
  const _DetailPlaceholder();

  @override
  Widget build(BuildContext context) {
    final scheme = context.colorScheme;
    final muted = scheme.onSurfaceVariant.withValues(alpha: 0.6);
    return ColoredBox(
      color: SurfaceLevel.page.colorOf(scheme, m3: context.isM3),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            GlyphIcon(BifuGlyphs.newspaper, size: 40, color: muted),
            const SizedBox(height: 12),
            Text(
              '从左边的列表里点一条看详情',
              style: AppTextStyle.subheadline
                  .of(context)
                  .copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _GuestCollectionsPage extends StatelessWidget {
  const _GuestCollectionsPage();

  @override
  Widget build(BuildContext context) {
    return BifuPage(
      title: '收藏夹',
      showBack: false,
      body: BifuEmpty(
        title: '登录后查看收藏夹',
        message: '收藏的回答、文章和想法会按收藏夹分类整理在这里',
        icon: BifuGlyphs.bookmark,
        action: FilledButton(
          onPressed: () => openLogin(context),
          child: const Text('登录知乎'),
        ),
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
                    style: AppTextStyle.title3
                        .of(context)
                        .copyWith(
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
