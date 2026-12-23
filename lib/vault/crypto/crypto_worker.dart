import 'dart:async';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

/// Runs CPU-heavy crypto on a background isolate so the UI keeps rendering.
///
/// [computation] is copied to the other isolate: create it inside a static or
/// top-level function so it only captures plain data.
Future<T> runCrypto<T>(FutureOr<T> Function() computation) async {
  if (debugRunCryptoInline) return computation();
  return Isolate.run(computation);
}

/// Widget tests run on a fake clock, where real isolates never complete.
@visibleForTesting
bool debugRunCryptoInline = false;
