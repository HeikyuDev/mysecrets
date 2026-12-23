import 'package:flutter/material.dart';

import '../widgets/busy_button.dart';
import '../widgets/secret_field.dart';

class UnlockScreen extends StatefulWidget {
  /// Returns false on a wrong passphrase and throws on any other problem.
  final Future<bool> Function(String masterPassphrase) onUnlock;

  /// Shown as "Use PIN instead" when quick unlock is available.
  final VoidCallback? onUsePin;

  const UnlockScreen({super.key, required this.onUnlock, this.onUsePin});

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final _pass = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _pass.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy || _pass.text.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    String? error;
    try {
      if (!await widget.onUnlock(_pass.text)) error = 'Wrong passphrase';
    } catch (_) {
      error = 'Could not open the vault. Your passphrase may be right: '
          'try again.';
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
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
                SecretField(
                  controller: _pass,
                  label: 'Master passphrase',
                  errorText: _error,
                  autofocus: true,
                  onSubmitted: (_) => _submit(),
                ),
                const SizedBox(height: 24),
                BusyButton(busy: _busy, label: 'Unlock', onPressed: _submit),
                if (widget.onUsePin != null) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: _busy ? null : widget.onUsePin,
                    child: const Text('Use PIN instead'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
