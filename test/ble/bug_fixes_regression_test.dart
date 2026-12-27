import 'dart:async';
import 'dart:typed_data';

import 'package:air_robotics_app/core/ble/ble_connection_manager.dart';
import 'package:air_robotics_app/core/ble/ble_providers.dart';
import 'package:air_robotics_app/core/ble/ble_scanner.dart';
import 'package:air_robotics_app/core/ble/ble_transport_interface.dart';
import 'package:air_robotics_app/core/fleet/fleet_providers.dart';
import 'package:air_robotics_app/core/fleet/fleet_storage_service.dart';
import 'package:air_robotics_app/core/fleet/registered_robot.dart';
import 'package:air_robotics_app/core/profile/profile_providers.dart';
import 'package:air_robotics_app/core/profile/profile_storage_service.dart';
import 'package:air_robotics_app/core/protocol/command_pipeline.dart';
import 'package:air_robotics_app/core/protocol/telemetry_bus.dart';
import 'package:air_robotics_app/main.dart';
import 'package:air_robotics_app/ui_engine/dynamic_screen_scaffold.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../mocks/mock_ble_transport.dart';

class _CountingBleTransport extends MockBleTransport {
  int connectCalls = 0;
  int bondCalls = 0;
  int startScanCalls = 0;
  Completer<void>? connectGate;
  Completer<void>? startScanGate;
  bool failNextStartScan = false;

  @override
  Future<void> connect(
    String deviceId, {
    Duration timeout = const Duration(seconds: 15),
  }) async {
    connectCalls++;
    if (connectGate != null) {
      await connectGate!.future;
    }
    await super.connect(deviceId, timeout: timeout);
  }

  @override
  Future<bool> createBond() async {
    bondCalls++;
    return super.createBond();
  }

  @override
  Future<void> startScan({
    Duration? timeout,
    List<String> namePrefixes = const ['Fabrica-', 'AIR-'],
  }) async {
    startScanCalls++;
    if (failNextStartScan) {
      failNextStartScan = false;
      throw StateError('Permission denied');
    }
    if (startScanGate != null) {
      await startScanGate!.future;
    }
    await super.startScan(timeout: timeout, namePrefixes: namePrefixes);
  }
}

