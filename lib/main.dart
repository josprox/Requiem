import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:window_manager/window_manager.dart';
import 'package:provider/provider.dart';
import 'generated/l10n.dart';
import 'core/theme.dart';
import 'ui/screens/landing_screen.dart';
import 'ui/screens/post_install_screen.dart';
import 'ui/widgets/update_gate.dart';
import 'services/main_controller.dart';

bool isRequiemLiveEnvironment({
  bool? linux,
  bool Function(String path)? directoryExists,
}) {
  if (!(linux ?? Platform.isLinux)) return false;
  final exists = directoryExists ?? (path) => Directory(path).existsSync();
  return exists('/run/live/medium') || exists('/run/live');
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final liveEnvironment = isRequiemLiveEnvironment();

  try {
    // Initialize window manager
    await windowManager.ensureInitialized();

    final appTitle = liveEnvironment ? 'Requiem Installer' : 'Requiem Tools';

    WindowOptions windowOptions = WindowOptions(
      size: const Size(1280, 720),
      center: true,
      backgroundColor: Colors.transparent,
      skipTaskbar: false,
      titleBarStyle: TitleBarStyle.hidden,
      title: appTitle,
    );

    windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
  } catch (e) {
    debugPrint('Failed to initialize window_manager: $e');
  }

  runApp(
    ChangeNotifierProvider(
      create: (_) => MainController(),
      child: RequiemApp(startInDesktopToolsMode: !liveEnvironment),
    ),
  );
}

class RequiemApp extends StatelessWidget {
  final bool startInDesktopToolsMode;
  const RequiemApp({super.key, this.startInDesktopToolsMode = false});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      onGenerateTitle: (context) => startInDesktopToolsMode
          ? S.of(context).appTitleTools
          : S.of(context).appTitleInstaller,
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: S.delegate.supportedLocales,
      theme: RequiemTheme.darkTheme,
      home: startInDesktopToolsMode
          ? const UpdateGate(child: PostInstallScreen())
          : const LandingScreen(),
    );
  }
}
