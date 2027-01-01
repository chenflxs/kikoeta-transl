import 'package:flutter/material.dart';

import 'mobile/mobile_demo_state.dart';
import 'mobile/mobile_shell.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MobileDemoApp());
}

class MobileDemoApp extends StatefulWidget {
  const MobileDemoApp({
    super.key,
    this.state,
    this.frameOnWideScreen = true,
  });

  final MobileDemoState? state;
  final bool frameOnWideScreen;

  @override
  State<MobileDemoApp> createState() => _MobileDemoAppState();
}

class _MobileDemoAppState extends State<MobileDemoApp> {
  late final MobileDemoState _state = widget.state ?? MobileDemoState();
  late final bool _ownsState = widget.state == null;

  @override
  void dispose() {
    if (_ownsState) _state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _state,
      builder: (context, _) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'Kikoeta Android Demo',
          theme: buildTheme(Brightness.light),
          darkTheme: buildTheme(Brightness.dark),
          themeMode: _state.themeMode,
          home: MobileShell(
            state: _state,
            frameOnWideScreen: widget.frameOnWideScreen,
          ),
        );
      },
    );
  }
}
