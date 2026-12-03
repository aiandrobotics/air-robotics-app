import 'package:air_robotics_app/core/ble/ble_providers.dart';
import 'package:air_robotics_app/core/ble/developer_debug_screen.dart';
import 'package:air_robotics_app/core/profile/profile_providers.dart';
import 'package:air_robotics_app/core/profile/profile_storage_service.dart';
import 'package:air_robotics_app/core/protocol/command_pipeline.dart';
import 'package:air_robotics_app/core/protocol/protocol_providers.dart';
import 'package:air_robotics_app/core/protocol/telemetry_bus.dart';
import 'package:air_robotics_app/core/protocol/telemetry_packet.dart';
import 'package:air_robotics_app/core/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/mock_ble_transport.dart';

void main() {
  group('DeveloperDebugScreen (Debug Panel) Widget Tests', () {
    late MockBleTransport mockTransport;

    setUp(() {
      mockTransport = MockBleTransport();
    });

    tearDown(() {
      mockTransport.dispose();
    });

    testWidgets(
        'renders streamlined Debug Panel with Calibrate first, Diagnostics second, and no BLE/quick-action clutter',
        (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            bleTransportProvider.overrideWithValue(mockTransport),
            profileStorageProvider.overrideWithValue(
              InMemoryProfileStorageService(),
            ),
            commandPipelineProvider.overrideWithValue(
              CommandPipeline(transport: mockTransport, telemetryBus: null),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const DeveloperDebugScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Header and 2 tabs
      expect(find.text('Debug Panel'), findsOneWidget);
      expect(find.text('Calibrate'), findsOneWidget);
      expect(find.text('Diagnostics'), findsOneWidget);

      // Default tab is Calibrate (Servo Manual Jog)
      expect(find.text('SERVO MANUAL JOG'), findsOneWidget);
      expect(find.text('HOME ALL'), findsOneWidget);

      // No BLE scanning / quick actions / hex injector clutter
      expect(find.byTooltip('Scan for Robots'), findsNothing);
      expect(find.text('QUICK ACTIONS & SAFETY'), findsNothing);
      expect(find.text('RAW HEX COMMAND INJECTOR (FAB1)'), findsNothing);
      expect(find.text('PACKET LOG'), findsNothing);

      // Switch to Diagnostics tab
      await tester.tap(find.text('Diagnostics'));
      await tester.pumpAndSettle();

      expect(find.text('LIVE TELEMETRY'), findsOneWidget);
      expect(find.text('Waiting for live robot telemetry...'), findsOneWidget);
      expect(find.text('ACTIVE DEVICE PROFILE'), findsOneWidget);
      expect(find.text('DISCONNECTED'), findsNothing);
      expect(find.text('QUICK ACTIONS & SAFETY'), findsNothing);
      expect(find.text('RAW HEX COMMAND INJECTOR (FAB1)'), findsNothing);
    });

    testWidgets(
        'telemetry updates Live Telemetry card and displays active Hz badge',
        (tester) async {
      final metricsWithFastFreq = TelemetryMetrics(
        totalPackets: 100,
        droppedPackets: 1,
        dropRatePercent: 1.0,
        frequencyHz: 10.0,
      );

      final container = ProviderContainer(
        overrides: [
          bleTransportProvider.overrideWithValue(mockTransport),
          profileStorageProvider.overrideWithValue(
            InMemoryProfileStorageService(),
          ),
          commandPipelineProvider.overrideWithValue(
            CommandPipeline(transport: mockTransport, telemetryBus: null),
          ),
          telemetryMetricsProvider.overrideWith(
            (ref) => Stream.value(metricsWithFastFreq),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: AppTheme.darkTheme,
            home: const DeveloperDebugScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Switch to Diagnostics tab
      await tester.tap(find.text('Diagnostics'));
      await tester.pumpAndSettle();

      expect(find.text('Waiting for live robot telemetry...'), findsOneWidget);
      expect(find.text('10.0 Hz'), findsOneWidget);

      // Simulate incoming telemetry packet from robot
      final angles = List<int>.filled(16, 0);
      angles[0] = 45;
      angles[1] = 90;
      angles[2] = 135;
      angles[3] = 180;

      final packet = TelemetryPacket(
        systemState: SystemState.runningMotion,
        ledState: LedState.running,
        activeButtonId: 1,
        currentStepIdx: 2,
        totalSteps: 5,
        stepProgressPct: 40,
        elapsedStepTimeMs: 1200,
        channelAngles: angles,
        lastCmdStatus: CmdStatus.ok,
        freeHeapKb: 195,
        bleRssiDbm: -58,
        errorCode: 0,
        sequenceCounter: 42,
      );

      container.read(telemetryBusProvider).ingestBytes(packet.toBytes());
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('RUNNING_MOTION'), findsOneWidget);
      expect(find.textContaining('Seq: #42'), findsOneWidget);
      expect(find.text('45°'), findsOneWidget);
      expect(find.text('90°'), findsOneWidget);
      expect(find.text('135°'), findsOneWidget);
      expect(find.text('180°'), findsOneWidget);
      expect(find.text('Heap: 195 KB'), findsOneWidget);
      expect(find.text('Status: OK'), findsOneWidget);
      expect(find.textContaining('RSSI:'), findsNothing);
    });
  });
}
