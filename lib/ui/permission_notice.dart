import 'package:flutter/material.dart';

Future<bool> confirmAndroidPermission(
  BuildContext context, {
  required String title,
  required String explanation,
}) async {
  if (Theme.of(context).platform != TargetPlatform.android) return true;
  return await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: Text(explanation),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Not now'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('Continue'),
        ),
      ],
    ),
  ) ?? false;
}
