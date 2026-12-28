import 'package:flutter/material.dart';

import '../models/activity_battery.dart';
import '../session/protocol_engine.dart';
import 'setup_format.dart';
import '../ui/app_theme.dart';

Color get _accent => Palette.current.accent;

/// "Configuración de la sesión" block of the participant screen: protocol
/// list, what the chosen protocol contains and the buttons to edit it.
class SessionSetupCard extends StatelessWidget {
  /// Base protocols and protocols saved on this computer.
  final List<ActivityBattery> protocols;

  /// Protocol of this session, possibly edited; null for numbered
  /// activities without a protocol.
  final ActivityBattery? battery;

  /// The chosen protocol differs from the saved one with the same ID.
  final bool modified;

  /// Line about what was loaded automatically (remembered sensors...).
  final String? note;

  final bool loading;
  final ValueChanged<String?> onSelect;
  final VoidCallback onEdit;
  final VoidCallback onImport;
  final VoidCallback? onReset;
  final VoidCallback? onDeleteCustom;

  /// Changes the sync cue of this session (clap or jump).
  final ValueChanged<SyncKind>? onSyncKind;

  /// Sensors without a serial number, counted by the caller (the serials
  /// are typed per participant); null counts those of [battery].
  final int? missingSerials;

  const SessionSetupCard({
    super.key,
    required this.protocols,
    required this.battery,
    required this.modified,
    required this.note,
    required this.loading,
    required this.onSelect,
    required this.onEdit,
    required this.onImport,
    this.onReset,
    this.onDeleteCustom,
    this.onSyncKind,
    this.missingSerials,
  });

  /// How many cues the session gives by itself and, when the activities
  /// choose them, which.
  static String _syncSummary(ActivityBattery battery) {
    final planned = battery.plannedSyncs(minSeconds: ProtocolEngine.minStaticForAutoCue);
    String describe(PlannedSync s) {
      final name = battery.activityAt(s.activityIndex)!.name;
      final where = '${s.before ? 'antes' : 'después'} de «$name» (${s.activityIndex})';
      return s.mark == null ? where : '${s.mark!.label.toLowerCase()} $where';
    }

    final n = planned.cues.length;
    final listed = n > 0 && n <= 6 ? ': ${planned.cues.map(describe).join('; ')}' : '';
    return [
      n == 0
          ? 'La sesión no pide ninguna sola: solo con el botón.'
          : 'La sesión pide $n ${n == 1 ? 'vez' : 'veces'}$listed.',
      if (battery.sync.auto == AutoSync.marked && n > 0)
        'Palmada o Salto de arriba vale para el botón del Research Monitor.',
      if (planned.tooShort.isNotEmpty)
        'No saldrá: ${planned.tooShort.map(describe).join('; ')}. '
            'La pausa tiene que durar ${ProtocolEngine.minStaticForAutoCue} s o más.',
    ].join(' ');
  }

