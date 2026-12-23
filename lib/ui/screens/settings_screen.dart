import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../access/pin_service.dart';
import '../../app/vault_controller.dart';
import '../../vault/crypto/vault_header.dart';
import '../widgets/feedback.dart';
import '../widgets/passphrase_dialog.dart';
import '../widgets/secret_field.dart';

class SettingsScreen extends StatefulWidget {
  final VaultController controller;

  const SettingsScreen({super.key, required this.controller});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  VaultController get _controller => widget.controller;

  Future<String?> _askPassphrase(String title, String message) =>
      askPassphrase(
        context,
        title: title,
        message: message,
        onActivity: _controller.autoLock?.touch,
      );

  /// The file picker sends the app to the background, which would normally
  /// lock the vault halfway through.
  Future<T> _withSystemScreen<T>(Future<T> Function() task) =>
      _controller.autoLock?.runExternalTask(task) ?? task();

  /// Shows progress while [action] runs, then the message it returns.
  Future<void> _run(
      Future<String?> Function() action, String failureMessage) async {
    if (_busy) return;
    final sessionOpen = _controller.watchSession();
    setState(() => _busy = true);
    String? message;
    try {
      message = await action();
    } on WrongPassphraseException {
      message = 'Wrong passphrase';
    } on VaultHeaderException {
      message = 'This is not a valid mySecrets backup';
    } catch (_) {
      message = failureMessage;
    }
    if (!mounted || !sessionOpen()) return;
    setState(() => _busy = false);
    if (message != null) showMessage(context, message);
  }

  Future<void> _export() async {
    final sessionOpen = _controller.watchSession();
    final passphrase = await _askPassphrase(
      'Export backup',
      'The file is encrypted with your master passphrase. You will need it '
          'to restore the backup.',
    );
    if (passphrase == null || !mounted || !sessionOpen()) return;
    await _run(() async {
      final bytes =
          await _controller.exportEncrypted(masterPassphrase: passphrase);
      if (!sessionOpen()) return null;
      final date = DateTime.now().toIso8601String().substring(0, 10);
      final saved = await _withSystemScreen(() => _controller.backupFiles
          .save(fileName: 'mysecrets-$date.mysenc', bytes: bytes));
      return saved ? 'Backup saved' : null;
    }, 'Could not save the backup');
  }

  Future<void> _import() async {
    final sessionOpen = _controller.watchSession();
    Uint8List? file;
    await _run(() async {
      file = await _withSystemScreen(_controller.backupFiles.open);
      return null;
    }, 'Could not read the file');
    final bytes = file;
    if (bytes == null || !mounted || !sessionOpen()) return;
    final passphrase = await _askPassphrase(
      'Import backup',
      'Enter the master passphrase this backup was created with.',
    );
    if (passphrase == null || !mounted || !sessionOpen()) return;
    await _run(() async {
      final result = await _controller.importEncrypted(
          masterPassphrase: passphrase, file: bytes);
      return 'Imported: ${result.added} new, ${result.updated} updated, '
          '${result.unchanged} unchanged';
    }, 'Could not import. Nothing was changed.');
  }

  Future<void> _changePin() async {
    final sessionOpen = _controller.watchSession();
    final passphrase = await _askPassphrase(
        'Set a PIN', 'Confirm your master passphrase first.');
    if (passphrase == null || !mounted || !sessionOpen()) return;
    final pin = await showDialog<String>(
      context: context,
      builder: (_) => _NewPinDialog(onActivity: _controller.autoLock?.touch),
    );
    if (pin == null || !mounted || !sessionOpen()) return;
    await _run(() async {
      await _controller.changePin(masterPassphrase: passphrase, pin: pin);
      return 'PIN saved';
    }, 'Could not save the PIN');
  }

  Future<void> _disableQuickUnlock() => _run(() async {
        await _controller.disableQuickUnlock();
        return 'Quick unlock is off';
      }, 'Could not turn off quick unlock');

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final enrolled = _controller.quickUnlockEnrolled;
        return Scaffold(
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            title: const Text('Settings'),
            bottom: _busy
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(4),
                    child: LinearProgressIndicator(),
                  )
                : null,
          ),
          body: ListView(
            children: [
              ListTile(
                enabled: !_busy,
                leading: const Icon(Icons.pin_outlined),
                title: Text(enrolled ? 'Change PIN' : 'Set up quick unlock'),
                subtitle: Text(enrolled
                    ? 'Quick unlock is on'
                    : 'Unlock with a PIN or biometrics'),
                onTap: _changePin,
              ),
              if (enrolled)
                ListTile(
                  enabled: !_busy,
                  leading: const Icon(Icons.no_encryption_outlined),
                  title: const Text('Turn off quick unlock'),
                  subtitle:
                      const Text('Always ask for the master passphrase'),
                  onTap: _disableQuickUnlock,
                ),
              const Divider(),
              ListTile(
                enabled: !_busy,
                leading: const Icon(Icons.upload_file_outlined),
                title: const Text('Export encrypted backup'),
                subtitle: const Text('Save a .mysenc file'),
                onTap: _export,
              ),
              ListTile(
                enabled: !_busy,
                leading: const Icon(Icons.download_outlined),
                title: const Text('Import backup'),
                subtitle: const Text(
                    'Adds to this vault; the newest version of each '
                    'credential is kept'),
                onTap: _import,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _NewPinDialog extends StatefulWidget {
  final VoidCallback? onActivity;

  const _NewPinDialog({this.onActivity});

  @override
  State<_NewPinDialog> createState() => _NewPinDialogState();
}

class _NewPinDialogState extends State<_NewPinDialog> {
  final _pin = TextEditingController();
  final _confirm = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _pin.dispose();
    _confirm.dispose();
    super.dispose();
  }

  void _submit() {
    if (_pin.text.length != PinService.pinLength) {
      setState(() => _error = 'The PIN needs 6 digits');
    } else if (_pin.text != _confirm.text) {
      setState(() => _error = 'PINs do not match');
    } else {
      Navigator.pop(context, _pin.text);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('New PIN'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PinField(
            controller: _pin,
            label: 'New PIN',
            autofocus: true,
            onChanged: (_) => widget.onActivity?.call(),
          ),
          const SizedBox(height: 8),
          PinField(
            controller: _confirm,
            label: 'Confirm PIN',
            errorText: _error,
            onChanged: (_) => widget.onActivity?.call(),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel')),
        TextButton(onPressed: _submit, child: const Text('Save')),
      ],
    );
  }
}
