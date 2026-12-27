import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ble/ble_manager.dart';
import 'screens/main_shell.dart';
import 'state/app_state.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: AppColors.surface,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  final state = await AppState.create();
  final messengerKey = GlobalKey<ScaffoldMessengerState>();

  state.onToast = (msg) {
    final messenger = messengerKey.currentState;
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(milliseconds: 2200),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
        ),
      );
  };

  final ble = BleManager(
    strings: () => state.s,
    onState: (c) {
      final mapped = switch (c) {
        Conn.connected => ConnState.connected,
        Conn.connecting => ConnState.connecting,
        Conn.scanning || Conn.disconnected => ConnState.disconnected,
      };
      state.setConn(mapped);
    },
    onLog: state.setLog,
    onRemember: state.rememberDevice,
    onDeviceMessage: state.onDeviceMessage,
  );
  state.ble = ble;

  runApp(SmartKnobApp(state: state, messengerKey: messengerKey));
}

class SmartKnobApp extends StatefulWidget {
  final AppState state;
  final GlobalKey<ScaffoldMessengerState> messengerKey;

  const SmartKnobApp({
    super.key,
    required this.state,
    required this.messengerKey,
  });

  @override
  State<SmartKnobApp> createState() => _SmartKnobAppState();
}

class _SmartKnobAppState extends State<SmartKnobApp> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.state.ble?.tryAutoConnect(widget.state.savedDeviceId);
    });
  }

  @override
  void dispose() {
    widget.state.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: widget.state.s.appTitle,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      scaffoldMessengerKey: widget.messengerKey,
      home: MainShell(state: widget.state),
    );
  }
}