  @override
  Widget build(BuildContext context) {
    final current = battery;
    final ids = protocols.map((p) => p.protocolId).toSet();
    final items = <DropdownMenuItem<String?>>[
      for (final p in protocols)
        DropdownMenuItem(
          value: p.protocolId,
          child: Text(
            p.protocolId == current?.protocolId && modified
                ? '${p.displayName} (modificado)'
                : p.displayName,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      if (current != null && !ids.contains(current.protocolId))
        DropdownMenuItem(
          value: current.protocolId,
          child: Text(
            '${current.displayName} (importado)',
            overflow: TextOverflow.ellipsis,
          ),
        ),
      const DropdownMenuItem(
        value: null,
        child: Text('Sin protocolo (actividades numeradas)'),
      ),
    ];

    final missingSerials = this.missingSerials ??
        current?.sensors
            .where((s) => s.connection != 'video' && !s.hasSerial)
            .length ??
        0;
    final calibrations =
        current?.activities.where((a) => a.isCalibration).length ?? 0;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: context.pal.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.pal.on12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'CONFIGURACIÓN DE LA SESIÓN',
            style: TextStyle(
              color: _accent,
              fontSize: 12,
              fontWeight: FontWeight.bold,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(height: 10),
          if (loading)
            const LinearProgressIndicator()
          else
            DropdownButtonFormField<String?>(
              initialValue: current?.protocolId,
              key: ValueKey('${current?.protocolId}|$modified|${protocols.length}'),
              isExpanded: true,
              dropdownColor: context.pal.surface,
              style: TextStyle(
                color: context.pal.on,
                fontWeight: FontWeight.bold,
                fontSize: 14,
              ),
              decoration: InputDecoration(
                labelText: 'PROTOCOLO DE ACTIVIDADES',
                labelStyle: TextStyle(color: context.pal.on60, fontSize: 12),
                prefixIcon: Icon(
                  Icons.playlist_add_check_rounded,
                  color: _accent,
                  size: 20,
                ),
                filled: true,
                fillColor: context.pal.panel,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
              items: items,
              onChanged: onSelect,
            ),
          const SizedBox(height: 10),
          if (current != null) ...[
            Text(
              '${current.activities.length - calibrations} actividades'
              '${calibrations > 0 ? ' y $calibrations cajas de calibración' : ''}'
              ' · ${formatSeconds(current.plannedSeconds())} previstos sin esperas',
              style: TextStyle(color: context.pal.on70),
            ),
            const SizedBox(height: 4),
            Text(
              current.sensors.isEmpty
                  ? 'Sin sensores configurados'
                  : '${current.sensors.length} sensores: '
                      '${current.sensors.map((s) => '${s.deviceName} (${s.placementLabel ?? '?'})').join(', ')}',
              style: TextStyle(color: context.pal.on54, fontSize: 12),
            ),
            if (missingSerials > 0)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '$missingSerials sensor${missingSerials > 1 ? 'es' : ''} sin número de serie',
                  style: TextStyle(color: context.pal.warn, fontSize: 12),
                ),
              ),
            if (onSyncKind != null) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    'SINCRONIZACIÓN',
                    style: TextStyle(
                      color: context.pal.on60,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 12),
                  SegmentedButton<SyncKind>(
                    showSelectedIcon: false,
                    segments: [
                      for (final kind in SyncKind.values)
                        ButtonSegment(
                          value: kind,
                          label: Text(kind.label,
                              key: ValueKey('sync_kind_${kind.name}')),
                        ),
                    ],
                    selected: {current.sync.kind},
                    onSelectionChanged: (s) => onSyncKind!(s.first),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                current.sync.kind == SyncKind.jump
                    ? 'Un salto con los pies juntos, que notan todos los '
                        'sensores. Tumbado, sentado, en bicicleta y al '
                        'sentarse y levantarse se mantiene la palmada.'
                    : 'Una palmada seca muñeca contra muñeca, con la muñeca '
                        'de abajo apoyada en el muslo.',
                style: TextStyle(color: context.pal.on54, fontSize: 12),
              ),
              const SizedBox(height: 4),
              Text(
                _syncSummary(current),
                key: const ValueKey('sync_summary'),
                style: TextStyle(color: context.pal.on60, fontSize: 12),
              ),
            ],
          ] else
            Text(
              'Todas las actividades duran lo que diga el Research Monitor y no '
              'se escriben sensores en el manifiesto.',
              style: TextStyle(color: context.pal.on54),
            ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Row(
                children: [
                  Icon(Icons.history_rounded, size: 16, color: _accent),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      note!,
                      style: TextStyle(color: _accent, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (current != null)
                FilledButton.tonalIcon(
                  onPressed: onEdit,
                  icon: const Icon(Icons.tune_rounded),
                  label: const Text('Editar actividades y sensores'),
                ),
              OutlinedButton.icon(
                onPressed: onImport,
                icon: const Icon(Icons.file_open_outlined),
                label: const Text('Importar JSON'),
              ),
              if (onReset != null)
                TextButton(
                  onPressed: onReset,
                  child: const Text('Deshacer cambios'),
                ),
              if (onDeleteCustom != null)
                TextButton(
                  onPressed: onDeleteCustom,
                  style: TextButton.styleFrom(foregroundColor: context.pal.bad),
                  child: const Text('Borrar protocolo guardado'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
