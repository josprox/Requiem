import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

import '../../models/post_install_config.dart';
import '../../services/post_install_service.dart';
import '../../services/program_package_service.dart';
import '../../core/localizations.dart';
import '../widgets/glass_backdrop.dart';
import '../widgets/section_header.dart';
import '../widgets/console_panel.dart';
import '../widgets/activation_panel.dart';
import '../widgets/office_panel.dart';
import '../widgets/packages_panel.dart';
import '../widgets/iso_distribution_panel.dart';
import '../widgets/languages_panel.dart';

class PostInstallScreen extends StatefulWidget {
  const PostInstallScreen({super.key});

  @override
  State<PostInstallScreen> createState() => _PostInstallScreenState();
}

class _PostInstallScreenState extends State<PostInstallScreen> {
  static const _bg = Color(0xFF090B12);
  static const _surface = Color(0xFF151925);
  static const _primary = Color(0xFF7C6CF2);
  static const _teal = Color(0xFF3DD6B0);
  static const _blue = Color(0xFF68A7FF);

  final PostInstallService _service = PostInstallService();
  final ScrollController _contentScrollController = ScrollController();
  final ScrollController _logScrollController = ScrollController();
  final TextEditingController _kmsHostController = TextEditingController();
  final TextEditingController _apiKeyController = TextEditingController();

  bool _busy = false;
  bool _consoleExpanded = false;
  bool _windowsKms = true;
  bool _officeKms = true;
  bool _renewalTask = false;
  int _navIndex = 0;
  OfficeDeploymentOption _officeDeployment = officeDeploymentOptions[1];
  final Set<String> _selectedPackages = {
    'vscode',
    'git',
    'terminal',
    'wsl',
    'ubuntu',
    'chrome',
    'bruno',
    'heidisql',
    'nanazip',
  };
  final Set<String> _installedPackages = {};
  final List<String> _logs = [];

  @override
  void initState() {
    super.initState();
    if (!Platform.isWindows) {
      _navIndex = 2;
      _selectedPackages.removeWhere((id) {
        final package = postInstallPackageById(id);
        return package == null || !isProgramPackageSupported(package);
      });
    }
  }

  @override
  void dispose() {
    _contentScrollController.dispose();
    _kmsHostController.dispose();
    _apiKeyController.dispose();
    _logScrollController.dispose();
    super.dispose();
  }

  KmsEndpoint? _kmsEndpoint() {
    final endpoint = KmsEndpoint.tryParse(_kmsHostController.text);
    if (endpoint == null) {
      _log(
        'ERROR: escribe un endpoint KMS válido, por ejemplo kms.empresa.com:1688.',
      );
      return null;
    }
    return endpoint;
  }

  void _log(String message) {
    final time = DateTime.now().toIso8601String().substring(11, 19);
    setState(() => _logs.add('[$time] $message'));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_logScrollController.hasClients) {
        _logScrollController.animateTo(
          _logScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _consoleExpanded = true;
    });
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _runKms() async {
    if (!Platform.isWindows) {
      _log('La activación KMS sólo está disponible en Windows.');
      return;
    }
    final endpoint = _kmsEndpoint();
    if (endpoint == null) return;

    if (!_windowsKms && !_officeKms) {
      _log('No hay productos KMS seleccionados.');
      return;
    }

    _log('Solicitando autorización empresarial sin enviar la clave API...');
    final authorizationError = await _service.authorizeKmsAccess(
      kmsHost: endpoint.host,
      apiKey: _apiKeyController.text,
      port: endpoint.port,
    );
    if (authorizationError != null) {
      _log('ERROR DE AUTORIZACIÓN KMS: $authorizationError');
      return;
    }
    _log('Acceso KMS autorizado temporalmente para este equipo.');

    _log('Comprobando conectividad con ${endpoint.address}...');
    final endpointError = await _service.checkKmsEndpoint(
      endpoint.host,
      port: endpoint.port,
    );
    if (endpointError != null) {
      _log('ERROR KMS: $endpointError');
      return;
    }

    if (_windowsKms) {
      await for (final line in _service.activateWindowsKms(
        kmsHost: endpoint.host,
        kmsPort: endpoint.port,
        createRenewalTask: false,
      )) {
        _log(line);
      }
    }

    if (_officeKms) {
      await for (final line in _service.activateOfficeKms(
        kmsHost: endpoint.host,
        kmsPort: endpoint.port,
        createRenewalTask: false,
        option: _officeDeployment,
      )) {
        _log(line);
      }
    }
    if (_renewalTask) {
      await for (final line in _service.createSecureKmsRenewalTask(
        kmsHost: endpoint.host,
        kmsPort: endpoint.port,
        apiKey: _apiKeyController.text,
        renewWindows: _windowsKms,
        renewOffice: _officeKms,
      )) {
        _log(line);
      }
    }
  }

