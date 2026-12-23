import 'package:flutter/material.dart';

import '../../app/vault_controller.dart';
import '../../generator/password_generator.dart';
import '../../reminders/rotation_policy.dart';
import '../../vault/credential.dart';
import '../widgets/busy_button.dart';
import '../widgets/feedback.dart';
import '../widgets/generator_sheet.dart';
import '../widgets/secret_field.dart';

/// Creates a credential, or edits [existing]. Pops with the saved version.
class CredentialFormScreen extends StatefulWidget {
  final VaultController controller;
  final Credential? existing;

  const CredentialFormScreen(
      {super.key, required this.controller, this.existing});

  @override
  State<CredentialFormScreen> createState() => _CredentialFormScreenState();
}

class _CredentialFormScreenState extends State<CredentialFormScreen> {
  final _formKey = GlobalKey<FormState>();
  late final _platform =
      TextEditingController(text: widget.existing?.platform);
  late final _username =
      TextEditingController(text: widget.existing?.username);
  late final _password =
      TextEditingController(text: widget.existing?.password);
  late final _notes = TextEditingController(text: widget.existing?.notes);

  /// Null means "never remind".
  late int? _rotationDays = widget.existing == null
      ? RotationPolicy.defaultDays
      : widget.existing!.rotationPolicyDays;
  bool _busy = false;

  @override
  void dispose() {
    _platform.dispose();
    _username.dispose();
    _password.dispose();
    _notes.dispose();
    super.dispose();
  }

  static String? _required(String? v) =>
      (v == null || v.trim().isEmpty) ? 'Required' : null;

  Future<void> _generate() async {
    final sessionOpen = widget.controller.watchSession();
    final value = await showGeneratorSheet(context);
    if (value == null || !mounted || !sessionOpen()) return;
    setState(() => _password.text = value);
  }

  Future<void> _save() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    final sessionOpen = widget.controller.watchSession();
    setState(() => _busy = true);
    final platform = _platform.text.trim();
    final username = _username.text.trim();
    final notes = _notes.text.trim();
    final existing = widget.existing;
    try {
      final Credential saved;
      if (existing == null) {
        saved = await widget.controller.addCredential(
          platform: platform,
          username: username,
          password: _password.text,
          notes: notes.isEmpty ? null : notes,
          rotationPolicyDays: _rotationDays,
        );
      } else {
        saved = await widget.controller.updateCredential(existing.copyWith(
          platform: platform,
          username: username,
          password: _password.text,
          notes: notes,
          clearNotes: notes.isEmpty,
          rotationPolicyDays: _rotationDays,
          clearRotationPolicy: _rotationDays == null,
        ));
      }
      if (mounted && sessionOpen()) Navigator.pop(context, saved);
    } catch (_) {
      if (!mounted || !sessionOpen()) return;
      setState(() => _busy = false);
      showMessage(context, 'Could not save. Nothing was changed.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final presets = {
      ...RotationPolicy.presets,
      ?widget.existing?.rotationPolicyDays,
    }.toList()
      ..sort();
    final bits = PasswordGenerator.estimateBits(_password.text);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        title: Text(
            widget.existing == null ? 'New credential' : 'Edit credential'),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Form(
            key: _formKey,
            // Typing on the on-screen keyboard sends no pointer events.
            onChanged: () => widget.controller.autoLock?.touch(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _platform,
                  textCapitalization: TextCapitalization.words,
                  validator: _required,
                  decoration: const InputDecoration(
                      labelText: 'Platform (e.g. GitHub)'),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _username,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.emailAddress,
                  validator: _required,
                  decoration:
                      const InputDecoration(labelText: 'Username or email'),
                ),
                const SizedBox(height: 12),
                SecretField(
                  controller: _password,
                  label: 'Password',
                  validator: (v) =>
                      (v == null || v.isEmpty) ? 'Required' : null,
                  onChanged: (_) => setState(() {}),
                  action: IconButton(
                    icon: const Icon(Icons.casino_outlined),
                    tooltip: 'Generate strong password',
                    onPressed: _generate,
                  ),
                ),
                const SizedBox(height: 4),
                if (_password.text.isNotEmpty)
                  Text(
                    'Up to ${bits.round()} bits — '
                    '${PasswordGenerator.labelFor(bits).name}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                const SizedBox(height: 12),
                DropdownButtonFormField<int?>(
                  initialValue: _rotationDays,
                  decoration: const InputDecoration(
                      labelText: 'Remind me to rotate every'),
                  items: [
                    for (final days in presets)
                      DropdownMenuItem(value: days, child: Text('$days days')),
                    const DropdownMenuItem(child: Text('Never')),
                  ],
                  onChanged: (v) => setState(() => _rotationDays = v),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _notes,
                  minLines: 2,
                  maxLines: 6,
                  decoration:
                      const InputDecoration(labelText: 'Notes (optional)'),
                ),
                const SizedBox(height: 16),
                BusyButton(
                  busy: _busy,
                  label: widget.existing == null
                      ? 'Save credential'
                      : 'Save changes',
                  onPressed: _save,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
