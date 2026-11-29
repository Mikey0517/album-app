import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'api/auth_api.dart';
import 'core/api_client.dart';
import 'core/app_accent_controller.dart';
import 'core/app_theme_controller.dart';
import 'core/cache_service.dart';
import 'core/auth_storage.dart';
import 'core/current_user.dart';
import 'core/design/colors.dart';
import 'core/design/text_styles.dart';
import 'core/design/theme.dart';
import 'core/feed_view_settings.dart';
import 'core/network_monitor.dart';
import 'core/page_backdrop_controller.dart';
import 'core/patch/patch_service.dart';
import 'core/server_config.dart';
import 'core/upload_manager.dart';
import 'core/video_orientation.dart';
import 'widgets/app_glass.dart';
import 'widgets/brand_mark.dart';
import 'widgets/stable_view_insets.dart';
import 'features/auth/login_page.dart';
import 'features/hidden/four_finger_pull.dart';
import 'features/hidden/hidden_space_page.dart';
import 'features/home/home_page.dart';
import 'features/update/changelog_dialog.dart';
import 'features/update/force_update_dialog.dart';
import 'features/update/patch_ready_dialog.dart';
import 'features/update/update_center.dart';
import 'features/update/update_service.dart';
import 'features/update/version_tracker.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      statusBarBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarContrastEnforced: false,
    ),
  );

  // 不使用 Android Photo Picker：它会为携带位置信息的照片生成脱敏副本，
  // 可能把小米 Motion Photo 的内嵌视频一并丢掉。传统系统选择器返回原始文件。
  await lockAppPortrait();
  ApiClient.install();

  // 这些初始化互不依赖（都是「读 prefs / 读本地文件 / 装 shader」），
  // 以前一条条 await，冷启动白白多等一截；并行跑，先到的先完成。
  var glassReady = false;
  await Future.wait<void>([
    // 配置崩溃回滚与首帧校验，必须早于 runApp；iOS 上为空实现。
    PatchService.init(),
    ServerConfig.init(),
    AppThemeController.init(),
    AppAccentController.init(),
    // 自定义页面背景：只读回文件路径，文件丢了内部会清 key 回退渐变。
    PageBackdropController.init(),
    // 朋友圈九宫格 / 大屏：默认九宫格，读回用户上次的选择。
    FeedViewSettings.init(),
    // 读回上次没传完的队列：登录态确认后自动续传。
    UploadManager.instance.restore(),
    // 液态玻璃：预编译 5 个 fragment shader，必须早于首帧。老设备上 shader
    // 编译失败时整体退回普通 UI —— 玻璃控件一个都不渲染，而不是画出一片空白。
    LiquidGlassWidgets.initialize().then((_) {
      glassReady = true;
    }).catchError((Object e, StackTrace stack) {
      debugPrint('LiquidGlassWidgets.initialize failed, 回退普通 UI: $e\n$stack');
    }),
  ]);
  runApp(
    glassReady
        // 档位是**静态**的（appGlassRoot → appGlassStaticQuality）：只有平台
        // 压根不支持 shader 时才退回磨砂/不透明，不再按帧耗时自动升降档。
        // 旧版这里传 adaptiveQuality: true，下拉刷新掉几帧就会把 premium 按到
        // standard（回升还要 20 秒），真机上就是「刷一下就退回磨砂」。
        ? appGlassRoot(const AlbumApp())
        : const AlbumApp(),
  );
}

class AlbumApp extends StatefulWidget {
  const AlbumApp({super.key});

  @override
  State<AlbumApp> createState() => _AlbumAppState();
}

class _AlbumAppState extends State<AlbumApp> with WidgetsBindingObserver {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();
  bool? _loggedIn;
  bool _readyForResumeCheck = false;
  Future<bool>? _updateCheckFuture;

  /// [MaterialApp.builder] 那一层（稳定安全区 + 上传状态浮层）。建一次就存下：
  /// 每帧给 MaterialApp 一个新的 builder 会让 Builder 白重建一遍。
  late final Widget Function(BuildContext, Widget?) _chromeBuilder =
      _buildChrome;

  /// 全域外壳：稳定安全区 + 上传浮层，外面再套一层「四指下拉」手势。
  Widget _buildChrome(BuildContext context, Widget? child) {
    return FourFingerPullDetector(
      onTrigger: _openHiddenSpace,
      child: appChromeBuilder(_navigatorKey)(context, child),
    );
  }

