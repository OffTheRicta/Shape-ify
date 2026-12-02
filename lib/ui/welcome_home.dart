import 'package:flutter/material.dart';

class WelcomeHome extends StatelessWidget {
  final VoidCallback onGroup;
  final VoidCallback onJoin;
  final VoidCallback onResults;
  final VoidCallback onSettings;
  final String? groupCode;
  final String? error;
  final bool hasLocation;

  const WelcomeHome({
    super.key,
    required this.onGroup,
    required this.onJoin,
    required this.onResults,
    required this.onSettings,
    this.groupCode,
    this.error,
    required this.hasLocation,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Image.asset('assets/shapeify-mark.png', width: 72,
              excludeFromSemantics: true),
            const SizedBox(width: 8),
            Flexible(child: Text('Shape-ify', style: theme.textTheme.headlineMedium?.copyWith(
              fontWeight: FontWeight.w800, fontStyle: FontStyle.italic))),
          ],
        ),
        const SizedBox(height: 6),
        Text('Measure • Construct • Conclude', textAlign: TextAlign.center, style: theme.textTheme.titleSmall),
        const SizedBox(height: 18),
        ClipRRect(
          borderRadius: BorderRadius.circular(18),
          child: AspectRatio(
            aspectRatio: 898 / 438,
            child: Image.asset('assets/shapeify-earthrise.jpg', fit: BoxFit.cover,
              excludeFromSemantics: true),
          ),
        ),
        const SizedBox(height: 10),
        Text('Turn real-world observations into surface geometry',
          textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
        const SizedBox(height: 16),
        if (error != null) Text(error!, style: TextStyle(color: theme.colorScheme.error)),
        FilledButton.icon(
          onPressed: onGroup,
          icon: Icon(groupCode == null ? Icons.group_add_outlined : Icons.group_outlined),
          label: Text(groupCode == null ? 'Create Group' : 'Resume Group $groupCode'),
        ),
        if (groupCode == null)
          OutlinedButton.icon(
            onPressed: onJoin,
            icon: const Icon(Icons.login),
            label: const Text('Join Group'),
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            TextButton(onPressed: onResults, child: const Text('View Results')),
            TextButton(onPressed: onSettings, child: const Text('Settings')),
            TextButton(
              onPressed: () => showAboutDialog(
                context: context,
                applicationName: 'Shape-ify',
                children: const [
                  Text('Compare ground orientations using observations of visible stars.'),
                ],
              ),
              child: const Text('About'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          hasLocation
              ? 'GPS ready · Sensors checked at capture · Stars chosen in group'
              : 'GPS checked during setup · Sensors checked at capture · Stars chosen in group',
          style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
      ],
    );
  }
}