  Future<void> _activateOfficeOnly() async {
    if (!Platform.isWindows) return;
    final endpoint = _kmsEndpoint();
    if (endpoint == null) return;
    _log('Solicitando autorización para activar Office instalado…');
    final authorizationError = await _service.authorizeKmsAccess(
      kmsHost: endpoint.host,
      apiKey: _apiKeyController.text,
      port: endpoint.port,
    );
    if (authorizationError != null) {
      _log('ERROR DE AUTORIZACIÓN KMS: $authorizationError');
      return;
    }
    await for (final line in _service.activateOfficeKms(
      kmsHost: endpoint.host,
      kmsPort: endpoint.port,
      createRenewalTask: false,
      option: _officeDeployment,
    )) {
      _log(line);
    }
    if (_renewalTask) {
      await for (final line in _service.createSecureKmsRenewalTask(
        kmsHost: endpoint.host,
        kmsPort: endpoint.port,
        apiKey: _apiKeyController.text,
        renewWindows: false,
        renewOffice: true,
      )) {
        _log(line);
      }
    }
  }

  Future<void> _installOfficeWithOdt() async {
    if (!Platform.isWindows) {
      _log(
        'Microsoft Office y su activación sólo están disponibles en Windows.',
      );
      return;
    }
    final endpoint = _kmsEndpoint();
    if (endpoint == null) return;
    if (_apiKeyController.text.isEmpty) {
      _log(
        'ERROR: escribe la clave API de Requiem antes de instalar y activar Office.',
      );
      return;
    }

    await for (final line in _service.installOfficeWithOdt(
      option: _officeDeployment,
      kmsHost: endpoint.host,
      kmsPort: endpoint.port,
      activationApiKey: _apiKeyController.text,
      createRenewalTask: false,
    )) {
      _log(line);
    }
    if (_renewalTask) {
      await for (final line in _service.createSecureKmsRenewalTask(
        kmsHost: endpoint.host,
        kmsPort: endpoint.port,
        apiKey: _apiKeyController.text,
        renewWindows: false,
        renewOffice: true,
      )) {
        _log(line);
      }
    }
  }

  Future<void> _installPackages() async {
    final packages = defaultPostInstallPackages
        .where((package) => _selectedPackages.contains(package.id))
        .toList();
    if (packages.isEmpty) {
      _log('No hay programas seleccionados.');
      return;
    }

    await for (final line in _service.installPackages(packages)) {
      _log(line);
    }
    await _refreshInstalledPackages(logResult: false);
  }

  Future<void> _detectInstalledPackages() async {
    await _refreshInstalledPackages(logResult: true);
  }

  Future<void> _refreshInstalledPackages({required bool logResult}) async {
    final detected = await _service.detectInstalledDefaults();
    if (detected.isEmpty) {
      setState(_installedPackages.clear);
      if (logResult) {
        _log(
          'No se detectaron programas conocidos con el gestor de esta plataforma.',
        );
      }
      return;
    }

    setState(() {
      _installedPackages
        ..clear()
        ..addAll(detected);
    });
    if (logResult) _log('Programas instalados detectados: ${detected.length}.');
  }

  void _copyLogs() {
    Clipboard.setData(ClipboardData(text: _logs.join('\n')));
    _log('Logs copiados al portapapeles.');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).copyWith(
      colorScheme: ColorScheme.fromSeed(
        seedColor: _primary,
        brightness: Brightness.dark,
        primary: _primary,
        secondary: _teal,
        tertiary: _blue,
        surface: _surface,
      ),
      scaffoldBackgroundColor: _bg,
    );

