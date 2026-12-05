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
        const SizedBox(height: 12),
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
          label: Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(groupCode == null ? 'Create Group' : 'Resume Group $groupCode'),
              if (groupCode == null) const Text("I'm the organiser", style: TextStyle(fontSize: 12)),
            ]),
          ),
        ),
        if (groupCode == null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: OutlinedButton.icon(
              onPressed: onJoin,
              icon: const Icon(Icons.groups_outlined),
              label: const Padding(
                padding: EdgeInsets.symmetric(vertical: 5),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text('Join Group'),
                  Text('I have a group code', style: TextStyle(fontSize: 12)),
                ]),
              ),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            _HomeShortcut(icon: Icons.insights_outlined, label: 'View Results', onPressed: onResults),
            _HomeShortcut(icon: Icons.settings_outlined, label: 'Settings', onPressed: onSettings),
            _HomeShortcut(
              icon: Icons.info_outline,
              label: 'About',
              onPressed: () => showAboutDialog(
                context: context,
                applicationName: 'Shape-ify',
                children: const [
                  Text('Compare ground orientations using observations of visible stars.'),
                ],
              ),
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

class _HomeShortcut extends StatelessWidget {
  const _HomeShortcut({required this.icon, required this.label, required this.onPressed});

  final IconData icon;
  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Expanded(child: Padding(
    padding: const EdgeInsets.symmetric(horizontal: 3),
    child: OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 20),
        Text(label, textAlign: TextAlign.center),
      ]),
    ),
  ));
}
