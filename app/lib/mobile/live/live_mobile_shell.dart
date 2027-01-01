import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_state.dart';
import '../../theme.dart';
import 'live_config_page.dart';
import 'live_history_page.dart';
import 'live_task_page.dart';

Palette liveMobilePaletteOf(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark
    ? AppColors.dark
    : AppColors.light;

class LiveMobileShell extends StatefulWidget {
  const LiveMobileShell({super.key, required this.app});

  final AppState app;

  @override
  State<LiveMobileShell> createState() => _LiveMobileShellState();
}

class _LiveMobileShellState extends State<LiveMobileShell> {
  int _tabIndex = 0;

  @override
  Widget build(BuildContext context) {
    final app = widget.app;
    return ListenableBuilder(
      listenable: app,
      builder: (context, _) {
        final p = liveMobilePaletteOf(context);
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final overlayStyle = SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          statusBarIconBrightness: isDark ? Brightness.light : Brightness.dark,
          statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
          systemNavigationBarColor: Colors.transparent,
          systemNavigationBarDividerColor: Colors.transparent,
          systemNavigationBarIconBrightness:
              isDark ? Brightness.light : Brightness.dark,
        );
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: Scaffold(
            backgroundColor: p.bg,
            body: Column(
              children: [
                if (!app.engineOnline)
                  SafeArea(
                    bottom: false,
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
                      decoration: BoxDecoration(
                        color: p.orange.withValues(alpha: 0.14),
                        border: Border(
                          bottom: BorderSide(
                            color: p.orange.withValues(alpha: 0.3),
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.warning_amber_rounded,
                            size: 16,
                            color: p.orange,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              app.engineMessage,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: p.orange,
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton(
                            onPressed: () => app.restartEngine(),
                            style: TextButton.styleFrom(
                              foregroundColor: p.orange,
                              minimumSize: const Size(0, 30),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                              ),
                            ),
                            child: const Text('重试'),
                          ),
                        ],
                      ),
                    ),
                  ),
                Expanded(
                  child: _AnimatedMobileStack(
                    index: _tabIndex,
                    children: [
                      LiveTaskPage(
                        app: app,
                        onOpenModels: () => setState(() => _tabIndex = 2),
                      ),
                      LiveHistoryPage(app: app),
                      LiveConfigPage(app: app),
                    ],
                  ),
                ),
              ],
            ),
            bottomNavigationBar: ClipRect(
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: p.tabbar,
                    border: Border(
                      top: BorderSide(color: p.border, width: 0.8),
                    ),
                  ),
                  child: NavigationBarTheme(
                    data: NavigationBarThemeData(
                      height: 68,
                      backgroundColor: Colors.transparent,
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
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? p.accent : p.dim,
                        );
                      }),
                    ),
                    child: NavigationBar(
                      backgroundColor: Colors.transparent,
                      selectedIndex: _tabIndex,
                      onDestinationSelected: (idx) =>
                          setState(() => _tabIndex = idx),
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
              ),
            ),
          ),
        );
      },
    );
  }
}

class _AnimatedMobileStack extends StatelessWidget {
  const _AnimatedMobileStack({required this.index, required this.children});

  final int index;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        for (var childIndex = 0; childIndex < children.length; childIndex++)
          IgnorePointer(
            ignoring: childIndex != index,
            child: AnimatedOpacity(
              opacity: childIndex == index ? 1 : 0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: AnimatedSlide(
                offset: childIndex == index
                    ? Offset.zero
                    : const Offset(0.016, 0),
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                child: RepaintBoundary(child: children[childIndex]),
              ),
            ),
          ),
      ],
    );
  }
}
