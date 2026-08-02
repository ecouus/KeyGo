import 'package:flutter/services.dart';

class PlatformInstallationService {
  const PlatformInstallationService({MethodChannel? channel})
    : _channel =
          channel ?? const MethodChannel('aggregate_search/app_launcher');

  final MethodChannel _channel;

  Future<bool> isInstalled(String packageName) async {
    final normalized = packageName.trim();
    if (normalized.isEmpty) return false;
    return await _channel.invokeMethod<bool>('isPackageInstalled', {
          'packageName': normalized,
        }) ??
        false;
  }

  /// Queries each distinct non-empty package once and returns false when the
  /// native side cannot determine its status.
  Future<Map<String, bool>> installationStatus(
    Iterable<String> packageNames,
  ) async {
    final unique = packageNames
        .map((value) => value.trim())
        .where((value) => value.isNotEmpty)
        .toSet();
    final entries = await Future.wait(
      unique.map((packageName) async {
        try {
          return MapEntry(packageName, await isInstalled(packageName));
        } on PlatformException {
          return MapEntry(packageName, false);
        } on MissingPluginException {
          return MapEntry(packageName, false);
        }
      }),
    );
    return Map.fromEntries(entries);
  }
}
