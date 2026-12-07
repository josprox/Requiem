import 'dart:io';

import 'package:cupertino_ui/cupertino_ui.dart' as cupertino_ui;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    as flutter_l10n;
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
    final appTitle = liveEnvironment ? 'Requiem Installer' : 'Requiem Tools';
    final window = WindowManager.instance.getCurrent();
    if (window == null) {
      throw StateError('No se encontró la ventana principal.');
    }
    window
      ..title = appTitle
      ..titleBarStyle = TitleBarStyle.hidden
      ..backgroundColor = Colors.transparent.toNative()
      ..isVisibleInTaskbar = true
      ..setSize(const Size(1280, 720).toNative(), false)
      ..center()
      ..show()
      ..focus();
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
        flutter_l10n.GlobalWidgetsLocalizations.delegate,
        cupertino_ui.GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: S.delegate.supportedLocales,
      theme: RequiemTheme.darkTheme,
      home: startInDesktopToolsMode
          ? const UpdateGate(child: PostInstallScreen())
          : const LandingScreen(),
    );
  }
}