  /// 四指下拉进入隐藏空间；同一时间只开一个。
  void _openHiddenSpace() {
    if (HiddenSpacePage.isOpen) return;
    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;
    navigator.push(HiddenSpacePage.route());
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    AppThemeController.mode.addListener(_onThemeChanged);
    AppAccentController.seed.addListener(_onThemeChanged);
    ApiClient.onUnauthorized = _handleUnauthorized;
    // 更新/更新日志对话框需要 Navigator 已经挂载，因此等第一帧结束后再启动。
    WidgetsBinding.instance.addPostFrameCallback((_) => _bootstrap());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    AppThemeController.mode.removeListener(_onThemeChanged);
    AppAccentController.seed.removeListener(_onThemeChanged);
    super.dispose();
  }

  void _onThemeChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didChangePlatformBrightness() {
    if (mounted && AppThemeController.mode.value == AppThemeMode.system) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final uploads = UploadManager.instance;
    if (state == AppLifecycleState.resumed) {
      // 锁屏/切后台期间被系统掐断的上传，回到前台后继续，而不是报失败。
      uploads.setAppActive(true);
      uploads.onAppResumed();
      // 首次启动由 _bootstrap 负责；后台返回时再自动检查一次。
      if (!_readyForResumeCheck || !mounted) return;
      unawaited(_onResumed());
      return;
    }
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      uploads.setAppActive(false);
    }
  }

  Future<void> _onResumed() async {
    await NetworkMonitor.refresh();
    // 用户可能是去「设置」里刚打开了本地网络权限才回来的，此时网络没变、
    // refresh() 会直接返回；这里补一次探测，能回局域网就立刻切回来。
    if (!ServerConfig.isUsingLan) {
      unawaited(ServerConfig.detectActive());
    }
    await _runUpdateCheck();
  }

  /// 启动和后台恢复共用同一次检查，避免重复弹窗。
  Future<bool> _runUpdateCheck() {
    final existing = _updateCheckFuture;
    if (existing != null) return existing;
    final future = _doUpdateCheck();
    _updateCheckFuture = future;
    future.whenComplete(() {
      if (identical(_updateCheckFuture, future)) {
        _updateCheckFuture = null;
      }
    });
    return future;
  }

  Future<bool> _doUpdateCheck() async {
    try {
      // 补丁和 APK 并行查；结论只有一个：能热更新就不拿安装包挡启动。
      final result = await UpdateCenter.check();
      if (!mounted) return false;
      final patch = result.patch;
      if (patch != null) {
        // 补丁下载放后台（局域网一两秒，慢网也不该卡住首屏）。
        unawaited(_applyPatch(patch));
        return false;
      }
      final release = result.release;
      if (release == null) return false;
      final context = _navigatorKey.currentContext;
      if (context == null || !context.mounted) return false;
      // 对话框不可关闭，正常情况下会一直停留到用户安装新版本。
      await showForceUpdateDialog(context, release);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 下载并安装补丁，成功才弹「重启生效」。
  ///
  /// 装不上（原生拒绝、黑名单、校验失败……）时不能一直卡在补丁这条路上：
  /// 立刻退回安装包更新，服务端有新 APK 就弹更新框——否则每次启动都会重试
  /// 同一个装不上的补丁，用户永远拿不到新版本。
  Future<void> _applyPatch(PatchInfo patch) async {
    try {
      final applied = await PatchService.apply(patch);
      if (!mounted) return;
      if (!applied) {
        unawaited(_fallbackToAppUpdate());
        return;
      }
      // context 在 await 之后现取现用，避免跨异步间隙持有。
      final ctx = _navigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      await showPatchReadyDialog(ctx, notes: patch.notes);
    } catch (_) {
      // 热更新失败不应该打扰用户。
    }
  }

  /// 补丁装不上时的兜底：查一次安装包更新，有新版就弹强制更新框。
  Future<void> _fallbackToAppUpdate() async {
    try {
      final release = await UpdateService.check();
      if (release == null || !mounted) return;
      final ctx = _navigatorKey.currentContext;
      if (ctx == null || !ctx.mounted) return;
      await showForceUpdateDialog(ctx, release);
    } catch (_) {
      // 兜底失败也不打扰用户，下次启动再试。
    }
  }

  Future<void> _bootstrap() async {
    if (!mounted) return;

    // 后台整理磁盘：按预算裁剪图片缓存、清掉过期临时文件。
    unawaited(CacheService.trimIfNeeded());

    // 每次冷启动重新探测：用户可能在家里/外面切换了网络。
    await ServerConfig.init();
    await ServerConfig.detectActive();
    await NetworkMonitor.start();
    // 网络恢复后自动补传失败的网络类任务。
    NetworkMonitor.onAvailable = UploadManager.instance.onNetworkRestored;
    if (!mounted) return;
    final navigatorContext = _navigatorKey.currentContext;
    if (navigatorContext == null) {
      await _checkLogin();
      _readyForResumeCheck = true;
      return;
    }

    // 1. 更新检测（补丁优先）：有补丁就后台下载、弹「重启生效」；补丁覆盖
    //    不到时才弹 APK 强制更新。检测失败一律静默，不阻塞启动。
    if (await _runUpdateCheck()) {
      return;
    }

    // 2. 新版本首次运行的更新日志。必须在对话框关闭后才 mark。
    try {
      if (await VersionTracker.isFirstRunOfCurrentVersion()) {
        final info = await PackageInfo.fromPlatform();
        if (mounted && navigatorContext.mounted) {
          await showChangelogDialog(navigatorContext, info.version);
        }
        await VersionTracker.markCurrentVersionRun();
      }
    } catch (_) {
      // 更新日志失败同样不阻塞启动。
    }

    // 3. 登录态恢复。
    await _checkLogin();
    _readyForResumeCheck = true;
  }

  Future<void> _checkLogin() async {
    final token = await AuthStorage.getToken();
    if (token == null) {
      if (mounted) setState(() => _loggedIn = false);
      return;
    }
    try {
      final user = await AuthApi.me();
      await AuthStorage.saveUser(user);
      CurrentUser.notifier.value = user;
      // 登录态有效，继续上次没传完的上传。
      UploadManager.instance.resumeRestored();
      if (mounted) setState(() => _loggedIn = true);
    } catch (_) {
      await AuthStorage.clear();
      CurrentUser.notifier.value = null;
      if (mounted) setState(() => _loggedIn = false);
    }
  }

  Future<void> _handleUnauthorized() async {
    if (!mounted) return;
    CurrentUser.notifier.value = null;
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    if (mounted) setState(() => _loggedIn = false);
  }

  void _handleLoggedIn() {
    if (!mounted) return;
    setState(() => _loggedIn = true);
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    UploadManager.instance.resumeRestored();
  }

  Future<void> _handleLogout() async {
    await AuthStorage.clear();
    CurrentUser.notifier.value = null;
    if (!mounted) return;
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    setState(() => _loggedIn = false);
  }

  @override
  Widget build(BuildContext context) {
    final dark = AppThemeController.isDark();
    AppColors.setDark(dark);
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness:
            dark ? Brightness.light : Brightness.dark,
        systemNavigationBarContrastEnforced: false,
      ),
    );
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: '家庭相册',
      debugShowCheckedModeBanner: false,
      theme: buildAppTheme(dark: dark),
      builder: _chromeBuilder,
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 250),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeInCubic,
        child: _loggedIn == null
            ? const _BootView(key: ValueKey('boot'))
            : _loggedIn!
                ? HomePage(
                    key: const ValueKey('home'),
                    onLogout: _handleLogout,
                  )
                : LoginPage(
                    key: const ValueKey('login'),
                    onLoggedIn: _handleLoggedIn,
                  ),
      ),
    );
  }
}

