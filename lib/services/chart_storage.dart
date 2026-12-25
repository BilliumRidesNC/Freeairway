import 'dart:io';
import 'package:flutter/services.dart';

const _storage = MethodChannel('freeairway/storage');

Future<int?> availableBytes() async {
  if (!Platform.isAndroid) return null;
  try {
    final value = await _storage.invokeMethod<int>('availableBytes');
    return value != null && value >= 0 ? value : null;
  } on PlatformException {
    return null;
  } on MissingPluginException {
    return null;
  }
}

// The archive and extracted tiles coexist during verification. Leave room
// for filesystem block rounding, the catalog and the activation journal.
int installBudget(int bytes, int tiles) => 2 * bytes + 4096 * tiles + 16 * 1048576;

String size(int n) => n >= 1073741824
    ? '${(n / 1073741824).toStringAsFixed(2)} GiB'
    : '${(n / 1048576).toStringAsFixed(1)} MiB';
