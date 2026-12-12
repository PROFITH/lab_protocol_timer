import 'package:flutter/material.dart';

import '../ui/app_theme.dart';

/// What is wrong with a sensor that is connected but does not give every
/// signal it should, and what the evaluator can do about it, on the spot.
///
/// Until v1.5.7 a Verity Sense that Windows had not paired was shown as
/// connected, in green, with its heart rate: the reason (and that the
/// accelerometer and the PPG were not arriving) was a message that went
/// away in a few seconds, and what came next was left to a notification of
/// Windows that does not always appear.
class LinkProblemBox extends StatelessWidget {
  const LinkProblemBox({
    super.key,
    required this.text,
    this.onOpenBluetooth,
    this.onForgetPairing,
    this.onRetry,
  });

  /// What happens and what to do, as the monitor words it.
  final String text;

  /// Opens the Bluetooth settings of Windows; null where pairing is not
  /// what is missing.
  final VoidCallback? onOpenBluetooth;

  /// Removes the pairing Windows holds and connects again; null unless the
  /// sensor is turning that pairing down.
  final VoidCallback? onForgetPairing;

  /// Connects again.
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final style = TextButton.styleFrom(
      foregroundColor: pal.on,
      visualDensity: VisualDensity.compact,
      // From the theme: a style of its own would lose the font of the app.
      textStyle: Theme.of(context).textTheme.labelLarge?.copyWith(fontSize: 12, fontWeight: FontWeight.w700),
    );
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 4, bottom: 4),
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      decoration: BoxDecoration(
        color: pal.warn.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: pal.warn.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber_rounded, size: 16, color: pal.warn),
              const SizedBox(width: 6),
              Expanded(
                child: Text(text, style: TextStyle(color: pal.on, fontSize: 12, height: 1.3)),
              ),
            ],
          ),
          Wrap(
            spacing: 4,
            children: [
              if (onOpenBluetooth != null)
                TextButton.icon(
                  style: style,
                  onPressed: onOpenBluetooth,
                  icon: const Icon(Icons.settings_bluetooth_rounded, size: 16),
                  label: const Text('Abrir Bluetooth de Windows'),
                ),
              if (onForgetPairing != null)
                TextButton.icon(
                  style: style,
                  onPressed: onForgetPairing,
                  icon: const Icon(Icons.link_off_rounded, size: 16),
                  label: const Text('Olvidar emparejamiento'),
                ),
              if (onRetry != null)
                TextButton.icon(
                  style: style,
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Reintentar'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
