import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../protocol/protocol_providers.dart';
import '../protocol/telemetry_bus.dart';
import '../protocol/telemetry_packet.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';
import '../../visualizers/fabrica/fabrica_arrangement_provider.dart';

/// Streamlined hardware Debug Panel.
///
/// Displays live robot telemetry and active hardware fault flags without
/// low-level BLE debugging clutter.
class DeveloperDebugScreen extends ConsumerWidget {
  const DeveloperDebugScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetryAsync = ref.watch(latestTelemetryProvider);
    final metricsAsync = ref.watch(telemetryMetricsProvider);
    final arrangement = ref.watch(fabricaArrangementProvider);
    final activeChannels = arrangement.motorizedPanels
        .map((p) => p.motorChannel)
        .whereType<int>()
        .where((ch) => ch >= 0 && ch < 16)
        .toSet()
        .toList()
      ..sort();
    final displayedChannels =
        activeChannels.isNotEmpty ? activeChannels : const [0, 1, 2, 3];

    final latestPacket =
        telemetryAsync.value ?? ref.read(telemetryBusProvider).latestPacket;
    final metrics =
        metricsAsync.value ?? ref.read(telemetryBusProvider).currentMetrics;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Debug Panel'),
      ),
      body: SafeArea(
        child: ListView(
          padding: AppTokens.paddingScreen,
          children: [
            _LiveTelemetryCard(
              latestPacket: latestPacket,
              metrics: metrics,
              activeChannels: displayedChannels,
            ),
            if (latestPacket != null) ...[
              const SizedBox(height: AppTokens.space12),
              _TelemetryFieldsTableCard(packet: latestPacket),
            ],
          ],
        ),
      ),
    );
  }
}

class _LiveTelemetryCard extends StatelessWidget {
  final TelemetryPacket? latestPacket;
  final TelemetryMetrics metrics;
  final List<int> activeChannels;

  const _LiveTelemetryCard({
    required this.latestPacket,
    required this.metrics,
    required this.activeChannels,
  });

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final packet = latestPacket;

    return Card(
      child: Padding(
        padding: AppTokens.paddingCard,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    'LIVE TELEMETRY',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: colors.cyan,
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: metrics.frequencyHz >= 5.0
                        ? colors.cyan.withValues(alpha: 0.2)
                        : colors.surfaceHighlight,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(
                      color: metrics.frequencyHz >= 5.0
                          ? colors.cyan
                          : colors.border,
                    ),
                  ),
                  child: Text(
                    '${metrics.frequencyHz.toStringAsFixed(1)} Hz',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: metrics.frequencyHz >= 5.0
                          ? colors.cyan
                          : colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTokens.space8),
            if (packet == null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  'Waiting for live robot telemetry...',
                  style: TextStyle(fontSize: 12, color: colors.textMuted),
                ),
              )
            else ...[
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: AppColors.stateColor(packet.systemState.value)
                          .withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: AppColors.stateColor(packet.systemState.value),
                      ),
                    ),
                    child: Text(
                      packet.systemState.displayName,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppColors.stateColor(packet.systemState.value),
                      ),
                    ),
                  ),
                  const SizedBox(width: AppTokens.space8),
                  Expanded(
                    child: Text(
                      'Seq: #${packet.sequenceCounter}  •  Drops: ${metrics.droppedPackets} (${metrics.dropRatePercent.toStringAsFixed(1)}%)',
                      style: TextStyle(
                        fontSize: 11,
                        color: colors.textSecondary,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.space8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(AppTokens.space8),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Wrap(
                  alignment: WrapAlignment.spaceEvenly,
                  spacing: AppTokens.space12,
                  runSpacing: AppTokens.space8,
                  children: [
                    for (final ch in activeChannels)
                      _AnglePill(
                        label: 'Ch ${ch + 1}',
                        angle: ch < packet.channelAngles.length
                            ? packet.channelAngles[ch]
                            : 0,
                      ),
                  ],
                ),
              ),
              const SizedBox(height: AppTokens.space8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Heap: ${packet.freeHeapKb} KB',
                    style: TextStyle(fontSize: 11, color: colors.textMuted),
                  ),
                  Text(
                    'Status: ${packet.lastCmdStatus.name.toUpperCase()}',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: packet.lastCmdStatus == CmdStatus.ok
                          ? colors.emerald
                          : colors.crimson,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppTokens.space8),
              _HardwareFaultsBanner(packet: packet),
            ],
          ],
        ),
      ),
    );
  }
}

class _HardwareFaultsBanner extends StatelessWidget {
  final TelemetryPacket packet;

