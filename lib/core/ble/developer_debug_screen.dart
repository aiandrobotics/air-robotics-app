import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../../ui_engine/widget_catalog/jog_slider_bank_widget.dart';
import '../../ui_engine/widget_catalog/telemetry_strip_chart_widget.dart';
import '../profile/device_profile.dart';
import '../profile/profile_providers.dart';
import '../protocol/protocol_providers.dart';
import '../protocol/telemetry_bus.dart';
import '../protocol/telemetry_packet.dart';
import '../theme/app_colors.dart';
import '../theme/app_tokens.dart';

/// Streamlined hardware Debug Panel.
///
/// Provides manual servo calibration (jog sliders & Home All) alongside
/// live robot telemetry, real-time motor trajectory plotting, and active
/// device profile details without low-level BLE debugging clutter.
class DeveloperDebugScreen extends ConsumerWidget {
  const DeveloperDebugScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetryAsync = ref.watch(latestTelemetryProvider);
    final metricsAsync = ref.watch(telemetryMetricsProvider);
    final activeProfile = ref.watch(activeProfileProvider);

    final latestPacket =
        telemetryAsync.value ?? ref.read(telemetryBusProvider).latestPacket;
    final metrics =
        metricsAsync.value ?? ref.read(telemetryBusProvider).currentMetrics;
    final l10n = AppLocalizations.of(context);

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Debug Panel'),
          bottom: TabBar(
            indicatorColor: AppColors.of(context).cyan,
            labelColor: AppColors.of(context).cyan,
            unselectedLabelColor: AppColors.of(context).textSecondary,
            tabs: [
              Tab(
                height: 44,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.build_outlined, size: 17),
                    const SizedBox(width: 6),
                    Text(l10n?.tabCalibrator ?? 'Calibrate'),
                  ],
                ),
              ),
              Tab(
                height: 44,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.monitor_heart_outlined, size: 17),
                    const SizedBox(width: 6),
                    Text(l10n?.tabDiagnostics ?? 'Diagnostics'),
                  ],
                ),
              ),
            ],
          ),
        ),
        body: SafeArea(
          child: TabBarView(
            children: [
              // Tab 1: Servo Calibration / Manual Jog
              ListView(
                padding: AppTokens.paddingScreen,
                children: const [
                  JogSliderBankWidget(
                    config: AirWidgetConfig(
                      type: 'jog-slider-bank',
                      title: 'Servo Manual Jog',
                      props: {'drag_throttle_ms': 50},
                    ),
                  ),
                ],
              ),

              // Tab 2: Live Robot Telemetry, Trajectory Chart & Profile Info
              ListView(
                padding: AppTokens.paddingScreen,
                children: [
                  _LiveTelemetryCard(
                    latestPacket: latestPacket,
                    metrics: metrics,
                  ),
                  const SizedBox(height: AppTokens.space12),
                  const TelemetryStripChartWidget(
                    config: AirWidgetConfig(
                      type: 'telemetry-strip-chart',
                      title: 'Trajectory Chart',
                      props: {'window_seconds': 10},
                    ),
                  ),
                  const SizedBox(height: AppTokens.space12),
                  _ActiveDeviceProfileCard(profile: activeProfile),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveTelemetryCard extends StatelessWidget {
  final TelemetryPacket? latestPacket;
  final TelemetryMetrics metrics;

  const _LiveTelemetryCard({
    required this.latestPacket,
    required this.metrics,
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
                padding: const EdgeInsets.all(AppTokens.space8),
                decoration: BoxDecoration(
                  color: colors.background,
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: colors.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceAround,
                  children: [
                    _AnglePill(label: 'Ch 1', angle: packet.channelAngles[0]),
                    _AnglePill(label: 'Ch 2', angle: packet.channelAngles[1]),
                    _AnglePill(label: 'Ch 3', angle: packet.channelAngles[2]),
                    _AnglePill(label: 'Ch 4', angle: packet.channelAngles[3]),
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
            ],
          ],
        ),
      ),
    );
  }
}

class _ActiveDeviceProfileCard extends StatelessWidget {
  final DeviceProfile profile;

  const _ActiveDeviceProfileCard({required this.profile});

  @override
  Widget build(BuildContext context) {
    final colors = AppColors.of(context);
    return Card(
      child: Padding(
        padding: AppTokens.paddingCard,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'ACTIVE DEVICE PROFILE',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                    color: colors.cyan,
                    letterSpacing: 0.8,
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: colors.surfaceHighlight,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: colors.border),
                  ),
                  child: Text(
                    'v${profile.schemaVersion}',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: colors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTokens.space8),
            Row(
              children: [
                Icon(Icons.memory, color: colors.cyan, size: 20),
                const SizedBox(width: AppTokens.space8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        profile.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 14,
                        ),
                      ),
                      Text(
                        '${profile.manufacturer} • ${profile.modelNumber}',
                        style: TextStyle(
                          fontSize: 11,
                          color: colors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: colors.cyan.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${profile.actuators.length} Channels',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: colors.cyan,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppTokens.space8),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                if (profile.capabilities.supportsEmergencyStop)
                  _CapabilityBadge(label: 'E-STOP', color: colors.crimson),
                if (profile.capabilities.supportsRawPreview)
                  _CapabilityBadge(label: 'RAW PREVIEW', color: colors.amber),
                if (profile.capabilities.supportsFlashSync)
                  _CapabilityBadge(label: 'FLASH SYNC', color: colors.emerald),
                if (profile.capabilities.supportsCalibrationJog)
                  _CapabilityBadge(label: 'CALIBRATION JOG', color: colors.cyan),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _CapabilityBadge extends StatelessWidget {
  final String label;
  final Color color;

  const _CapabilityBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: color.withValues(alpha: 0.5)),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 9,
          fontWeight: FontWeight.bold,
          color: color,
          letterSpacing: 0.5,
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
