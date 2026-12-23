import 'package:flutter/material.dart';

import '../../generator/passphrase_generator.dart';
import '../../generator/password_generator.dart';

/// Lets the user tune and preview a generated secret. Returns null when
/// dismissed.
Future<String?> showGeneratorSheet(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _GeneratorSheet(),
  );
}

class _GeneratorSheet extends StatefulWidget {
  const _GeneratorSheet();

  @override
  State<_GeneratorSheet> createState() => _GeneratorSheetState();
}

class _GeneratorSheetState extends State<_GeneratorSheet> {
  bool _passphrase = false;
  int _length = 20;
  int _words = 6;
  bool _upper = true;
  bool _lower = true;
  bool _digits = true;
  bool _symbols = true;
  late String _value = _generate();

  GeneratorConfig get _config => GeneratorConfig(
      length: _length,
      upper: _upper,
      lower: _lower,
      digits: _digits,
      symbols: _symbols);

  double get _bits => _passphrase
      ? PassphraseGenerator.entropyBits(_words)
      : PasswordGenerator.entropyBits(_config);

  String _generate() => _passphrase
      ? PassphraseGenerator.generate(words: _words)
      : PasswordGenerator.generate(_config);

  void _change(VoidCallback change) {
    setState(() {
      change();
      _value = _generate();
    });
  }

  Widget _classChip(String label, bool selected, ValueChanged<bool> apply) {
    final enabledCount =
        [_upper, _lower, _digits, _symbols].where((e) => e).length;
    final isLast = selected && enabledCount == 1;
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: isLast ? null : (v) => _change(() => apply(v)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final label = PasswordGenerator.labelFor(_bits).name;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, label: Text('Password')),
              ButtonSegment(value: true, label: Text('Passphrase')),
            ],
            selected: {_passphrase},
            onSelectionChanged: (s) => _change(() => _passphrase = s.first),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Text(
                  _value,
                  key: const Key('generated-value'),
                  style: Theme.of(context)
                      .textTheme
                      .titleMedium
                      ?.copyWith(fontFamily: 'monospace'),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh),
                tooltip: 'Generate another',
                onPressed: () => _change(() {}),
              ),
            ],
          ),
          Text('${_bits.round()} bits — $label',
              style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 16),
          if (_passphrase) ...[
            Text('Words: $_words'),
            Slider(
              value: _words.toDouble(),
              min: 3,
              max: 8,
              divisions: 5,
              label: '$_words',
              onChanged: (v) => _change(() => _words = v.round()),
            ),
          ] else ...[
            Text('Length: $_length'),
            Slider(
              value: _length.toDouble(),
              min: 8,
              max: 64,
              divisions: 56,
              label: '$_length',
              onChanged: (v) => _change(() => _length = v.round()),
            ),
            Wrap(
              spacing: 8,
              children: [
                _classChip('A-Z', _upper, (v) => _upper = v),
                _classChip('a-z', _lower, (v) => _lower = v),
                _classChip('0-9', _digits, (v) => _digits = v),
                _classChip('!@#', _symbols, (v) => _symbols = v),
              ],
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.pop(context, _value),
            child: Text(_passphrase ? 'Use this passphrase' : 'Use this password'),
          ),
        ],
      ),
    );
  }
}
