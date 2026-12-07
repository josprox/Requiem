import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../models/post_install_config.dart';
import '../../services/post_install_service.dart';
import '../../services/runtime_catalog_service.dart';
import '../../services/runtime_storage_service.dart';
import 'panel.dart';
import 'ecosystem_tools_panel.dart';

class RequiemLanguagesPanel extends StatefulWidget {
  final PostInstallService service;
  final ValueChanged<String> onLog;

  const RequiemLanguagesPanel({
    super.key,
    required this.service,
    required this.onLog,
  });

  @override
  State<RequiemLanguagesPanel> createState() => _RequiemLanguagesPanelState();
}

class _RequiemLanguagesPanelState extends State<RequiemLanguagesPanel> {
  String _category = 'Lenguajes';
  String? _expandedRuntime;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final platform = currentRuntimePlatform();
    final visible = developmentRuntimes
        .where(
          (runtime) => _category == 'Todos' || runtime.category == _category,
        )
        .toList();

    return RequiemPanel(
      icon: Icons.code_rounded,
      accent: scheme.tertiary,
      title: 'Tu entorno de desarrollo',
      trailing: _InfoBadge(
        icon: Icons.bolt_rounded,
        label: 'CARGA BAJO DEMANDA',
        color: scheme.secondary,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Elige sólo lo que necesitas. Las versiones se consultan al abrir '
            'cada herramienta y se mantienen en caché durante 15 minutos.',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.58),
              height: 1.45,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Destino administrado (${platform.target}): ${managedRuntimeRoot()}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.42),
              fontFamily: 'monospace',
              fontSize: 10.5,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final category in const [
                'Lenguajes',
                'Bases de datos',
                'Herramientas',
                'Todos',
              ])
                ChoiceChip(
                  label: Text(category),
                  avatar: Icon(
                    category == 'Lenguajes'
                        ? Icons.data_object_rounded
                        : category == 'Bases de datos'
                        ? Icons.storage_rounded
                        : category == 'Herramientas'
                        ? Icons.extension_rounded
                        : Icons.grid_view_rounded,
                    size: 16,
                  ),
                  selected: _category == category,
                  onSelected: (_) => setState(() {
                    _category = category;
                    _expandedRuntime = null;
                  }),
                ),
            ],
          ),
          const SizedBox(height: 18),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 220),
            child: _category == 'Herramientas'
                ? EcosystemToolsPanel(
                    key: const ValueKey('ecosystem-tools'),
                    service: widget.service,
                    onLog: widget.onLog,
                  )
                : Column(
                    key: ValueKey(_category),
                    children: [
                      for (final runtime in visible) ...[
                        _RuntimeCard(
                          key: ValueKey(runtime.id),
                          runtime: runtime,
                          service: widget.service,
                          onLog: widget.onLog,
                          expanded: _expandedRuntime == runtime.id,
                          onExpansionChanged: (expanded) => setState(
                            () =>
                                _expandedRuntime = expanded ? runtime.id : null,
                          ),
                        ),
                        if (runtime != visible.last) const SizedBox(height: 10),
                      ],
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _RuntimeCard extends StatefulWidget {
  final DevelopmentRuntime runtime;
  final PostInstallService service;
  final ValueChanged<String> onLog;
  final bool expanded;
  final ValueChanged<bool> onExpansionChanged;

  const _RuntimeCard({
    super.key,
    required this.runtime,
    required this.service,
    required this.onLog,
    required this.expanded,
    required this.onExpansionChanged,
  });

  @override
  State<_RuntimeCard> createState() => _RuntimeCardState();
}

class _RuntimeCardState extends State<_RuntimeCard> {
  late RuntimeVariant _variant;
  List<String> _versions = const [];
  List<RuntimeInstallation> _installations = const [];
  String? _version;
  bool _loadingVersions = false;
  bool _detectingInstallations = false;
  bool _installationsLoaded = false;
  bool _installing = false;
  String? _managingPath;
  bool _loaded = false;
  bool _makeDefault = true;

  @override
  void initState() {
    super.initState();
    _variant = widget.runtime.variants.first;
    if (widget.expanded) _loadDetails();
  }

  @override
  void didUpdateWidget(covariant _RuntimeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.expanded && !oldWidget.expanded) {
      _loadDetails();
    }
  }

  void _loadDetails() {
    if (!_loaded) _loadVersions();
    if (!_installationsLoaded) _detectInstallations();
  }

  Future<void> _loadVersions({bool refresh = false}) async {
    if (_loadingVersions) return;
    setState(() => _loadingVersions = true);
    final versions = await widget.service.availableRuntimeVersions(
      widget.runtime,
      _variant,
      refresh: refresh,
    );
    if (!mounted) return;
    setState(() {
      _versions = versions;
      _version = versions.contains(_version) ? _version : versions.firstOrNull;
      _loadingVersions = false;
      _loaded = true;
    });
  }

  Future<void> _install() async {
    if (_installing || _version == null) return;
    setState(() => _installing = true);
    try {
      await for (final line in widget.service.installRuntime(
        runtime: widget.runtime,
        variant: _variant,
        version: _version,
        makeDefault: widget.runtime.supportsDefault && _makeDefault,
      )) {
        widget.onLog(line);
      }
    } finally {
      if (mounted) {
        await _detectInstallations(refresh: true);
        if (mounted) setState(() => _installing = false);
      }
    }
  }

  Future<void> _detectInstallations({bool refresh = false}) async {
    if (_detectingInstallations) return;
    setState(() => _detectingInstallations = true);
    final installations = await widget.service.detectRuntimeInstallations(
      widget.runtime,
      refresh: refresh,
    );
    if (!mounted) return;
    setState(() {
      _installations = installations;
      _detectingInstallations = false;
      _installationsLoaded = true;
    });
  }

  Future<void> _setDefault(RuntimeInstallation installation) async {
    await _runManagement(
      installation,
      widget.service.setRuntimeInstallationDefault(
        runtime: widget.runtime,
        installation: installation,
      ),
    );
  }

  Future<void> _migrate(RuntimeInstallation installation) async {
    await _runManagement(
      installation,
      widget.service.migrateRuntimeInstallation(
        runtime: widget.runtime,
        installation: installation,
      ),
    );
  }

  Future<void> _updateRuntime(RuntimeInstallation installation) async {
    final versions = _versions.isNotEmpty
        ? _versions
        : await widget.service.availableRuntimeVersions(
            widget.runtime,
            _variant,
          );
    if (!mounted) return;
    final candidates = versions
        .where(
          (version) => isRuntimeVersionNewer(version, installation.version),
        )
        .toList();
    if (candidates.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No hay una versión posterior disponible.'),
        ),
      );
      return;
    }
    var selected = candidates.first;
    final replacesInPlace = canUpdateRuntimeInstallationInPlace(
      widget.runtime,
      installation,
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          icon: const Icon(Icons.system_update_alt_rounded),
          title: Text('Actualizar ${widget.runtime.name} en esta ruta'),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${installation.version}  →  $selected\n${runtimeInstallationRoot(widget.runtime.id, installation.path)}',
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: selected,
                  decoration: const InputDecoration(
                    labelText: 'Nueva versión',
                    prefixIcon: Icon(Icons.upgrade_rounded),
                  ),
                  items: candidates
                      .map(
                        (version) => DropdownMenuItem(
                          value: version,
                          child: Text(version),
                        ),
                      )
                      .toList(),
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => selected = value);
                    }
                  },
                ),
                const SizedBox(height: 14),
                Text(
                  replacesInPlace
                      ? 'Detén Apache antes de continuar. Requiem descargará '
                            'el ZIP oficial Thread Safe, conservará php.ini, '
                            'dejará una copia completa y restaurará la versión '
                            'anterior si algo falla.'
                      : 'Requiem instalará la nueva versión en su almacén '
                            'administrado y conservará intacta la instalación '
                            'actual. Si ésta está activa, actualizará también PATH.',
                  style: TextStyle(fontSize: 12, height: 1.45),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancelar'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(dialogContext, true),
              icon: const Icon(Icons.upgrade_rounded),
              label: Text(
                replacesInPlace
                    ? 'Crear respaldo y actualizar'
                    : 'Instalar actualización',
              ),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runManagement(
      installation,
      widget.service.updateRuntimeInstallation(
        runtime: widget.runtime,
        variant: _variant,
        installation: installation,
        targetVersion: selected,
      ),
    );
  }

  Future<void> _remove(RuntimeInstallation installation) async {
    final root = runtimeInstallationRoot(widget.runtime.id, installation.path);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.delete_outline_rounded),
        title: Text('¿Quitar ${widget.runtime.name} ${installation.version}?'),
        content: Text(
          'Se moverá esta instalación a la Papelera:\n\n$root\n\n'
          '${installation.isDefault ? 'Es la versión activa en PATH. Después deberás elegir otra como principal.' : 'La operación puede recuperarse desde la Papelera.'}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancelar'),
          ),
          FilledButton.tonalIcon(
            onPressed: () => Navigator.pop(dialogContext, true),
            icon: const Icon(Icons.delete_rounded),
            label: const Text('Mover a la Papelera'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runManagement(
      installation,
      widget.service.removeRuntimeInstallation(
        runtime: widget.runtime,
        installation: installation,
      ),
    );
  }

  Future<void> _runManagement(
    RuntimeInstallation installation,
    Stream<String> operation,
  ) async {
    setState(() => _managingPath = installation.path);
    try {
      await for (final line in operation) {
        widget.onLog(line);
      }
      await _detectInstallations(refresh: true);
    } finally {
      if (mounted) setState(() => _managingPath = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isDatabase = widget.runtime.category == 'Bases de datos';
    final accent = isDatabase ? scheme.secondary : scheme.tertiary;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: widget.expanded
            ? accent.withValues(alpha: 0.065)
            : Colors.white.withValues(alpha: 0.025),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: widget.expanded
              ? accent.withValues(alpha: 0.3)
              : Colors.white.withValues(alpha: 0.065),
        ),
      ),
      child: Column(
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: () => widget.onExpansionChanged(!widget.expanded),
              child: Padding(
                padding: const EdgeInsets.all(15),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: Icon(
                        isDatabase
                            ? Icons.storage_rounded
                            : _runtimeIcon(widget.runtime.id),
                        color: accent,
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 13),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.runtime.name,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            widget.runtime.description,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.46),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (_installationsLoaded && _installations.isNotEmpty)
                      _InfoBadge(
                        icon: Icons.check_circle_outline_rounded,
                        label:
                            '${_installations.length} INSTALADA${_installations.length == 1 ? '' : 'S'}',
                        color: scheme.secondary,
                      ),
                    const SizedBox(width: 8),
                    AnimatedRotation(
                      turns: widget.expanded ? 0.5 : 0,
                      duration: const Duration(milliseconds: 200),
                      child: const Icon(Icons.keyboard_arrow_down_rounded),
                    ),
                  ],
                ),
              ),
            ),
          ),
          AnimatedCrossFade(
            duration: const Duration(milliseconds: 220),
            crossFadeState: widget.expanded
                ? CrossFadeState.showSecond
                : CrossFadeState.showFirst,
            firstChild: const SizedBox(width: double.infinity),
            secondChild: Padding(
              padding: const EdgeInsets.fromLTRB(15, 0, 15, 15),
              child: _buildControls(context, accent),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControls(BuildContext context, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _InstalledRuntimes(
          installations: _installations,
          loading: _detectingInstallations,
          loaded: _installationsLoaded,
          accent: accent,
          runtime: widget.runtime,
          managingPath: _managingPath,
          onRefresh: () => _detectInstallations(refresh: true),
          onSetDefault: _setDefault,
          onUpdate: _updateRuntime,
          onMigrate: _migrate,
          onRemove: _remove,
        ),
        const SizedBox(height: 16),
        Divider(color: Colors.white.withValues(alpha: 0.07)),
        const SizedBox(height: 12),
        Text(
          'Instalar otra versión',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.72),
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        if (_loadingVersions && !_loaded)
          const _LoadingVersions()
        else if (_loaded && _versions.isEmpty)
          _EmptyVersions(onRetry: () => _loadVersions(refresh: true))
        else
          _buildInstaller(accent),
      ],
    );
  }

  Widget _buildInstaller(Color accent) {
    return Column(
      children: [
        if (widget.runtime.variants.length > 1) ...[
          DropdownButtonFormField<RuntimeVariant>(
            initialValue: _variant,
            decoration: const InputDecoration(labelText: 'Distribución'),
            items: widget.runtime.variants
                .map(
                  (variant) => DropdownMenuItem(
                    value: variant,
                    child: Text(variant.label),
                  ),
                )
                .toList(),
            onChanged: _installing
                ? null
                : (variant) {
                    if (variant == null) return;
                    setState(() {
                      _variant = variant;
                      _loaded = false;
                    });
                    _loadVersions();
                  },
          ),
          const SizedBox(height: 10),
        ],
        Row(
          children: [
            Expanded(
              child: DropdownButtonFormField<String>(
                key: ValueKey('${_variant.wingetId}:$_version'),
                initialValue: _version,
                decoration: const InputDecoration(
                  labelText: 'Versión a instalar',
                  prefixIcon: Icon(Icons.layers_rounded, size: 18),
                ),
                items: _versions
                    .map(
                      (version) => DropdownMenuItem(
                        value: version,
                        child: Text(version),
                      ),
                    )
                    .toList(),
                onChanged: _installing
                    ? null
                    : (version) => setState(() => _version = version),
              ),
            ),
            const SizedBox(width: 8),
            IconButton.filledTonal(
              tooltip: 'Volver a consultar el catálogo oficial',
              onPressed: _loadingVersions
                  ? null
                  : () => _loadVersions(refresh: true),
              icon: _loadingVersions
                  ? const SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            if (widget.runtime.supportsDefault)
              Expanded(
                child: SwitchListTile.adaptive(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Usar como principal',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: const Text(
                    'La coloca primero en PATH',
                    style: TextStyle(fontSize: 10.5),
                  ),
                  value: _makeDefault,
                  activeThumbColor: accent,
                  onChanged: _installing
                      ? null
                      : (value) => setState(() => _makeDefault = value),
                ),
              )
            else
              const Spacer(),
            const SizedBox(width: 12),
            FilledButton.icon(
              onPressed: _installing || _version == null ? null : _install,
              icon: _installing
                  ? const SizedBox.square(
                      dimension: 15,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white,
                      ),
                    )
                  : const Icon(Icons.download_rounded, size: 17),
              label: Text(_installing ? 'Instalando…' : 'Instalar'),
            ),
          ],
        ),
      ],
    );
  }

  IconData _runtimeIcon(String id) => switch (id) {
    'php' => Icons.php_rounded,
    'python' => Icons.data_object_rounded,
    'java' => Icons.coffee_rounded,
    'node' => Icons.javascript_rounded,
    'dotnet' => Icons.window_rounded,
    'go' => Icons.speed_rounded,
    'rust' => Icons.settings_rounded,
    'ruby' => Icons.diamond_outlined,
    'deno' => Icons.shield_outlined,
    'bun' => Icons.bakery_dining_outlined,
    'zig' => Icons.bolt_outlined,
    'llvm' => Icons.memory_rounded,
    'powershell' => Icons.terminal_rounded,
    _ => Icons.code_rounded,
  };
}

