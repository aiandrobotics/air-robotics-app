import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:air_robotics_app/core/ble/ble_providers.dart';
import 'package:air_robotics_app/core/ble/ble_transport_interface.dart';
import 'package:air_robotics_app/core/fleet/fleet_providers.dart';
import 'package:air_robotics_app/core/fleet/fleet_storage_service.dart';
import 'package:air_robotics_app/core/fleet/registered_robot.dart';
import 'package:air_robotics_app/core/profile/profile_providers.dart';
import 'package:air_robotics_app/core/profile/profile_resolver.dart';
import 'package:air_robotics_app/core/profile/profile_storage_service.dart';
import 'package:air_robotics_app/core/protocol/protocol_providers.dart';
import 'package:air_robotics_app/ui_engine/dynamic_screen_scaffold.dart';

import '../mocks/mock_ble_transport.dart';

class _MapAssetBundle extends CachingAssetBundle {
  final Map<String, String> assets;
  _MapAssetBundle(this.assets);

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final content = assets[key];
    if (content == null) throw ArgumentError('Asset not found: $key');
    return content;
  }

  @override
  Future<ByteData> load(String key) async {
    final content = assets[key];
    if (content == null) throw ArgumentError('Asset not found: $key');
    return ByteData.sublistView(Uint8List.fromList(utf8.encode(content)));
  }
}