class _BootView extends StatelessWidget {
  const _BootView({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bgPage,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const _BootBackdrop(),
          Center(
            child: TweenAnimationBuilder<double>(
              tween: Tween<double>(begin: 0, end: 1),
              duration: const Duration(milliseconds: 700),
              curve: Curves.easeOutCubic,
              builder: (context, value, child) {
                return Opacity(
                  opacity: value,
                  child: Transform.translate(
                    offset: Offset(0, 14 * (1 - value)),
                    child: Transform.scale(
                      scale: 0.94 + 0.06 * value,
                      child: child,
                    ),
                  ),
                );
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const BrandMark(size: 88),
                  const SizedBox(height: 24),
                  Text(
                    '家庭相册',
                    style: TextStyle(
                      fontSize: 27,
                      fontWeight: FontWeight.w800,
                      height: 1.2,
                      letterSpacing: -0.4,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('记录生活里的每个瞬间', style: AppText.bodySmall),
                  const SizedBox(height: 32),
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: AppColors.primary.withValues(alpha: 0.85),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    '正在准备…',
                    style: AppText.caption.copyWith(
                      color: AppColors.textTertiary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BootBackdrop extends StatelessWidget {
  const _BootBackdrop();

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned(
            top: -140,
            right: -110,
            child: _SoftOrb(
              size: 360,
              color: const Color(0xFFDDE4FF).withValues(alpha: 0.9),
            ),
          ),
          Positioned(
            bottom: -170,
            left: -130,
            child: _SoftOrb(
              size: 380,
              color: const Color(0xFFFFE8DE).withValues(alpha: 0.8),
            ),
          ),
        ],
      ),
    );
  }
}

class _SoftOrb extends StatelessWidget {
  final double size;
  final Color color;

  const _SoftOrb({required this.size, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: [color, color.withValues(alpha: 0)],
          stops: const [0.2, 1],
        ),
      ),
    );
  }
}
