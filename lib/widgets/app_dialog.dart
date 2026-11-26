import 'package:flutter/material.dart';

/// Standard app dialog.
///
/// Replaces the `awesome_dialog` package, which depended on the `rive`
/// animation engine and pulled ~7 MB of native libraries into the APK.
///
/// Mirrors the call shapes used in the app: optional icon, title, message,
/// and up to two actions (cancel on the left, primary on the right).
Future<void> showAppDialog(
  BuildContext context, {
  required String title,
  String? message,
  IconData? icon,
  Color? iconColor,
  String? cancelText,
  Color? cancelColor,
  VoidCallback? onCancel,
  String? okText,
  Color? okColor,
  VoidCallback? onOk,
}) {
  final theme = Theme.of(context);
  return showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: icon == null
          ? null
          : Icon(
              icon,
              size: 42,
              color: iconColor ?? theme.colorScheme.primary,
            ),
      title: Text(title),
      content: message == null ? null : Text(message),
      actions: [
        if (cancelText != null)
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              onCancel?.call();
            },
            child: Text(
              cancelText,
              style: cancelColor == null
                  ? null
                  : TextStyle(color: cancelColor),
            ),
          ),
        if (okText != null)
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: okColor ?? theme.colorScheme.primary,
            ),
            onPressed: () {
              Navigator.pop(ctx);
              onOk?.call();
            },
            child: Text(okText),
          ),
      ],
    ),
  );
}

/// Warning variant — amber icon, used by line/quota prompts.
Future<void> showWarningDialog(
  BuildContext context, {
  required String title,
  String? message,
  String? cancelText,
  VoidCallback? onCancel,
  String? okText,
  Color? okColor,
  VoidCallback? onOk,
}) => showAppDialog(
  context,
  title: title,
  message: message,
  icon: Icons.warning_amber_rounded,
  iconColor: Colors.amber.shade700,
  cancelText: cancelText,
  onCancel: onCancel,
  okText: okText,
  okColor: okColor,
  onOk: onOk,
);
