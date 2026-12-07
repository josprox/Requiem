import 'package:material_ui/material_ui.dart';
import '../../core/localizations.dart';
import '../../models/post_install_config.dart';
import '../../services/program_package_service.dart';
import 'panel.dart';

class RequiemPackagesPanel extends StatefulWidget {
  final Set<String> selectedPackages;
  final Set<String> installedPackages;
  final void Function(PostInstallPackage package, bool selected)
  onPackageChanged;
  final VoidCallback? onDetect;
  final VoidCallback? onInstall;

  const RequiemPackagesPanel({
    super.key,
    required this.selectedPackages,
    required this.installedPackages,
    required this.onPackageChanged,
    required this.onDetect,
    required this.onInstall,
  });

  @override
  State<RequiemPackagesPanel> createState() => _RequiemPackagesPanelState();
}

class _RequiemPackagesPanelState extends State<RequiemPackagesPanel> {
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = context.l10n;

    return RequiemPanel(
      icon: Icons.developer_board_rounded,
      accent: scheme.secondary,
      title: t.packageStack,
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OutlinedButton.icon(
            onPressed: widget.onDetect,
            icon: const Icon(Icons.manage_search_rounded, size: 16),
            label: Text(t.detect),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 42)),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: widget.onInstall,
            icon: const Icon(Icons.install_desktop_rounded, size: 16),
            label: Text(t.actionInstall),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 42)),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            onChanged: (value) =>
                setState(() => _query = value.trim().toLowerCase()),
            decoration: const InputDecoration(
              hintText: 'Buscar editor, IDE o utilidad...',
              prefixIcon: Icon(Icons.search_rounded),
            ),
          ),
          const SizedBox(height: 18),
          LayoutBuilder(
            builder: (context, constraints) {
              final visible = defaultPostInstallPackages.where((package) {
                if (!isProgramPackageSupported(package)) return false;
                if (_query.isEmpty) return true;
                return '${package.name} ${package.description} ${package.category}'
                    .toLowerCase()
                    .contains(_query);
              }).toList();
              final grouped = <String, List<PostInstallPackage>>{};
              for (final package in visible) {
                grouped.putIfAbsent(package.category, () => []).add(package);
              }
              final columns = constraints.maxWidth > 820 ? 2 : 1;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: grouped.entries.map((entry) {
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.key.toUpperCase(),
                          style: TextStyle(
                            color: scheme.secondary,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.4,
                          ),
                        ),
                        const SizedBox(height: 10),
                        GridView.builder(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: entry.value.length,
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisExtent: 84,
                                crossAxisSpacing: 12,
                                mainAxisSpacing: 12,
                              ),
                          itemBuilder: (context, index) {
                            final package = entry.value[index];
                            return RequiemPackageTile(
                              package: package,
                              selected: widget.selectedPackages.contains(
                                package.id,
                              ),
                              installed: widget.installedPackages.contains(
                                package.id,
                              ),
                              onChanged: (value) =>
                                  widget.onPackageChanged(package, value),
                              accentColor: scheme.secondary,
                            );
                          },
                        ),
                      ],
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

class RequiemPackageTile extends StatelessWidget {
  final PostInstallPackage package;
  final bool selected;
  final bool installed;
  final ValueChanged<bool> onChanged;
  final Color accentColor;

  const RequiemPackageTile({
    super.key,
    required this.package,
    required this.selected,
    required this.installed,
    required this.onChanged,
    required this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final color = selected ? accentColor : Colors.white.withValues(alpha: 0.4);
    return Material(
      color: selected
          ? accentColor.withValues(alpha: 0.08)
          : Colors.white.withValues(alpha: 0.02),
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => onChanged(!selected),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected
                  ? accentColor.withValues(alpha: 0.22)
                  : Colors.white.withValues(alpha: 0.05),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              Icon(Icons.widgets_rounded, color: color, size: 22),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      package.name,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      package.description,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: Colors.white.withValues(alpha: 0.45),
                      ),
                    ),
                  ],
                ),
              ),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (installed)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.greenAccent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'INSTALADO',
                        style: TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 8,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  Checkbox(
                    value: selected,
                    onChanged: (value) => onChanged(value ?? false),
                    activeColor: accentColor,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
