import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:webtoon_reader/config/supabase_config.dart';

/// 만화 Supabase(kkd개인) 클라이언트를 엽니다.
///
/// 세션 키는 예전 앱과 같은 `sb-<project-ref>-auth-token` 이라
/// 업데이트해도 로그인이 유지됩니다.
class CloudClient with WidgetsBindingObserver {
  CloudClient._();
  static final instance = CloudClient._();

  SupabaseClient? client;

  static String _sessionKey(String url) {
    final ref = Uri.parse(url).host.split('.').first;
    return 'sb-$ref-auth-token';
  }

  Future<SupabaseClient?> open() async {
    if (client != null) return client;
    try {
      final storage = SharedPreferencesLocalStorage(
        persistSessionKey: _sessionKey(SupabaseConfig.url),
      );
      await storage.initialize();
      final opened = SupabaseClient(
        SupabaseConfig.url,
        SupabaseConfig.publishableKey,
        authOptions: FlutterAuthClientOptions(
          localStorage: storage,
          pkceAsyncStorage: SharedPreferencesGotrueAsyncStorage(),
        ),
      );
      opened.auth.onAuthStateChange.listen(
        (data) {
          final session = data.session;
          if (session != null) {
            storage.persistSession(jsonEncode(session.toJson()));
          } else if (data.event == AuthChangeEvent.signedOut) {
            storage.removePersistedSession();
          }
        },
        onError: (Object error, StackTrace stackTrace) {
          debugPrint('auth stream: $error\n$stackTrace');
        },
      );
      final persisted = await storage.accessToken();
      if (persisted != null && persisted.isNotEmpty) {
        try {
          await opened.auth.setInitialSession(persisted);
        } catch (e, st) {
          debugPrint('setInitialSession: $e\n$st');
        }
        try {
          await opened.auth.recoverSession(persisted);
        } catch (e, st) {
          debugPrint('recoverSession: $e\n$st');
        }
      }
      client = opened;
      WidgetsBinding.instance.addObserver(this);
      return opened;
    } catch (e, st) {
      debugPrint('Supabase client failed: $e\n$st');
      return null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      client?.auth.startAutoRefresh();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      client?.auth.stopAutoRefresh();
    }
  }
}