void main() {
  group('Simultaneous Multi-Device Connection Tests', () {
    late Map<String, MockBleTransport> transports;
    late InMemoryFleetStorageService mockFleetStorage;
    late InMemoryProfileStorageService mockProfileStorage;
    late ProfileResolver mockResolver;

    final robotFabrica1 = DiscoveredRobot(
      id: '04:B2:47:05:50:8A',
      name: 'Fabrica-508A',
      rawRssi: -55,
      smoothedRssi: -55.0,
      isPairingMode: false,
      lastSeen: DateTime.now(),
    );

    final robotFabrica2 = DiscoveredRobot(
      id: '04:B2:47:05:99:99',
      name: 'Fabrica-9999',
      rawRssi: -62,
      smoothedRssi: -62.0,
      isPairingMode: false,
      lastSeen: DateTime.now(),
    );

    final robotArm = DiscoveredRobot(
      id: 'AA:BB:CC:11:22:33',
      name: 'AIR-Arm-X1',
      rawRssi: -70,
      smoothedRssi: -70.0,
      isPairingMode: false,
      lastSeen: DateTime.now(),
    );

    setUp(() {
      final schemaFile = File('assets/profiles/air-device-profile.schema.json');
      final fabricaFile = File('assets/profiles/fabrica-devkit-v1.json');
      final assets = <String, String>{
        'assets/profiles/air-device-profile.schema.json':
            schemaFile.readAsStringSync(),
        'assets/profiles/fabrica-devkit-v1.json':
            fabricaFile.readAsStringSync(),
      };

      transports = {
        robotFabrica1.id: MockBleTransport()..mockModelNumber = 'Fabrica-DevKit-v1',
        robotFabrica2.id: MockBleTransport()..mockModelNumber = 'Fabrica-DevKit-v1',
        robotArm.id: MockBleTransport()..mockModelNumber = 'AIR-Arm-X1',
      };
      mockFleetStorage = InMemoryFleetStorageService();
      mockProfileStorage = InMemoryProfileStorageService();
      mockResolver = ProfileResolver(
        storageService: mockProfileStorage,
        assetBundle: _MapAssetBundle(assets),
      );
    });

    tearDown(() {
      for (final t in transports.values) {
        t.dispose();
      }
      mockFleetStorage.close();
      mockProfileStorage.close();
    });

    ProviderContainer createContainer() {
      return ProviderContainer(
        overrides: [
          bleTransportProvider.overrideWithValue(transports[robotFabrica1.id]!),
          bleTransportFactoryProvider.overrideWithValue(
            (deviceId) => transports[deviceId] ?? MockBleTransport(),
          ),
          fleetStorageProvider.overrideWithValue(mockFleetStorage),
          profileStorageProvider.overrideWithValue(mockProfileStorage),
          profileResolverProvider.overrideWithValue(mockResolver),
        ],
      );
    }

    test('connects to 2 Fabrica robots and a third robot simultaneously without disconnecting', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      await container.read(deviceConnectionManagerProvider(robotFabrica1.id)).connect(robotFabrica1);
      await container.read(deviceConnectionManagerProvider(robotFabrica2.id)).connect(robotFabrica2);
      await container.read(deviceConnectionManagerProvider(robotArm.id)).connect(robotArm);
      await pumpEventQueue();

      expect(
        container.read(deviceConnectionManagerProvider(robotFabrica1.id)).currentState,
        equals(BleConnectionState.ready),
      );
      expect(
        container.read(deviceConnectionManagerProvider(robotFabrica2.id)).currentState,
        equals(BleConnectionState.ready),
      );
      expect(
        container.read(deviceConnectionManagerProvider(robotArm.id)).currentState,
        equals(BleConnectionState.ready),
      );

      final connectedIds = container.read(connectedDeviceIdsProvider);
      expect(connectedIds, containsAll([robotFabrica1.id, robotFabrica2.id, robotArm.id]));

      // Disconnecting one does not disconnect the others
      await container.read(deviceConnectionManagerProvider(robotFabrica1.id)).disconnect();
      await pumpEventQueue();

      expect(
        container.read(deviceConnectionManagerProvider(robotFabrica1.id)).currentState,
        equals(BleConnectionState.disconnected),
      );
      expect(
        container.read(deviceConnectionManagerProvider(robotFabrica2.id)).currentState,
        equals(BleConnectionState.ready),
      );
      expect(
        container.read(deviceConnectionManagerProvider(robotArm.id)).currentState,
        equals(BleConnectionState.ready),
      );
    });

    test('isolates commands, telemetry, and profiles across simultaneous connections', () async {
      final container = createContainer();
      addTearDown(container.dispose);

      container.listen(activeProfileProvider, (_, _) {});

      await container.read(deviceConnectionManagerProvider(robotFabrica1.id)).connect(robotFabrica1);
      await container.read(deviceConnectionManagerProvider(robotFabrica2.id)).connect(robotFabrica2);
      await container.read(deviceConnectionManagerProvider(robotArm.id)).connect(robotArm);
      await pumpEventQueue();

      // Switch active device to Fabrica 1 and send E-stop
      container.read(activeDeviceIdProvider.notifier).select(robotFabrica1.id);
      await pumpEventQueue();
      expect(container.read(activeProfileProvider).modelNumber, equals('Fabrica-DevKit-v1'));

      await container.read(commandPipelineProvider).emergencyStop();
      expect(
        transports[robotFabrica1.id]!.deviceWrittenControlPointPayloads[robotFabrica1.id]?.length,
        equals(1),
      );
      expect(
        transports[robotFabrica2.id]!.deviceWrittenControlPointPayloads[robotFabrica2.id],
        isNull,
      );

      // Ingest independent telemetry on Fabrica 1 and Fabrica 2
      final packet1 = Uint8List(31)
        ..[0] = 1
        ..[29] = 11;
      final packet2 = Uint8List(31)
        ..[0] = 0
        ..[29] = 22;
      container.read(deviceTelemetryBusProvider(robotFabrica1.id)).ingestBytes(packet1);
      container.read(deviceTelemetryBusProvider(robotFabrica2.id)).ingestBytes(packet2);
      await pumpEventQueue();

      expect(container.read(telemetryBusProvider).latestPacket?.sequenceCounter, equals(11));

      // Switch active device to Fabrica 2
      container.read(activeDeviceIdProvider.notifier).select(robotFabrica2.id);
      await pumpEventQueue();
      expect(container.read(telemetryBusProvider).latestPacket?.sequenceCounter, equals(22));

      await container.read(commandPipelineProvider).jogMotor(channel: 0, angleDeg: 45);
      expect(
        transports[robotFabrica2.id]!.deviceWrittenControlPointPayloads[robotFabrica2.id]?.length,
        equals(1),
      );
      // Fabrica 1 remained untouched
      expect(
        transports[robotFabrica1.id]!.deviceWrittenControlPointPayloads[robotFabrica1.id]?.length,
        equals(1),
      );

      // Switch active device to AIR-Arm-X1; profile updates while Fabricas stay ready
      container.read(activeDeviceIdProvider.notifier).select(robotArm.id);
      await pumpEventQueue();
      expect(container.read(activeProfileProvider).modelNumber, equals('AIR-Arm-X1'));
      expect(
        container.read(deviceConnectionManagerProvider(robotFabrica1.id)).currentState,
        equals(BleConnectionState.ready),
      );
      expect(
        container.read(deviceConnectionManagerProvider(robotFabrica2.id)).currentState,
        equals(BleConnectionState.ready),
      );
    });

    testWidgets('DynamicScreenScaffold shows device switcher and switches between 2 connected Fabricas',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(600, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await mockFleetStorage.saveRobot(RegisteredRobot(
        id: robotFabrica1.id,
        name: robotFabrica1.name,
        modelNumber: 'Fabrica-DevKit-v1',
        pairedAt: DateTime.now(),
        customNickname: 'Living Room Fabrica',
      ));
      await mockFleetStorage.saveRobot(RegisteredRobot(
        id: robotFabrica2.id,
        name: robotFabrica2.name,
        modelNumber: 'Fabrica-DevKit-v1',
        pairedAt: DateTime.now(),
        customNickname: 'Guest Room Fabrica',
      ));

      final container = createContainer();
      addTearDown(container.dispose);

      await container.read(deviceConnectionManagerProvider(robotFabrica1.id)).connect(robotFabrica1);
      await container.read(deviceConnectionManagerProvider(robotFabrica2.id)).connect(robotFabrica2);
      container.read(activeDeviceIdProvider.notifier).select(robotFabrica1.id);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: DynamicScreenScaffold(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Living Room Fabrica'), findsOneWidget);
      expect(find.byKey(const Key('connected_device_switcher')), findsOneWidget);

      await tester.tap(find.byKey(const Key('connected_device_switcher')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.text('Guest Room Fabrica').last);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.text('Guest Room Fabrica'),
        ),
        findsOneWidget,
      );
    });
  });
}
