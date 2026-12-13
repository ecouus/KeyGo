import 'package:flutter/widgets.dart';
import 'package:prism_ui/prism_ui.dart';

/// A short note over the page, as iOS drops a banner from the top.
void showToast(
  BuildContext context,
  String text, {
  BannerLevel level = BannerLevel.info,
  VoidCallback? onTap,
}) {
  BannerHost.maybeOf(context)?.show(text, level: level, onTap: onTap);
}

/// An alert that asks to confirm: true once confirmed, false or null else.
Future<bool> showConfirm(
  BuildContext context, {
  required String title,
  required String message,
  String confirmText = '确定',
  String cancelText = '取消',
  bool destructive = false,
}) async {
  final confirmed = await showFloatingDialog<bool>(
    context: context,
    child: Builder(
      builder: (context) => AlertDialog(
        title: title,
        destructive: destructive,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(cancelText),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmText),
          ),
        ],
        child: Text(message),
      ),
    ),
  );
  return confirmed ?? false;
}

/// An alert that only tells, acknowledged with one button.
Future<void> showNotice(
  BuildContext context, {
  required String title,
  required String message,
  String confirmText = '好',
}) {
  return showFloatingDialog<void>(
    context: context,
    child: Builder(
      builder: (context) => AlertDialog(
        title: title,
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(confirmText),
          ),
        ],
        child: Text(message),
      ),
    ),
  );
}
