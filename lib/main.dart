import 'package:flutter/material.dart';

import 'access/auto_lock_service.dart';
import 'app/vault_controller.dart';
import 'ui/screens/enroll_gate_screen.dart';
import 'ui/screens/gate_screen.dart';
import 'ui/screens/home_screen.dart';
import 'ui/screens/setup_screen.dart';
import 'ui/screens/startup_error_screen.dart';
import 'ui/screens/unlock_screen.dart';
import 'ui/theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = VaultController.create();
  runApp(MySecretsApp(controller: controller));
}

class MySecretsApp extends StatefulWidget {
  final VaultController controller;

  const MySecretsApp({super.key, required this.controller});

  @override
  State<MySecretsApp> createState() => _MySecretsAppState();
}

class _MySecretsAppState extends State<MySecretsApp> {
  late final AutoLockService autoLock;
  final _routes = _RouteTracker();
  final _messenger = GlobalKey<ScaffoldMessengerState>();
  late AppPhase _lastPhase = widget.controller.phase;

  @override
  void initState() {
    super.initState();
    autoLock = AutoLockService(
      inactivity: const Duration(seconds: 60),
      onLock: (reason) => widget.controller.lock(reason: reason),
      isOpen: () => _open,
    );
    widget.controller.autoLock = autoLock;
    widget.controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    final phase = widget.controller.phase;
    if (phase == _lastPhase) return;
    final wasUnlocked = _lastPhase == AppPhase.unlocked;
    _lastPhase = phase;
    if (_open) {
      autoLock.touch();
      return;
    }
    autoLock.disarm();
    if (wasUnlocked) {
      // Detail screens, sheets and dialogs live above the home route and
      // would otherwise stay visible over the lock screen.
      _routes.removeAllAboveHome();
      _messenger.currentState?.clearSnackBars();
    }
  }

  bool get _open =>
      widget.controller.phase == AppPhase.unlocked ||
      widget.controller.phase == AppPhase.enrollingGate;

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    widget.controller.autoLock = null;
    autoLock.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'mySecrets',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      scaffoldMessengerKey: _messenger,
      navigatorObservers: [_routes],
      builder: (context, child) {
        return Listener(
          onPointerDown: (_) => autoLock.touch(),
          onPointerMove: (_) => autoLock.touch(),
          child: child!,
        );
      },
      home: BootGate(controller: widget.controller),
    );
  }
}

class _RouteTracker extends NavigatorObserver {
  final List<Route<dynamic>> _stack = [];

  /// Removes routes at once, without the exit animation of a pop.
  void removeAllAboveHome() {
    for (final route in _stack.skip(1).toList().reversed) {
      navigator?.removeRoute(route);
    }
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) =>
      _stack.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (index >= 0 && newRoute != null) _stack[index] = newRoute;
  }
}

class BootGate extends StatefulWidget {
  final VaultController controller;

  const BootGate({super.key, required this.controller});

  @override
  State<BootGate> createState() => _BootGateState();
}

class _BootGateState extends State<BootGate> {
  VaultController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.bootstrap();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => switch (controller.phase) {
        AppPhase.loading => const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          ),
        AppPhase.failed => StartupErrorScreen(onRetry: controller.bootstrap),
        AppPhase.needsSetup => SetupScreen(
            onSetup: (p) => controller.setup(masterPassphrase: p),
          ),
        AppPhase.enrollingGate => EnrollGateScreen(
            biometricsAvailable: controller.biometricsAvailable,
            onEnroll: (pin) => controller.enrollGate(pin: pin),
            onSkip: controller.skipGateEnrollment,
          ),
        AppPhase.locked => controller.quickUnlockEnrolled
            ? GateScreen(controller: controller)
            : UnlockScreen(
                onUnlock: (p) => controller.unlock(masterPassphrase: p),
              ),
        AppPhase.unlocked => HomeScreen(controller: controller),
      },
    );
  }
}