void main() {
  group('Bug fixes regression tests', () {
    test('concurrent connect() calls for same robot coalesce to a single handshake and bond', () async {
      final transport = _CountingBleTransport();
      final manager = BleConnectionManager(transport: transport);
      addTearDown(() {
        manager.dispose();
        transport.dispose();
      });

      final gate = Completer<void>();
      transport.connectGate = gate;

      final robot = DiscoveredRobot(
        id: 'robot-1',
        name: 'Fabrica-001',
        rawRssi: -55,
        smoothedRssi: -55.0,
        isPairingMode: true,
        lastSeen: DateTime.now(),
      );

      final f1 = manager.connect(robot);
      final f2 = manager.connect(robot);
      await pumpEventQueue();

      gate.complete();
      await Future.wait([f1, f2]);

      expect(transport.connectCalls, equals(1));
      expect(transport.bondCalls, equals(1));
      expect(manager.currentState, equals(BleConnectionState.ready));
    });

    test('concurrent startScan() calls coalesce into a single native scan request', () async {
      final transport = _CountingBleTransport();
      final scanner = BleScanner(transport: transport);
      addTearDown(() {
        scanner.dispose();
        transport.dispose();
      });

      final gate = Completer<void>();
      transport.startScanGate = gate;

      final f1 = scanner.startScan();
      final f2 = scanner.startScan();
      await pumpEventQueue();

      gate.complete();
      await Future.wait([f1, f2]);

      expect(transport.startScanCalls, equals(1));
    });

    test('failed startScan() rethrows cleanly and allows retry', () async {
      final transport = _CountingBleTransport();
      final scanner = BleScanner(transport: transport);
      addTearDown(() {
        scanner.dispose();
        transport.dispose();
      });

      transport.failNextStartScan = true;
      await expectLater(scanner.startScan(), throwsStateError);
      expect(transport.startScanCalls, equals(1));

      // Retry succeeds after failure
      await scanner.startScan();
      expect(transport.startScanCalls, equals(2));
    });

    test('CommandPipeline.sendCommand does not leak unhandled TimeoutException when write fails', () {
      fakeAsync((async) {
        final transport = MockBleTransport()..failNextWrite = true;
        final bus = TelemetryBus(transport: transport);
        final pipeline = CommandPipeline(transport: transport, telemetryBus: bus);

        Object? caughtError;
        pipeline
            .sendCommand(
              Uint8List.fromList([0x00, 0x01]),
              timeout: const Duration(milliseconds: 500),
            )
            .catchError((Object e) {
          caughtError = e;
        });

        async.flushMicrotasks();
        expect(caughtError, isA<StateError>());

        // Advance well past command timeout; no unhandled TimeoutException may fire.
        async.elapse(const Duration(seconds: 2));
        async.flushMicrotasks();

        bus.dispose();
        transport.dispose();
      });
    });

    testWidgets('clicking a ready robot on home opens DynamicScreenScaffold even when fallback transport is disconnected',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final scanTransport = MockBleTransport();
      final deviceTransport = MockBleTransport();
      final fleetStorage = InMemoryFleetStorageService([
        RegisteredRobot(
          id: 'robot-ready-1',
          name: 'Fabrica-Ready',
          modelNumber: 'Fabrica',
          pairedAt: DateTime.now(),
        ),
      ]);
      addTearDown(() {
        scanTransport.dispose();
        deviceTransport.dispose();
        fleetStorage.close();
      });

      final container = ProviderContainer(
        overrides: [
          bleTransportProvider.overrideWithValue(scanTransport),
          bleTransportFactoryProvider.overrideWithValue((_) => deviceTransport),
          fleetStorageProvider.overrideWithValue(fleetStorage),
          profileStorageProvider
              .overrideWithValue(InMemoryProfileStorageService()),
        ],
      );
      addTearDown(container.dispose);

      // Simulate fallback manager observing a disconnected state before switching active device
      final scanSub = container.listen(bleConnectionStateProvider, (_, _) {});
      addTearDown(scanSub.close);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const AirRoboticsApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Connect the dedicated per-device manager in the background (activeDeviceId is still null)
      final manager =
          container.read(deviceConnectionManagerProvider('robot-ready-1'));
      await manager.connect(
        DiscoveredRobot(
          id: 'robot-ready-1',
          name: 'Fabrica-Ready',
          rawRssi: -55,
          smoothedRssi: -55.0,
          lastSeen: DateTime.now(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      // User taps OPEN on the registered robot card on Home
      expect(find.text('OPEN'), findsOneWidget);
      await tester.tap(find.text('OPEN'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // Must open DynamicScreenScaffold immediately and remain open!
      expect(find.byType(DynamicScreenScaffold), findsOneWidget);
      expect(container.read(isViewingDeviceProvider), isTrue);
      expect(container.read(activeDeviceIdProvider), equals('robot-ready-1'));

      // Tear down scanner timer before Flutter test binding checks invariants.
      await container.read(bleScannerProvider).stopScan();
    });

    testWidgets('inactive -> resumed lifecycle transition does not re-trigger startScan()',
        (tester) async {
      final scanTransport = _CountingBleTransport();
      final fleetStorage = InMemoryFleetStorageService();
      addTearDown(() {
        scanTransport.dispose();
        fleetStorage.close();
      });

      final container = ProviderContainer(
        overrides: [
          bleTransportProvider.overrideWithValue(scanTransport),
          fleetStorageProvider.overrideWithValue(fleetStorage),
          profileStorageProvider
              .overrideWithValue(InMemoryProfileStorageService()),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const AirRoboticsApp(),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(scanTransport.startScanCalls, equals(1));

      // Simulate OS permission / pairing dialog dismissing: inactive -> resumed
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(scanTransport.startScanCalls, equals(1));

      // Simulate actual background -> foreground: paused -> resumed
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(scanTransport.startScanCalls, equals(2));

      // Tear down scanner timer before Flutter test binding checks invariants.
      await container.read(bleScannerProvider).stopScan();
    });

    test('deviceConnectionStateProvider immediately yields ready for already-connected manager',
        () async {
      final transport = MockBleTransport();
      final container = ProviderContainer(
        overrides: [
          bleTransportProvider.overrideWithValue(transport),
          bleTransportFactoryProvider.overrideWithValue((_) => transport),
        ],
      );
      addTearDown(() {
        container.dispose();
        transport.dispose();
      });

      final manager = container.read(deviceConnectionManagerProvider('dev-x'));
      await manager.connect(
        DiscoveredRobot(
          id: 'dev-x',
          name: 'Fabrica-X',
          rawRssi: -50,
          smoothedRssi: -50.0,
          lastSeen: DateTime.now(),
        ),
      );
      expect(manager.currentState, equals(BleConnectionState.ready));

      final sub = container.listen(
        deviceConnectionStateProvider('dev-x'),
        (_, _) {},
      );
      addTearDown(sub.close);
      final firstState =
          await container.read(deviceConnectionStateProvider('dev-x').future);
      expect(firstState, equals(BleConnectionState.ready));
    });

    test('auto-reconnect stops cleanly after maxReconnectAttempts instead of looping forever',
        () {
      fakeAsync((async) {
        final transport = _CountingBleTransport();
        final manager = BleConnectionManager(
          transport: transport,
          maxReconnectAttempts: 3,
        );

        final robot = DiscoveredRobot(
          id: 'offline-robot',
          name: 'Fabrica-Offline',
          rawRssi: -70,
          smoothedRssi: -70.0,
          lastSeen: DateTime.now(),
        );

        // Initial connect fails
        transport.failNextConnect = true;
        manager.connect(robot).catchError((_) {});
        async.flushMicrotasks();
        expect(transport.connectCalls, equals(1));
        expect(manager.currentState, equals(BleConnectionState.reconnecting));

        // Retry 1 after 1s fails
        transport.failNextConnect = true;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(transport.connectCalls, equals(2));
        expect(manager.currentState, equals(BleConnectionState.reconnecting));

        // Retry 2 after 2s fails (not 1s — verifies exponential backoff preserved)
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(transport.connectCalls, equals(2));

        transport.failNextConnect = true;
        async.elapse(const Duration(seconds: 1));
        async.flushMicrotasks();
        expect(transport.connectCalls, equals(3));
        expect(manager.currentState, equals(BleConnectionState.reconnecting));

        // Retry 3 after 4s fails -> exhausted maxReconnectAttempts (3), stops at disconnected!
        transport.failNextConnect = true;
        async.elapse(const Duration(seconds: 4));
        async.flushMicrotasks();
        expect(transport.connectCalls, equals(4));
        expect(manager.currentState, equals(BleConnectionState.disconnected));

        // Advance well past any timer; must NOT retry again.
        transport.failNextConnect = true;
        async.elapse(const Duration(seconds: 60));
        async.flushMicrotasks();
        expect(transport.connectCalls, equals(4));
        expect(manager.currentState, equals(BleConnectionState.disconnected));

        manager.dispose();
        transport.dispose();
      });
    });

    test('connect with autoReconnectOnFailure=false returns to disconnected immediately',
        () async {
      final transport = _CountingBleTransport()..failNextConnect = true;
      final manager = BleConnectionManager(
        transport: transport,
        maxReconnectAttempts: 3,
      );
      addTearDown(() {
        manager.dispose();
        transport.dispose();
      });

      final robot = DiscoveredRobot(
        id: 'offline-manual',
        name: 'Fabrica-Offline',
        rawRssi: -70,
        smoothedRssi: -70.0,
        lastSeen: DateTime.now(),
      );

      await expectLater(
        manager.connect(robot, autoReconnectOnFailure: false),
        throwsStateError,
      );
      await pumpEventQueue();
      expect(manager.currentState, equals(BleConnectionState.disconnected));
      expect(transport.connectCalls, equals(1));
    });
  });
}
