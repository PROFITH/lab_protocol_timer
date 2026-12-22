import 'dart:async';

import 'package:flutter/material.dart';

import '../services/ble_scanner.dart';
import '../services/ble_search_report.dart';
import '../ui/app_theme.dart';

/// The Bluetooth search of a live device as both windows show it: what the
/// search is doing, the units found and, when the unit of the device sheet
/// does not appear, what to check.
class BleSearchView extends StatelessWidget {
  const BleSearchView({super.key, required this.report, required this.onLink});

  final BleSearchReport report;
  final void Function(BleSearchEntry entry) onLink;

  /// Size of the dialog content that holds the list and the advice.
  static const Size contentSize = Size(480, 420);

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    final problem = report.problem;
    final missing = report.missing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (problem != null)
          _Box(
            key: const ValueKey('ble-problem'),
            color: pal.bad,
            icon: Icons.bluetooth_disabled_rounded,
            title: problem,
          )
        else
          Row(
            children: [
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2, color: pal.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  report.status.isEmpty ? 'Buscando dispositivos Bluetooth…' : report.status,
                  key: const ValueKey('ble-status'),
                  style: TextStyle(color: pal.on54, fontSize: 12),
                ),
              ),
            ],
          ),
        const SizedBox(height: 8),
        Expanded(
          child: report.entries.isEmpty
              ? Center(
                  child: Text(
                    problem == null ? 'Aún no hay ninguna unidad que vincular.' : '',
                    style: TextStyle(color: pal.on38, fontSize: 12),
                  ),
                )
              : ListView(
                  children: [
                    for (final entry in report.entries)
                      ListTile(
                        key: ValueKey('ble-${entry.id}'),
                        dense: true,
                        leading: Icon(
                          entry.match == 0 ? Icons.verified_rounded : Icons.favorite,
                          color: entry.match <= 1 ? pal.bad : pal.on24,
                        ),
                        title: Text(
                          entry.name,
                          style: TextStyle(
                            color: entry.match <= 1 ? pal.on : pal.on54,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        subtitle: Text(entry.detail, style: TextStyle(color: pal.on38, fontSize: 11)),
                        trailing: FilledButton(
                          onPressed: () => onLink(entry),
                          child: const Text('Vincular'),
                        ),
                      ),
                  ],
                ),
        ),
        if (missing != null) ...[
          const SizedBox(height: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 190),
            child: SingleChildScrollView(
              child: _Box(
                key: const ValueKey('ble-missing'),
                color: pal.warn,
                icon: Icons.help_outline_rounded,
                title: '$missing. Comprueba, por este orden:',
                lines: report.advice,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// [BleSearchView] of a search in this window: rebuilt when the search
/// sees something and twice a second, since the report counts the seconds.
class BleSearchLive extends StatefulWidget {
  const BleSearchLive({super.key, required this.report, required this.onLink});

  final BleSearchReport Function() report;
  final void Function(BleSearchEntry entry) onLink;

  @override
  State<BleSearchLive> createState() => _BleSearchLiveState();
}

class _BleSearchLiveState extends State<BleSearchLive> {
  Timer? _tick;

  void _refresh() {
    if (mounted) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    BleScanner.instance.addListener(_refresh);
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) => _refresh());
  }

  @override
  void dispose() {
    _tick?.cancel();
    BleScanner.instance.removeListener(_refresh);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => BleSearchView(report: widget.report(), onLink: widget.onLink);
}

class _Box extends StatelessWidget {
  const _Box({super.key, required this.color, required this.icon, required this.title, this.lines = const []});

  final Color color;
  final IconData icon;
  final String title;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final pal = context.pal;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(color: pal.on, fontSize: 12, fontWeight: FontWeight.w700)),
                for (final (i, line) in lines.indexed)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text('${i + 1}. $line', style: TextStyle(color: pal.on70, fontSize: 12)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
