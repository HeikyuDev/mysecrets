import 'dart:async';

import 'package:flutter/material.dart';

import '../../access/biometric_port.dart';
import '../../access/gate_controller.dart';
import '../../access/pin_service.dart';
import '../../app/vault_controller.dart';
import '../../vault/vault_service.dart';
import '../widgets/busy_button.dart';
import '../widgets/secret_field.dart';
import 'unlock_screen.dart';

class GateScreen extends StatefulWidget {
  final VaultController controller;

  const GateScreen({super.key, required this.controller});

  @override
  State<GateScreen> createState() => _GateScreenState();
}

class _GateScreenState extends State<GateScreen> with WidgetsBindingObserver {
  final _pin = TextEditingController();
  Timer? _countdown;
  bool _busy = false;
  bool _usePassphrase = false;
  bool _pinDisabled = false;
  int _waitSeconds = 0;
  String? _error;

  GateController get _gate => widget.controller.gate;
  bool get _biometrics => widget.controller.biometricsAvailable;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadPinStatus();
    // Covers being built after the app was resumed; the lifecycle callback
    // covers being built before.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _promptBiometricsIfOffered());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _promptBiometricsIfOffered();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _countdown?.cancel();
    _pin.dispose();
    super.dispose();
  }

  void _promptBiometricsIfOffered() {
    final state = WidgetsBinding.instance.lifecycleState;
    final visible = state == null || state == AppLifecycleState.resumed;
    if (!mounted || !visible || _busy || _usePassphrase) return;
    if (widget.controller.takeBiometricOffer()) _submitBiometrics();
  }

  Future<void> _loadPinStatus() async {
    try {
      final disabled = await _gate.isPinDisabled();
      final wait = await _gate.pinRetryAfterSeconds();
      if (!mounted) return;
      _pinDisabled = disabled;
      _startCountdown(wait);
    } catch (_) {
      // The next PIN attempt reads the wait again and reports the problem.
    }
  }

  void _startCountdown(int seconds) {
    _countdown?.cancel();
    setState(() => _waitSeconds = seconds);
    if (seconds <= 0) return;
    _countdown = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (_waitSeconds <= 1) timer.cancel();
      setState(() => _waitSeconds--);
    });
  }

  Future<void> _attempt(Future<GateDecision> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    var wait = 0;
    try {
      final decision = await action();
      wait = decision.retryAfterSeconds;
      if (decision.pinDisabled) _pinDisabled = true;
      if (!decision.unlocked) error = _messageFor(decision);
    } on QuickUnlockUnavailableException {
      error = 'Quick unlock is no longer available. '
          'Use your master passphrase.';
    } on VaultLockedException {
      error = 'Locked before finishing. Try again.';
    } catch (_) {
      error = 'Could not open the vault. Try again or use your '
          'master passphrase.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
      _pin.clear();
    });
    if (wait > 0) _startCountdown(wait);
  }

  String? _pinError() {
    if (_pinDisabled) {
      return 'PIN is turned off after ${GateController.maxPinAttempts} wrong '
          'attempts. Use ${_biometrics ? 'biometrics or ' : ''}your master '
          'passphrase.';
    }
    if (_waitSeconds > 0) {
      return '${_error ?? 'Too many attempts'} — wait $_waitSeconds s';
    }
    return _error;
  }

  String? _messageFor(GateDecision decision) => switch (decision.biometric) {
        null => 'Wrong PIN',
        BiometricResult.success || BiometricResult.canceled => null,
        BiometricResult.failed => 'Biometrics not recognized. Use your PIN.',
        BiometricResult.lockedOut =>
          'Biometrics are locked after too many attempts. Use your PIN.',
        BiometricResult.permanentlyUnavailable =>
          'Biometrics are not available right now. Use your PIN.',
      };

  Future<void> _submitPin() async {
    if (_pinDisabled || _waitSeconds > 0 || _pin.text.length != PinService.pinLength) return;
    final pin = _pin.text;
    await _attempt(() => widget.controller.unlockWithPin(pin));
  }

  Future<void> _submitBiometrics() =>
      _attempt(widget.controller.unlockWithBiometrics);

  @override
  Widget build(BuildContext context) {
    if (_usePassphrase) {
      return UnlockScreen(
        onUnlock: (p) => widget.controller.unlock(masterPassphrase: p),
        onUsePin: () => setState(() => _usePassphrase = false),
      );
    }
    final pinBlocked = _pinDisabled || _waitSeconds > 0;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Icon(Icons.lock, size: 64),
                const SizedBox(height: 8),
                Text('Unlock mySecrets',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 24),
                PinField(
                  controller: _pin,
                  label: 'PIN',
                  enabled: !_busy && !pinBlocked,
                  errorText: _pinError(),
                  onChanged: (v) {
                    if (v.length == PinService.pinLength) _submitPin();
                  },
                ),
                const SizedBox(height: 16),
                BusyButton(
                  busy: _busy,
                  label: 'Unlock with PIN',
                  onPressed: pinBlocked ? null : _submitPin,
                ),
                if (_biometrics) ...[
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _submitBiometrics,
                    icon: const Icon(Icons.fingerprint),
                    label: const Text('Use biometrics'),
                  ),
                ],
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() => _usePassphrase = true),
                  child: const Text('Use master passphrase'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
