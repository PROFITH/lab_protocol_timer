import 'package:flutter/material.dart';

import '../app_version.dart';

/// The version in the bottom-right corner of the Research Monitor, small
/// and out of the way (the start screen has its own, with the log button).
class VersionCorner extends StatelessWidget {
  final Widget child;
  const VersionCorner({super.key, required this.child});

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        Positioned(
          right: 6,
          bottom: 2,
          child: IgnorePointer(
            child: Text(
              'LPT $appVersionName',
              key: const Key('version_corner'),
              style: TextStyle(
                fontSize: 10,
                color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.38),
                decoration: TextDecoration.none,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
