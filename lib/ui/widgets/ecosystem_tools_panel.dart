import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../models/post_install_config.dart';
import '../../services/post_install_service.dart';

class EcosystemToolsPanel extends StatefulWidget {
  final PostInstallService service;
  final ValueChanged<String> onLog;

  const EcosystemToolsPanel({
    super.key,
    required this.service,
    required this.onLog,
  });

  @override
  State<EcosystemToolsPanel> createState() => _EcosystemToolsPanelState();
}

class _EcosystemToolsPanelState extends State<EcosystemToolsPanel> {
  final Map<String, RuntimeInstallation?> _detected = {};
  final Set<String> _loadedRuntimes = {};
  final Set<String> _loadingRuntimes = {};
  String _runtimeId = 'php';
  String? _installing;

  bool get _loading => _loadingRuntimes.contains(_runtimeId);

  List<EcosystemTool> get _tools =>
      ecosystemTools.where((tool) => tool.runtimeId == _runtimeId).toList();

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh({String? runtimeId, bool refresh = false}) async {
    final targetRuntime = runtimeId ?? _runtimeId;
    if (_loadingRuntimes.contains(targetRuntime)) return;
    setState(() => _loadingRuntimes.add(targetRuntime));
    final tools = ecosystemTools
        .where((tool) => tool.runtimeId == targetRuntime)
        .toList(growable: false);
    Map<String, RuntimeInstallation?> results = const {};
    try {
      results = await widget.service.detectEcosystemTools(
        tools,
        refresh: refresh,
      );
    } finally {
      if (mounted) {
        setState(() {
          _detected.addAll(results);
          _loadedRuntimes.add(targetRuntime);
          _loadingRuntimes.remove(targetRuntime);
        });
      }
    }
  }

  Future<void> _selectRuntime(String runtimeId) async {
    if (runtimeId == _runtimeId) return;
    setState(() => _runtimeId = runtimeId);
    await _refresh(runtimeId: runtimeId);
  }

  Future<void> _install(EcosystemTool tool) async {
    setState(() => _installing = tool.id);
    try {
      await for (final line in widget.service.installEcosystemTool(tool)) {
        widget.onLog(line);
      }
      await _refresh(runtimeId: tool.runtimeId, refresh: true);
    } finally {
      if (mounted) setState(() => _installing = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ecosystems = developmentRuntimes
        .where(
          (runtime) =>
              ecosystemTools.any((tool) => tool.runtimeId == runtime.id),
        )
        .toList();
    final tools = _tools;
    final selectedRuntime = ecosystems.firstWhere(
      (runtime) => runtime.id == _runtimeId,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(Icons.extension_rounded, color: scheme.primary),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Herramientas para ${selectedRuntime.name}',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    '${ecosystemTools.length} herramientas organizadas por ecosistema; sólo se detecta el grupo visible.',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                ],
              ),
            ),
            IconButton.filledTonal(
              tooltip: 'Actualizar detección',
              onPressed: _loading ? null : () => _refresh(refresh: true),
              icon: _loading
                  ? const SizedBox.square(
                      dimension: 17,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 14),
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: ecosystems.length,
            separatorBuilder: (_, _) => const SizedBox(width: 7),
            itemBuilder: (context, index) {
              final runtime = ecosystems[index];
              return ChoiceChip(
                label: Text(runtime.name),
                selected: runtime.id == _runtimeId,
                onSelected: (_) => _selectRuntime(runtime.id),
              );
            },
          ),
        ),
        const SizedBox(height: 14),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth > 760 ? 2 : 1;
            final runtimeLoaded = _loadedRuntimes.contains(_runtimeId);
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: tools.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: columns,
                mainAxisExtent: 150,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
              ),
              itemBuilder: (context, index) {
                final tool = tools[index];
                final installation = _detected[tool.id];
                final installing = _installing == tool.id;
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.025),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: installation == null
                          ? Colors.white.withValues(alpha: 0.06)
                          : scheme.secondary.withValues(alpha: 0.24),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              tool.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (installation != null)
                            Text(
                              'INSTALADO ${installation.version}',
                              style: TextStyle(
                                color: scheme.secondary,
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: 5),
                      Text(
                        tool.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 11,
                        ),
                      ),
                      const Spacer(),
                      if (!runtimeLoaded)
                        const Align(
                          alignment: Alignment.centerRight,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox.square(
                                dimension: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              ),
                              SizedBox(width: 8),
                              Text(
                                'Comprobando…',
                                style: TextStyle(fontSize: 11),
                              ),
                            ],
                          ),
                        )
                      else if (installation != null)
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                installation.path,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.42),
                                  fontFamily: 'monospace',
                                  fontSize: 9.5,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Copiar ubicación',
                              onPressed: () => Clipboard.setData(
                                ClipboardData(text: installation.path),
                              ),
                              icon: const Icon(Icons.copy_rounded, size: 16),
                            ),
                          ],
                        )
                      else
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton.tonalIcon(
                            onPressed: _installing == null
                                ? () => _install(tool)
                                : null,
                            icon: installing
                                ? const SizedBox.square(
                                    dimension: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.download_rounded, size: 17),
                            label: Text(
                              installing ? 'Instalando…' : 'Instalar',
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            );
          },
        ),
      ],
    );
  }
}