class _InstalledRuntimes extends StatelessWidget {
  final List<RuntimeInstallation> installations;
  final bool loading;
  final bool loaded;
  final Color accent;
  final DevelopmentRuntime runtime;
  final String? managingPath;
  final VoidCallback onRefresh;
  final ValueChanged<RuntimeInstallation> onSetDefault;
  final ValueChanged<RuntimeInstallation> onUpdate;
  final ValueChanged<RuntimeInstallation> onMigrate;
  final ValueChanged<RuntimeInstallation> onRemove;

  const _InstalledRuntimes({
    required this.installations,
    required this.loading,
    required this.loaded,
    required this.accent,
    required this.runtime,
    required this.managingPath,
    required this.onRefresh,
    required this.onSetDefault,
    required this.onUpdate,
    required this.onMigrate,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Expanded(
              child: Text(
                'Instalaciones encontradas',
                style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton.filledTonal(
              tooltip: 'Volver a detectar instalaciones',
              onPressed: loading ? null : onRefresh,
              icon: loading
                  ? const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (loading && !loaded)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 17,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                SizedBox(width: 10),
                Text('Buscando versiones y ubicaciones…'),
              ],
            ),
          )
        else if (installations.isEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(13),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.025),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: Colors.white.withValues(alpha: 0.055)),
            ),
            child: Text(
              'No se encontraron instalaciones de esta herramienta.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.5),
                fontSize: 11.5,
              ),
            ),
          )
        else
          ...installations.map(
            (installation) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(13, 11, 8, 11),
                decoration: BoxDecoration(
                  color: installation.isDefault
                      ? accent.withValues(alpha: 0.08)
                      : Colors.white.withValues(alpha: 0.025),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(
                    color: installation.isDefault
                        ? accent.withValues(alpha: 0.25)
                        : Colors.white.withValues(alpha: 0.055),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      installation.isDefault
                          ? Icons.check_circle_rounded
                          : Icons.inventory_2_outlined,
                      size: 19,
                      color: installation.isDefault
                          ? accent
                          : Colors.white.withValues(alpha: 0.45),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                installation.version,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w800,
                                  fontSize: 12.5,
                                ),
                              ),
                              if (installation.isDefault) ...[
                                const SizedBox(width: 7),
                                _InfoBadge(
                                  icon: Icons.route_rounded,
                                  label: 'EN PATH',
                                  color: accent,
                                ),
                              ],
                              const SizedBox(width: 7),
                              Text(
                                installation.source,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.36),
                                  fontSize: 9.5,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          SelectableText(
                            installation.path,
                            maxLines: 2,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.55),
                              fontFamily: 'monospace',
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Copiar ubicación',
                      onPressed: () => Clipboard.setData(
                        ClipboardData(text: installation.path),
                      ),
                      icon: const Icon(Icons.copy_rounded, size: 17),
                    ),
                    if (managingPath == installation.path)
                      const Padding(
                        padding: EdgeInsets.all(10),
                        child: SizedBox.square(
                          dimension: 17,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      )
                    else
                      PopupMenuButton<String>(
                        tooltip: 'Administrar instalación',
                        onSelected: (action) {
                          switch (action) {
                            case 'default':
                              onSetDefault(installation);
                            case 'update':
                              onUpdate(installation);
                            case 'migrate':
                              onMigrate(installation);
                            case 'remove':
                              onRemove(installation);
                          }
                        },
                        itemBuilder: (context) => [
                          PopupMenuItem(
                            value: 'default',
                            enabled: !installation.isDefault,
                            child: const Material(
                              color: Colors.transparent,
                              child: ListTile(
                                leading: Icon(Icons.route_rounded),
                                title: Text('Usar como principal'),
                                subtitle: Text('Colocar primero en PATH'),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                          if (canUpdateRuntimeInstallation(
                            runtime,
                            installation,
                          ))
                            PopupMenuItem(
                              value: 'update',
                              child: Material(
                                color: Colors.transparent,
                                child: ListTile(
                                  leading: const Icon(
                                    Icons.system_update_alt_rounded,
                                  ),
                                  title: const Text('Actualizar versión'),
                                  subtitle: Text(
                                    canUpdateRuntimeInstallationInPlace(
                                      runtime,
                                      installation,
                                    )
                                    ? 'Respaldar y reemplazar en esta ruta'
                                    : 'Instalar nueva y conservar la actual',
                                  ),
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                          PopupMenuItem(
                            value: 'migrate',
                            enabled: canMigrateRuntimeInstallation(
                              runtime,
                              installation,
                            ),
                            child: const Material(
                              color: Colors.transparent,
                              child: ListTile(
                                leading: Icon(Icons.drive_file_move_outline),
                                title: Text('Migrar a Requiem'),
                                subtitle: Text(
                                  'Copiar a almacenamiento administrado',
                                ),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                          PopupMenuItem(
                            value: 'remove',
                            enabled: canRemoveRuntimeInstallation(
                              runtime,
                              installation,
                            ),
                            child: const Material(
                              color: Colors.transparent,
                              child: ListTile(
                                leading: Icon(Icons.delete_outline_rounded),
                                title: Text('Quitar instalación'),
                                subtitle: Text('Mover a la Papelera'),
                                contentPadding: EdgeInsets.zero,
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _LoadingVersions extends StatelessWidget {
  const _LoadingVersions();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 18),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 18,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 12),
          Text('Consultando el catálogo oficial…'),
        ],
      ),
    );
  }
}

class _EmptyVersions extends StatelessWidget {
  final VoidCallback onRetry;

  const _EmptyVersions({required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(
          child: Text('No se pudieron obtener versiones en este momento.'),
        ),
        TextButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh_rounded),
          label: const Text('Reintentar'),
        ),
      ],
    );
  }
}

class _InfoBadge extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;

  const _InfoBadge({
    required this.icon,
    required this.label,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              color: color,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.5,
            ),
          ),
        ],
      ),
    );
  }
}
