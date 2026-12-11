import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:webtoon_reader/screens/lock_screen.dart';
import 'package:webtoon_reader/screens/login_screen.dart';
import 'package:webtoon_reader/services/lock_service.dart';
import 'package:webtoon_reader/services/supabase_sync_service.dart';
import 'package:webtoon_reader/services/theme_mode_service.dart';
import 'package:webtoon_reader/theme/app_theme.dart';
import 'package:webtoon_reader/webtoon_app.dart';

import 'services/cloud_client.dart';
import 'services/update_service.dart';
import 'utils/app_version.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppVersion.load();
  unawaited(_clearOldNotifications());

  final client = await CloudClient.instance.open();
  if (client != null) {
    await SupabaseSyncService.instance.attach(client);
  }

  runApp(const KkdApp());
}

/// 예전 절제 기능이 예약해 둔 단식·복약 알림을 한 번만 지웁니다.
Future<void> _clearOldNotifications() async {
  const doneKey = 'old_discipline_notifications_cleared_v1';
  try {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(doneKey) == true) return;
    final plugin = FlutterLocalNotificationsPlugin();
    await plugin.initialize(
      settings: const InitializationSettings(
        android: AndroidInitializationSettings('@mipmap/ic_launcher'),
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ),
      ),
    );
    await plugin.cancelAll();
    await prefs.setBool(doneKey, true);
  } catch (e) {
    debugPrint('clear notifications: $e');
  }
}

class KkdApp extends StatefulWidget {
  const KkdApp({super.key});

  @override
  State<KkdApp> createState() => _KkdAppState();
}

class _KkdAppState extends State<KkdApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  StreamSubscription<AuthState>? _authSub;
  late bool _loggedIn;
  bool _updateChecked = false;

  @override
  void initState() {
    super.initState();
    final cloud = SupabaseSyncService.instance;
    _loggedIn = cloud.isLoggedIn;
    // 세션이 갱신될 때마다 다시 그리면 진행 중인 Face ID 창이 끊깁니다.
    // 로그인 여부가 실제로 바뀔 때만 다시 그립니다.
    _authSub = cloud.authStateChanges.listen((_) {
      final loggedIn = SupabaseSyncService.instance.isLoggedIn;
      if (!mounted || loggedIn == _loggedIn) return;
      setState(() => _loggedIn = loggedIn);
    });
    ThemeModeService.instance.addListener(_onTheme);
  }

  @override
  void dispose() {
    _authSub?.cancel();
    ThemeModeService.instance.removeListener(_onTheme);
    super.dispose();
  }

  void _onTheme() {
    if (mounted) setState(() {});
  }

  Future<void> _onLoggedIn() async {
    if (!mounted) return;
    setState(() => _loggedIn = SupabaseSyncService.instance.isLoggedIn);
  }

  Future<void> _checkUpdate() async {
    if (_updateChecked) return;
    _updateChecked = true;
    final info = await UpdateService.checkForUpdate();
    final context = _navigatorKey.currentContext;
    if (info == null || context == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: !info.force,
      builder: (context) => AlertDialog(
        title: Text('새 버전 ${info.latestVersion}'),
        content: info.message.isEmpty ? null : Text(info.message),
        actions: [
          if (!info.force)
            TextButton(
              onPressed: () {
                unawaited(UpdateService.dismiss(info));
                Navigator.pop(context);
              },
              child: const Text('나중에'),
            ),
          FilledButton(
            onPressed: () => UpdateService.openUpdate(info),
            child: const Text('업데이트'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final Widget home;
    if (!_loggedIn) {
      home = LoginScreen(onLoggedIn: _onLoggedIn);
    } else {
      home = ListenableBuilder(
        listenable: LockService.instance,
        builder: (context, _) {
          final lock = LockService.instance;
          if (!lock.isLocked) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => unawaited(_checkUpdate()),
            );
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              lock.isLocked ? const LockScreen() : const WebtoonApp(),
              if (lock.privacyShieldVisible)
                ColoredBox(
                  color: Colors.black,
                  child: Center(
                    child: Icon(
                      Icons.lock_rounded,
                      color: Colors.white.withValues(alpha: 0.8),
                      size: 42,
                    ),
                  ),
                ),
            ],
          );
        },
      );
    }

    return MaterialApp(
      title: 'kkd',
      navigatorKey: _navigatorKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: ThemeModeService.instance.mode,
      home: home,
    );
  }
}