  const _HardwareFaultsBanner({required this.packet});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final unknownBits = packet.errorCode &
        ~(TelemetryPacket.faultBitI2c |
            TelemetryPacket.faultBitNvs |
            TelemetryPacket.faultBitEstop);
    final hasAnyFault = packet.isI2cFault ||
        packet.isNvsFault ||
        packet.isEstopActive ||
        unknownBits != 0 ||
        packet.systemState == SystemState.error;

    final checks = <(String label, bool hasFault, String faultDetail)>[
      (
        'I²C Motor Driver (PCA9685)',
        packet.isI2cFault,
        'Not detected or bus error — check SDA/SCL, 3.3V & address 0x40.',
      ),
      (
        'NVS Flash Storage',
        packet.isNvsFault,
        'Unable to read/write flash presets.',
      ),
      (
        'Emergency Stop',
        packet.isEstopActive,
        'Latched — tap Clear E-Stop or any robot button to reset.',
      ),
    ];

    final borderColor = hasAnyFault
        ? colors.crimson.withValues(alpha: 0.6)
        : colors.emerald.withValues(alpha: 0.35);
    final bgColor = hasAnyFault
        ? colors.crimson.withValues(alpha: 0.1)
        : colors.emerald.withValues(alpha: 0.08);
    final headerColor = hasAnyFault ? colors.crimson : colors.emerald;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasAnyFault
                ? 'HARDWARE FAULTS (0x${packet.errorCode.toRadixString(16).toUpperCase().padLeft(2, '0')})'
                : 'HARDWARE CHECKS',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.bold,
              color: headerColor,
              letterSpacing: 0.6,
            ),
          ),
          const SizedBox(height: 6),
          for (final (label, hasFault, detail) in checks)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(
                    hasFault ? Icons.error_outline : Icons.check_circle_outline,
                    size: 15,
                    color: hasFault ? colors.crimson : colors.emerald,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          hasFault ? '$label — FAULT' : '$label — OK',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: hasFault ? colors.crimson : colors.emerald,
                          ),
                        ),
                        if (hasFault)
                          Text(
                            detail,
                            style: TextStyle(
                              fontSize: 10,
                              color: colors.textPrimary,
                              height: 1.25,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (unknownBits != 0 ||
              (packet.systemState == SystemState.error &&
                  !packet.isI2cFault &&
                  !packet.isNvsFault &&
                  !packet.isEstopActive))
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, size: 15, color: colors.crimson),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'Additional Fault (code 0x${packet.errorCode.toRadixString(16).toUpperCase().padLeft(2, '0')})',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: colors.crimson,
                    ),
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _TelemetryFieldsTableCard extends StatelessWidget {
  final TelemetryPacket packet;

  const _TelemetryFieldsTableCard({required this.packet});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    final rows = <(String field, String value)>[
      ('systemState', '${packet.systemState.displayName} (${packet.systemState.value})'),
      ('ledState', '${packet.ledState.name} (${packet.ledState.value})'),
      ('activeButtonId', packet.activeButtonId == 0 ? 'None (0)' : 'Button ${packet.activeButtonId}'),
      ('step', '${packet.currentStepIdx} / ${packet.totalSteps}'),
      ('stepProgressPct', '${packet.stepProgressPct}%'),
      ('elapsedStepTimeMs', '${packet.elapsedStepTimeMs} ms'),
      ('lastCmdStatus', '${packet.lastCmdStatus.name} (${packet.lastCmdStatus.value})'),
      ('freeHeapKb', '${packet.freeHeapKb} KB'),
      ('bleRssiDbm', '${packet.bleRssiDbm} dBm'),
      (
        'errorCode',
        '0x${packet.errorCode.toRadixString(16).toUpperCase().padLeft(2, '0')}',
      ),
      ('sequenceCounter', '#${packet.sequenceCounter}'),
    ];

    return Card(
      child: Padding(
        padding: AppTokens.paddingCard,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'TELEMETRY FIELDS (FAB2)',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: colors.cyan,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: AppTokens.space8),
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  color: colors.border.withValues(alpha: 0.5),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      rows[i].$1,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: colors.textSecondary,
                      ),
                    ),
                    Flexible(
                      child: Text(
                        rows[i].$2,
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: 'monospace',
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AnglePill extends StatelessWidget {
  final String label;
  final int angle;

  const _AnglePill({required this.label, required this.angle});

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 10,
            color: AppColors.of(context).textMuted,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          '$angle°',
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            fontFamily: 'monospace',
            color: AppColors.of(context).cyan,
          ),
        ),
      ],
    );
  }
}
