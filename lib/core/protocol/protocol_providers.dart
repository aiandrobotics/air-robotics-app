import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../ble/ble_providers.dart';
import '../ble/ble_transport_interface.dart';
import 'command_pipeline.dart';
import 'routine_models.dart';
import 'telemetry_bus.dart';
import 'telemetry_packet.dart';

/// Per-device [TelemetryBus] keyed by [deviceId].
final deviceTelemetryBusProvider =
    Provider.family<TelemetryBus, String>((ref, deviceId) {
  final transport = ref.watch(deviceTransportProvider(deviceId));
  final bus = TelemetryBus(transport: transport);

  ref.listen<AsyncValue<BleConnectionState>>(
    deviceConnectionStateProvider(deviceId),
    (previous, next) {
      next.whenData((state) {
        if (state == BleConnectionState.ready) {
          bus.start();
        } else {
          bus.stop();
        }
      });
    },
    fireImmediately: true,
  );

  ref.onDispose(() => bus.dispose());
  return bus;
});

/// Per-device incoming [TelemetryPacket] stream keyed by [deviceId].
final deviceLatestTelemetryProvider =
    StreamProvider.family<TelemetryPacket, String>((ref, deviceId) {
  final bus = ref.watch(deviceTelemetryBusProvider(deviceId));
  return bus.packetStream;
});

/// Per-device [TelemetryMetrics] stream keyed by [deviceId].
final deviceTelemetryMetricsProvider =
    StreamProvider.family<TelemetryMetrics, String>((ref, deviceId) {
  final bus = ref.watch(deviceTelemetryBusProvider(deviceId));
  return bus.metricsStream;
});

/// Per-device [CommandPipeline] keyed by [deviceId].
final deviceCommandPipelineProvider =
    Provider.family<CommandPipeline, String>((ref, deviceId) {
  final transport = ref.watch(deviceTransportProvider(deviceId));
  final bus = ref.watch(deviceTelemetryBusProvider(deviceId));
  return CommandPipeline(transport: transport, telemetryBus: bus);
});

/// Per-device [ButtonConfigTable] stream keyed by [deviceId].
final deviceButtonConfigProvider =
    StreamProvider.family<ButtonConfigTable, String>((ref, deviceId) async* {
  final transport = ref.watch(deviceTransportProvider(deviceId));
  final manager = ref.read(deviceConnectionManagerProvider(deviceId));
  final connStateAsync = ref.watch(deviceConnectionStateProvider(deviceId));
  final connState = (!connStateAsync.isLoading && connStateAsync.hasValue)
      ? connStateAsync.requireValue
      : manager.currentState;

  if (connState != BleConnectionState.ready) {
    return;
  }

  try {
    final initial = await transport.readCharacteristic(BleUuids.charButtonConfig);
    if (initial.length >= ButtonConfigTable.totalBytes) {
      yield ButtonConfigTable.fromBytes(initial);
    }
  } catch (_) {
    // Fallback to notifications if initial read is unsupported
  }

  yield* transport
      .subscribeCharacteristic(BleUuids.charButtonConfig)
      .where((bytes) => bytes.length >= ButtonConfigTable.totalBytes)
      .map((bytes) => ButtonConfigTable.fromBytes(bytes));
});

/// Per-device cached modified button routines saved in-session.
class DeviceSavedButtonRoutinesNotifier
    extends Notifier<Map<int, FoldRoutine>> {
  final String deviceId;
  DeviceSavedButtonRoutinesNotifier(this.deviceId);

  @override
  Map<int, FoldRoutine> build() {
    ref.listen<AsyncValue<BleConnectionState>>(
        deviceConnectionStateProvider(deviceId), (prev, next) {
      if (!next.isLoading && next.value == BleConnectionState.disconnected) {
        state = const {};
      }
    });
    return const {};
  }

  void setRoutine(int slot, FoldRoutine routine) {
    state = {...state, slot: routine};
  }

  void clear() {
    state = const {};
  }
}

final deviceSavedButtonRoutinesProvider = NotifierProvider.family<
    DeviceSavedButtonRoutinesNotifier, Map<int, FoldRoutine>, String>(
  DeviceSavedButtonRoutinesNotifier.new,
);

/// Per-device telemetry stream active flag (Opcode 0x11).
class DeviceTelemetryStreamActiveNotifier extends Notifier<bool> {
  final String deviceId;
  DeviceTelemetryStreamActiveNotifier(this.deviceId);

  @override
  bool build() => true;

  void setStreamActive(bool active) {
    state = active;
  }
}

final deviceTelemetryStreamActiveProvider = NotifierProvider.family<
    DeviceTelemetryStreamActiveNotifier, bool, String>(
  DeviceTelemetryStreamActiveNotifier.new,
);

