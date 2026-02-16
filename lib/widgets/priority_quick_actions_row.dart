import 'package:flutter/material.dart';

class PriorityQuickActionsRow extends StatelessWidget {
  const PriorityQuickActionsRow({
    super.key,
    required this.onCameraTap,
    required this.onPhoneTap,
    required this.onContactsTap,
    required this.onScheduleTap,
  });

  final VoidCallback onCameraTap;
  final VoidCallback onPhoneTap;
  final VoidCallback onContactsTap;
  final VoidCallback onScheduleTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final border = scheme.outlineVariant.withAlpha((0.45 * 255).round());
    final icon = scheme.onSurfaceVariant;

    Widget action({
      required IconData iconData,
      required String tooltip,
      required VoidCallback onTap,
    }) {
      return Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: scheme.surface,
              shape: BoxShape.circle,
              border: Border.all(color: border),
            ),
            child: Icon(iconData, color: icon, size: 20),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: scheme.surface.withAlpha((0.9 * 255).round()),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          action(
            iconData: Icons.photo_camera_outlined,
            tooltip: 'Camera',
            onTap: onCameraTap,
          ),
          action(
            iconData: Icons.call_outlined,
            tooltip: 'Phone',
            onTap: onPhoneTap,
          ),
          action(
            iconData: Icons.people_outline,
            tooltip: 'Contacts',
            onTap: onContactsTap,
          ),
          action(
            iconData: Icons.calendar_today_outlined,
            tooltip: 'Scheduling',
            onTap: onScheduleTap,
          ),
        ],
      ),
    );
  }
}
