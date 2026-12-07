import 'package:material_ui/material_ui.dart';
import '../../core/localizations.dart';

class RequiemConsolePanel extends StatelessWidget {
  final List<String> logs;
  final bool busy;
  final ScrollController controller;
  final VoidCallback onCopy;
  final VoidCallback onClear;
  final bool expanded;
  final VoidCallback onToggle;

  const RequiemConsolePanel({
    super.key,
    required this.logs,
    required this.busy,
    required this.controller,
    required this.onCopy,
    required this.onClear,
    required this.expanded,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final t = context.l10n;
    if (!expanded) {
      return Container(
        decoration: BoxDecoration(
          color: const Color(0xFF111521).withValues(alpha: 0.92),
          border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
        ),
        child: Center(
          child: Badge(
            isLabelVisible: logs.isNotEmpty,
            label: Text('${logs.length}'),
            child: Tooltip(
              message: t.systemConsole,
              child: IconButton(
                onPressed: onToggle,
                icon: Icon(
                  busy ? Icons.sync_rounded : Icons.terminal_rounded,
                  color: busy ? Colors.amberAccent : Colors.tealAccent,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.15),
        border: Border(
          left: BorderSide(
            color: Colors.white.withValues(alpha: 0.05),
            width: 1,
          ),
        ),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 12, 10),
            child: Row(
              children: [
                Icon(
                  busy ? Icons.sync_rounded : Icons.terminal_rounded,
                  size: 18,
                  color: busy ? Colors.amberAccent : Colors.tealAccent,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    t.systemConsole,
                    style: const TextStyle(
                      fontWeight: FontWeight.bold,
                      letterSpacing: -0.2,
                    ),
                  ),
                ),
                Tooltip(
                  message: 'Contraer consola',
                  child: IconButton(
                    onPressed: onToggle,
                    icon: const Icon(Icons.keyboard_double_arrow_right_rounded),
                  ),
                ),
                Tooltip(
                  message: t.copyLogs,
                  child: IconButton(
                    onPressed: logs.isEmpty ? null : onCopy,
                    icon: const Icon(Icons.copy_all_rounded, size: 20),
                  ),
                ),
                Tooltip(
                  message: t.clearLogs,
                  child: IconButton(
                    onPressed: logs.isEmpty ? null : onClear,
                    icon: const Icon(Icons.clear_all_rounded, size: 20),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: Container(
              margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.06),
                  width: 1,
                ),
              ),
              child: logs.isEmpty
                  ? Center(
                      child: Text(
                        t.waitingAction,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.3),
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    )
                  : Scrollbar(
                      controller: controller,
                      thumbVisibility: true,
                      child: ListView.builder(
                        controller: controller,
                        itemCount: logs.length,
                        itemBuilder: (context, index) {
                          final log = logs[index];
                          final isError =
                              log.contains('ERROR') ||
                              log.contains('no se') ||
                              log.contains('no esta');
                          final isOk =
                              log.contains('OK') ||
                              log.contains('Configuracion') ||
                              log.contains('descargado');
                          return Padding(
                            padding: const EdgeInsets.only(
                              right: 12,
                              bottom: 8,
                            ),
                            child: Text(
                              log,
                              style: TextStyle(
                                fontFamily: 'monospace',
                                fontSize: 11.5,
                                height: 1.4,
                                color: isError
                                    ? Colors.redAccent.shade100
                                    : isOk
                                    ? Colors.tealAccent
                                    : Colors.white.withValues(alpha: 0.65),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}