/// Provider for the active device's [TelemetryBus].
final telemetryBusProvider = Provider<TelemetryBus>((ref) {
  final activeId = ref.watch(activeDeviceIdProvider);
  if (activeId != null) {
    return ref.watch(deviceTelemetryBusProvider(activeId));
  }

  final transport = ref.watch(bleTransportProvider);
  final bus = TelemetryBus(transport: transport);

  ref.listen<AsyncValue<BleConnectionState>>(
    bleConnectionStateProvider,
    (previous, next) {
      next.whenData((state) {
        if (state == BleConnectionState.ready) {
          bus.start();
        } else {
          bus.stop();
        }
      });
    },
    fireImmediately: true,
  );

  ref.onDispose(() => bus.dispose());
  return bus;
});

/// Stream of incoming [TelemetryPacket] instances from the active robot.
final latestTelemetryProvider =
    StreamProvider.autoDispose<TelemetryPacket>((ref) {
  final bus = ref.watch(telemetryBusProvider);
  return bus.packetStream;
});

/// Stream of real-time [TelemetryMetrics] (frequency, drops, packet counts).
final telemetryMetricsProvider =
    StreamProvider.autoDispose<TelemetryMetrics>((ref) {
  final bus = ref.watch(telemetryBusProvider);
  return bus.metricsStream;
});

/// Provider for the active device's [CommandPipeline].
final commandPipelineProvider = Provider<CommandPipeline>((ref) {
  final activeId = ref.watch(activeDeviceIdProvider);
  if (activeId != null) {
    return ref.watch(deviceCommandPipelineProvider(activeId));
  }
  final transport = ref.watch(bleTransportProvider);
  final bus = ref.watch(telemetryBusProvider);
  return CommandPipeline(transport: transport, telemetryBus: bus);
});

/// Stream of live synchronized [ButtonConfigTable] button routines from FAB3.
final buttonConfigProvider =
    StreamProvider.autoDispose<ButtonConfigTable>((ref) async* {
  final activeId = ref.watch(activeDeviceIdProvider);
  if (activeId != null) {
    final activeConfig = ref.watch(deviceButtonConfigProvider(activeId));
    if (activeConfig.hasValue) {
      yield activeConfig.requireValue;
    }
    return;
  }

  final transport = ref.watch(bleTransportProvider);
  final connState = ref.watch(bleConnectionStateProvider).value ??
      BleConnectionState.disconnected;

  if (connState != BleConnectionState.ready) {
    return;
  }

  try {
    final initial = await transport.readCharacteristic(BleUuids.charButtonConfig);
    if (initial.length >= ButtonConfigTable.totalBytes) {
      yield ButtonConfigTable.fromBytes(initial);
    }
  } catch (_) {
    // Fallback to notifications if initial read is unsupported
  }

  yield* transport
      .subscribeCharacteristic(BleUuids.charButtonConfig)
      .where((bytes) => bytes.length >= ButtonConfigTable.totalBytes)
      .map((bytes) => ButtonConfigTable.fromBytes(bytes));
});

/// Caches modified button routines saved in-session for the active device.
class SavedButtonRoutinesNotifier extends Notifier<Map<int, FoldRoutine>> {
  @override
  Map<int, FoldRoutine> build() {
    final activeId = ref.watch(activeDeviceIdProvider);
    if (activeId != null) {
      return ref.watch(deviceSavedButtonRoutinesProvider(activeId));
    }

    ref.listen<AsyncValue<BleConnectionState>>(bleConnectionStateProvider,
        (prev, next) {
      if (!next.isLoading && next.value == BleConnectionState.disconnected) {
        state = const {};
      }
    });
    return const {};
  }

  void setRoutine(int slot, FoldRoutine routine) {
    final activeId = ref.read(activeDeviceIdProvider);
    if (activeId != null) {
      ref
          .read(deviceSavedButtonRoutinesProvider(activeId).notifier)
          .setRoutine(slot, routine);
      return;
    }
    state = {...state, slot: routine};
  }

  void clear() {
    final activeId = ref.read(activeDeviceIdProvider);
    if (activeId != null) {
      ref.read(deviceSavedButtonRoutinesProvider(activeId).notifier).clear();
      return;
    }
    state = const {};
  }
}

final savedButtonRoutinesProvider =
    NotifierProvider<SavedButtonRoutinesNotifier, Map<int, FoldRoutine>>(
  SavedButtonRoutinesNotifier.new,
);

/// Tracks whether telemetry streaming from the active robot is enabled or paused.
class TelemetryStreamActiveNotifier extends Notifier<bool> {
  @override
  bool build() {
    final activeId = ref.watch(activeDeviceIdProvider);
    if (activeId != null) {
      return ref.watch(deviceTelemetryStreamActiveProvider(activeId));
    }
    return true;
  }

  void setStreamActive(bool active) {
    final activeId = ref.read(activeDeviceIdProvider);
    if (activeId != null) {
      ref
          .read(deviceTelemetryStreamActiveProvider(activeId).notifier)
          .setStreamActive(active);
      return;
    }
    state = active;
  }
}

final isTelemetryStreamActiveProvider =
    NotifierProvider<TelemetryStreamActiveNotifier, bool>(
  TelemetryStreamActiveNotifier.new,
);
