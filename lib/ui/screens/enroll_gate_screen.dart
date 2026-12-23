import 'package:flutter/material.dart';

import '../../access/pin_service.dart';
import '../widgets/busy_button.dart';
import '../widgets/secret_field.dart';

class EnrollGateScreen extends StatefulWidget {
  final bool biometricsAvailable;
  final Future<void> Function(String pin) onEnroll;
  final Future<void> Function() onSkip;

  const EnrollGateScreen({
    super.key,
    required this.biometricsAvailable,
    required this.onEnroll,
    required this.onSkip,
  });

  @override
  State<EnrollGateScreen> createState() => _EnrollGateScreenState();
}

class _EnrollGateScreenState extends State<EnrollGateScreen> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_pin.text.length != PinService.pinLength) {
      setState(() => _error = 'The PIN needs 6 digits');
      return;
    }
    if (_pin.text != _confirm.text) {
      setState(() => _error = 'PINs do not match');
      return;
    }
    await _run(() => widget.onEnroll(_pin.text));
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Could not finish. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Quick unlock',
                    style: Theme.of(context).textTheme.headlineSmall),
                const SizedBox(height: 8),
                Text(
                  'Choose a 6-digit PIN so you do not have to type your '
                  'master passphrase every time.'
                  '${widget.biometricsAvailable ? ' Your fingerprint or face will work too.' : ''}',
                ),
                const SizedBox(height: 24),
                PinField(
                    controller: _pin, label: 'Create PIN', enabled: !_busy),
                const SizedBox(height: 12),
                PinField(
                  controller: _confirm,
                  label: 'Confirm PIN',
                  enabled: !_busy,
                  errorText: _error,
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 24),
                BusyButton(
                    busy: _busy,
                    label: 'Enable quick unlock',
                    onPressed: _submit),
                const SizedBox(height: 8),
                TextButton(
                  onPressed: _busy ? null : () => _run(widget.onSkip),
                  child: const Text('Skip for now'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
