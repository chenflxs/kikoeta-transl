import 'package:flutter/material.dart';

import '../theme.dart';
import 'mobile_demo_state.dart';
import 'pages/mobile_config_page.dart';
import 'pages/mobile_history_page.dart';
import 'pages/mobile_task_page.dart';

Palette mobilePaletteOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? AppColors.dark
    : AppColors.light;

class MobileShell extends StatelessWidget {
  const MobileShell({
    super.key,
    required this.state,
    this.frameOnWideScreen = true,
  });

  final MobileDemoState state;
  final bool frameOnWideScreen;

  @override
  Widget build(BuildContext context) {
    final shell = ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final p = mobilePaletteOf(context);
        return Scaffold(
          backgroundColor: p.bg,
          body: IndexedStack(
            index: state.tabIndex,
            children: [
              MobileTaskPage(state: state),
              MobileHistoryPage(state: state),
              MobileConfigPage(state: state),
            ],
          ),
          bottomNavigationBar: DecoratedBox(
            decoration: BoxDecoration(
              color: p.surface,
              border: Border(top: BorderSide(color: p.border, width: 0.8)),
            ),
            child: NavigationBarTheme(
              data: NavigationBarThemeData(
                height: 68,
                backgroundColor: p.surface,
                surfaceTintColor: Colors.transparent,
                indicatorColor: p.accent.withValues(alpha: 0.14),
                indicatorShape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                iconTheme: WidgetStateProperty.resolveWith((states) {
                  final selected = states.contains(WidgetState.selected);
                  return IconThemeData(
                    size: 22,
                    color: selected ? p.accent : p.dim,
                  );
                }),
                labelTextStyle: WidgetStateProperty.resolveWith((states) {
                  final selected = states.contains(WidgetState.selected);
                  return TextStyle(
                    fontFamily: kAppFontFamily,
                    fontSize: 11.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? p.accent : p.dim,
                  );
                }),
              ),
              child: NavigationBar(
                selectedIndex: state.tabIndex,
                onDestinationSelected: state.setTab,
                elevation: 0,
                destinations: const [
                  NavigationDestination(
                    icon: Icon(Icons.graphic_eq_outlined),
                    selectedIcon: Icon(Icons.graphic_eq),
                    label: '任务',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.history_outlined),
                    selectedIcon: Icon(Icons.history),
                    label: '记录',
                  ),
                  NavigationDestination(
                    icon: Icon(Icons.tune_outlined),
                    selectedIcon: Icon(Icons.tune),
                    label: '配置',
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );

    if (!frameOnWideScreen) return shell;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth <= 500) return shell;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        return ColoredBox(
          color: isDark ? const Color(0xFF06080D) : const Color(0xFFDDE3EF),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Container(
                width: 412,
                height: 892.0.clamp(0.0, constraints.maxHeight - 40),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(32),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF283249)
                        : const Color(0xFFC2CCDF),
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.16),
                      blurRadius: 36,
                      offset: const Offset(0, 16),
                    ),
                  ],
                ),
                clipBehavior: Clip.antiAlias,
                child: MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                    size: Size(
                      412,
                      892.0.clamp(0.0, constraints.maxHeight - 40),
                    ),
                  ),
                  child: shell,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
