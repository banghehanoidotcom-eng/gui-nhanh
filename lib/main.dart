import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/app_state.dart';
import 'core/constants.dart';
import 'ui/home_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppState.instance.init();
  runApp(const GuiNhanhApp());
  // Nhận nội dung chia sẻ từ ứng dụng khác (Android) sau khi giao diện đã hiện.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(AppState.instance.startShareListener());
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