    return Theme(
      data: theme,
      child: Scaffold(
        body: GlassBackdrop(
          child: Column(
            children: [
              // Premium Hybrid macOS / WinUI 3 Window Header Bar
              SizedBox(
                height: 48,
                child: Stack(
                  children: [
                    const Positioned.fill(
                      child: DragToMoveArea(child: SizedBox.expand()),
                    ),
                    Positioned(
                      left: 20,
                      top: 18,
                      child: MacTrafficLights(
                        onClose: () =>
                            WindowManager.instance.getCurrent()?.close(),
                        onMinimize: () =>
                            WindowManager.instance.getCurrent()?.minimize(),
                        onMaximize: () {
                          final window = WindowManager.instance.getCurrent();
                          if (window == null) return;
                          if (window.isMaximized) {
                            window.unmaximize();
                          } else {
                            window.maximize();
                          }
                        },
                      ),
                    ),
                    Align(
                      alignment: Alignment.center,
                      child: IgnorePointer(
                        child: Text(
                          'REQUIEM MIGRATION TOOLS',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            letterSpacing: 3.0,
                            color: Colors.white.withValues(alpha: 0.5),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final compact = constraints.maxWidth < 1180;
                    return Row(
                      children: [
                        _Sidebar(
                          selectedIndex: _navIndex,
                          windowsOnlyFeatures: Platform.isWindows,
                          onDestinationSelected: (index) {
                            setState(() => _navIndex = index);
                          },
                        ),
                        Expanded(
                          child: compact
                              ? Column(
                                  children: [
                                    Expanded(child: _mainContent()),
                                    AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 220,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      height: _consoleExpanded ? 260 : 58,
                                      child: RequiemConsolePanel(
                                        logs: _logs,
                                        busy: _busy,
                                        controller: _logScrollController,
                                        onCopy: _copyLogs,
                                        onClear: () => setState(_logs.clear),
                                        expanded: _consoleExpanded,
                                        onToggle: () => setState(
                                          () => _consoleExpanded =
                                              !_consoleExpanded,
                                        ),
                                      ),
                                    ),
                                  ],
                                )
                              : Row(
                                  children: [
                                    Expanded(child: _mainContent()),
                                    AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 220,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      width: _consoleExpanded ? 430 : 64,
                                      child: RequiemConsolePanel(
                                        logs: _logs,
                                        busy: _busy,
                                        controller: _logScrollController,
                                        onCopy: _copyLogs,
                                        onClear: () => setState(_logs.clear),
                                        expanded: _consoleExpanded,
                                        onToggle: () => setState(
                                          () => _consoleExpanded =
                                              !_consoleExpanded,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _mainContent() {
    final scheme = Theme.of(context).colorScheme;
    final t = context.l10n;
    Widget currentPanel;
    Widget currentHeader;

    if (_navIndex == 0) {
      currentHeader = RequiemHeader(
        title: t.tools_section_activation_title,
        description: t.tools_section_activation_desc,
        statusPills: [
          RequiemStatusPill(
            icon: Icons.dns_rounded,
            label: _kmsHostController.text.trim().isEmpty
                ? t.tools_badge_kms_pending
                : _kmsHostController.text.trim(),
            color: scheme.secondary,
          ),
        ],
        actionButton: SizedBox(
          width: 160,
          child: FilledButton.icon(
            onPressed: _busy ? null : () => _run(_runKms),
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.play_arrow_rounded),
            label: Text(t.tools_button_activate_kms),
          ),
        ),
      );
      currentPanel = Column(
        children: [
          RequiemActivationPanel(
            kmsHostController: _kmsHostController,
            apiKeyController: _apiKeyController,
            windowsKms: _windowsKms,
            officeKms: _officeKms,
            renewalTask: _renewalTask,
            onWindowsKmsChanged: (value) => setState(() => _windowsKms = value),
            onOfficeKmsChanged: (value) => setState(() => _officeKms = value),
            onRenewalChanged: (value) => setState(() => _renewalTask = value),
            onRun: _busy ? null : () => _run(_runKms),
          ),
          const SizedBox(height: 14),
          RequiemOfficePanel(
            deployment: _officeDeployment,
            renewalTask: _renewalTask,
            busy: _busy,
            onDeploymentChanged: (value) {
              if (value == null) return;
              setState(() => _officeDeployment = value);
            },
            onActivate: _busy ? null : () => _run(_activateOfficeOnly),
            onInstall: _busy ? null : () => _run(_installOfficeWithOdt),
          ),
        ],
      );
    } else if (_navIndex == 2) {
      currentHeader = RequiemHeader(
        title: t.tools_section_packages_title,
        description: t.tools_section_packages_desc,
        statusPills: [
          RequiemStatusPill(
            icon: Icons.inventory_2_rounded,
            label: t.tools_badge_package_count('${_selectedPackages.length}'),
            color: scheme.secondary,
          ),
        ],
        actionButton: SizedBox(
          width: 160,
          child: FilledButton.icon(
            onPressed: _busy ? null : () => _run(_installPackages),
            icon: _busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.install_desktop_rounded),
            label: Text(t.tools_button_install_all_packages),
          ),
        ),
      );
      currentPanel = RequiemPackagesPanel(
        selectedPackages: _selectedPackages,
        installedPackages: _installedPackages,
        onPackageChanged: (package, selected) {
          setState(() {
            if (selected) {
              _selectedPackages.add(package.id);
            } else {
              _selectedPackages.remove(package.id);
            }
          });
        },
        onDetect: _busy ? null : () => _run(_detectInstalledPackages),
        onInstall: _busy ? null : () => _run(_installPackages),
      );
    } else if (_navIndex == 3) {
      currentHeader = RequiemHeader(
        title: 'Lenguajes y servicios locales',
        description:
            'Instala versiones específicas de lenguajes, SDK y bases de datos sin un paquete monolítico.',
        statusPills: [
          RequiemStatusPill(
            icon: Icons.dynamic_form_rounded,
            label: 'VERSIONES DINÁMICAS',
            color: scheme.tertiary,
          ),
        ],
      );
      currentPanel = RequiemLanguagesPanel(service: _service, onLog: _log);
    } else {
      currentHeader = RequiemHeader(
        title: t.tools_section_iso_title,
        description: t.tools_section_iso_desc,
        statusPills: [
          RequiemStatusPill(
            icon: Icons.security_rounded,
            label: t.tools_badge_iso_compatibility,
            color: scheme.secondary,
          ),
        ],
      );
      currentPanel = IsoDistributionPanel(onLog: _log);
    }

    return Scrollbar(
      controller: _contentScrollController,
      thumbVisibility: true,
      child: ListView(
        controller: _contentScrollController,
        padding: const EdgeInsets.fromLTRB(30, 26, 30, 32),
        children: [
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 180),
            child: KeyedSubtree(
              key: ValueKey('header-$_navIndex'),
              child: currentHeader,
            ),
          ),
          const SizedBox(height: 18),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: KeyedSubtree(
              key: ValueKey('panel-$_navIndex'),
              child: currentPanel,
            ),
          ),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final bool windowsOnlyFeatures;

  const _Sidebar({
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.windowsOnlyFeatures,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = context.l10n;

    return Container(
      width: 220,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.18),
        border: Border(
          right: BorderSide(
            color: Colors.white.withValues(alpha: 0.06),
            width: 1,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const SizedBox(height: 24),
          // Sidebar Branding Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20.0),
            child: Row(
              children: [
                Container(
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(
                    color: scheme.primary,
                    borderRadius: BorderRadius.circular(8),
                    boxShadow: [
                      BoxShadow(
                        color: scheme.primary.withValues(alpha: 0.3),
                        blurRadius: 10,
                        spreadRadius: 1,
                      ),
                    ],
                  ),
                  child: const Icon(
                    Icons.bolt_rounded,
                    color: Colors.white,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  t.tools_sidebar_app_name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 1.5,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 32),
          // Sidebar Items
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12.0),
              child: Column(
                children: [
                  if (windowsOnlyFeatures) ...[
                    _buildSidebarItem(
                      index: 0,
                      icon: Icons.verified_user_outlined,
                      selectedIcon: Icons.verified_user_rounded,
                      title: 'Licencias y Office',
                      scheme: scheme,
                    ),
                    const SizedBox(height: 8),
                  ],
                  _buildSidebarItem(
                    index: 2,
                    icon: Icons.terminal_outlined,
                    selectedIcon: Icons.terminal_rounded,
                    title: t.tools_sidebar_tab_packages,
                    scheme: scheme,
                  ),
                  const SizedBox(height: 8),
                  _buildSidebarItem(
                    index: 3,
                    icon: Icons.hub_outlined,
                    selectedIcon: Icons.hub_rounded,
                    title: 'Lenguajes',
                    scheme: scheme,
                  ),
                  if (windowsOnlyFeatures) ...[
                    const SizedBox(height: 8),
                    _buildSidebarItem(
                      index: 4,
                      icon: Icons.album_outlined,
                      selectedIcon: Icons.album_rounded,
                      title: t.tools_sidebar_tab_iso,
                      scheme: scheme,
                    ),
                  ],
                ],
              ),
            ),
          ),
          // Footer
          Padding(
            padding: const EdgeInsets.all(20.0),
            child: Row(
              children: [
                Icon(
                  Icons.desktop_windows_rounded,
                  color: Colors.white.withValues(alpha: 0.3),
                  size: 16,
                ),
                const SizedBox(width: 8),
                Text(
                  t.tools_sidebar_mode_badge,
                  style: TextStyle(
                    fontSize: 11,
                    color: Colors.white.withValues(alpha: 0.3),
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSidebarItem({
    required int index,
    required IconData icon,
    required IconData selectedIcon,
    required String title,
    required ColorScheme scheme,
  }) {
    final isSelected = selectedIndex == index;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () => onDestinationSelected(index),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? scheme.primary.withValues(alpha: 0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? scheme.primary.withValues(alpha: 0.15)
                  : Colors.transparent,
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Icon(
                isSelected ? selectedIcon : icon,
                color: isSelected ? scheme.primary : Colors.white60,
                size: 20,
              ),
              const SizedBox(width: 12),
              Text(
                title,
                style: TextStyle(
                  color: isSelected ? Colors.white : Colors.white60,
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
