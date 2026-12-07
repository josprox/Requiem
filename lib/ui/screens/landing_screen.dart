import 'dart:io';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'disk_selection_screen.dart';
import 'wim_picker_screen.dart';
import '../../services/main_controller.dart';
import '../../core/localizations.dart';

import '../widgets/glass_backdrop.dart';

class LandingScreen extends StatefulWidget {
  const LandingScreen({super.key});

  @override
  State<LandingScreen> createState() => _LandingScreenState();
}

class _LandingScreenState extends State<LandingScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<double> _fadeAnimation;
  late Animation<Offset> _slideAnimation;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..forward();

    _fadeAnimation = CurvedAnimation(parent: _controller, curve: Curves.easeIn);
    _slideAnimation = Tween<Offset>(
      begin: const Offset(0, 0.05),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final t = context.l10n;

    return Scaffold(
      body: GlassBackdrop(
        child: Stack(
          children: [
            // Top Bar with macOS Traffic Lights
            Positioned(top: 24, left: 24, child: const MacTrafficLights()),

            FadeTransition(
              opacity: _fadeAnimation,
              child: SlideTransition(
                position: _slideAnimation,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 80.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 48),
                      // Minimalist Branding with Glow
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: scheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.15),
                            width: 1,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: scheme.primary.withValues(alpha: 0.25),
                              blurRadius: 40,
                              spreadRadius: -10,
                            ),
                          ],
                        ),
                        child: Icon(
                          Icons.rocket_launch_rounded,
                          size: 56,
                          color: scheme.primary,
                        ),
                      ),
                      const SizedBox(height: 48),

                      Text(
                        Platform.isLinux
                            ? t.appTitleInstaller.toUpperCase()
                            : t.appTitleTools.toUpperCase(),
                        style: Theme.of(context).textTheme.displayLarge
                            ?.copyWith(
                              color: Colors.white,
                              fontSize: 60,
                              fontWeight: FontWeight.w900,
                              letterSpacing: -1,
                            ),
                      ),
                      Row(
                        children: [
                          Container(
                            height: 2,
                            width: 40,
                            color: scheme.primary,
                          ),
                          const SizedBox(width: 16),
                          Text(
                            t.nextGenerationDeployment.toUpperCase(),
                            style: Theme.of(context).textTheme.headlineSmall
                                ?.copyWith(
                                  color: scheme.primary,
                                  letterSpacing: 10,
                                  fontWeight: FontWeight.w300,
                                ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 32),

                      SizedBox(
                        width: 650,
                        child: Text(
                          t.landingDescription,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 20,
                            height: 1.8,
                            fontWeight: FontWeight.w300,
                          ),
                        ),
                      ),

                      const SizedBox(height: 80),

                      Row(
                        children: [
                          FilledButton(
                            onPressed: () async {
                              final controller = context.read<MainController>();
                              final embedded =
                                  Platform.isLinux &&
                                  await controller.detectEmbeddedWim();
                              if (!context.mounted) return;
                              final Widget next = Platform.isLinux && !embedded
                                  ? const WimPickerScreen()
                                  : const DiskSelectionScreen();
                              Navigator.of(context).push(
                                MaterialPageRoute(builder: (context) => next),
                              );
                            },
                            style: FilledButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 56,
                                vertical: 32,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                              backgroundColor: scheme.primary,
                              foregroundColor: Colors.white,
                              elevation: 8,
                              shadowColor: scheme.primary.withValues(
                                alpha: 0.5,
                              ),
                            ),
                            child: Text(
                              t.start.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 32),
                          OutlinedButton(
                            onPressed: () {},
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 56,
                                vertical: 32,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(24),
                              ),
                              side: BorderSide(
                                color: Colors.white.withValues(alpha: 0.2),
                                width: 2,
                              ),
                            ),
                            child: Text(
                              t.systemLogs.toUpperCase(),
                              style: const TextStyle(
                                fontSize: 20,
                                color: Colors.white70,
                              ),
                            ),
                          ),
                        ],
                      ),

                      const Spacer(),

                      // Footer
                      Padding(
                        padding: const EdgeInsets.only(bottom: 64),
                        child: Row(
                          children: [
                            _buildFooterItem(
                              Icons.verified_user_rounded,
                              t.stableVersion.toUpperCase(),
                            ),
                            const SizedBox(width: 48),
                            _buildFooterItem(
                              Icons.security_rounded,
                              t.secureBootCompatible.toUpperCase(),
                            ),
                            const Spacer(),
                            Text(
                              t.designedBy.toUpperCase(),
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.1),
                                fontWeight: FontWeight.bold,
                                letterSpacing: 4,
                                fontSize: 12,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooterItem(IconData icon, String text) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Colors.white.withValues(alpha: 0.2)),
        const SizedBox(width: 8),
        Text(
          text,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.2),
            fontWeight: FontWeight.bold,
            letterSpacing: 1.5,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}
