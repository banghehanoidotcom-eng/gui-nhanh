import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/app_state.dart';
import 'core/constants.dart';
import 'core/platform_bridge.dart';
import 'ui/home_page.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppState.instance.init();
  runApp(const GuiNhanhApp());
  // Sau khi giao diện đã hiện: nhận nội dung từ "Chia sẻ" (Android), "Gửi tới" (Windows),
  // "Mở bằng" (macOS) và kéo thả.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(AppState.instance.startShareListener(args));
    unawaited(PlatformBridge.ensureNotificationPermission());
  });
}

class GuiNhanhApp extends StatelessWidget {
  const GuiNhanhApp({super.key});

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF1E88E5), brightness: brightness);
    return ThemeData(colorScheme: scheme);
  }

  @override
  Widget build(BuildContext context) {
    final app = AppState.instance;
    return MaterialApp(
      title: kAppName,
      debugShowCheckedModeBanner: false,
      navigatorKey: app.navigatorKey,
      scaffoldMessengerKey: app.messengerKey,
      locale: const Locale('vi'),
      supportedLocales: const [Locale('vi'), Locale('en')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: ThemeMode.system,
      home: const HomePage(),
    );
  }
}
