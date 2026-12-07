import 'package:material_ui/material_ui.dart';
import '../../core/localizations.dart';
import '../../models/post_install_config.dart';
import 'panel.dart';

class RequiemOfficePanel extends StatelessWidget {
  final bool renewalTask;
  final bool busy;
  final OfficeDeploymentOption deployment;
  final ValueChanged<OfficeDeploymentOption?> onDeploymentChanged;
  final VoidCallback? onActivate;
  final VoidCallback? onInstall;

  const RequiemOfficePanel({
    super.key,
    required this.renewalTask,
    required this.busy,
    required this.deployment,
    required this.onDeploymentChanged,
    required this.onActivate,
    required this.onInstall,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = context.l10n;

    return RequiemPanel(
      icon: Icons.cloud_download_rounded,
      accent: scheme.tertiary,
      title: 'Microsoft Office',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DropdownButtonFormField<OfficeDeploymentOption>(
            initialValue: deployment,
            isExpanded: true,
            decoration: InputDecoration(
              labelText: t.officeVersion,
              prefixIcon: const Icon(Icons.apps_rounded, size: 18),
            ),
            items: [
              for (final option in officeDeploymentOptions)
                DropdownMenuItem(value: option, child: Text(option.name)),
            ],
            onChanged: busy ? null : onDeploymentChanged,
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: busy ? null : onActivate,
                icon: const Icon(Icons.key_rounded, size: 17),
                label: const Text('Sólo activar Office instalado'),
              ),
              FilledButton.icon(
                onPressed: busy ? null : onInstall,
                icon: const Icon(
                  Icons.download_for_offline_rounded,
                  size: 17,
                ),
                label: Text(t.downloadAndActivate),
              ),
            ],
          ),
          const SizedBox(height: 14),
          RequiemInlineNotice(
            icon: Icons.info_outline_rounded,
            color: scheme.tertiary,
            text: t.officeRenewalStatus(deployment.productId, deployment.channel, deployment.clientEdition, renewalTask ? t.renewalActive : t.renewalDisabled),
          ),
        ],
      ),
    );
  }
}
