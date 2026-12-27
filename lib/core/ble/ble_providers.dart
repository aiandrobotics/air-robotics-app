import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ble_connection_manager.dart';
import 'ble_scanner.dart';
import 'ble_transport_interface.dart';
import 'flutter_blue_plus_transport.dart';

/// Shared/base BLE Transport layer used for scanning and as a test override point.
///
/// Can be overridden in test environments using `ProviderScope(overrides: [...])`.
final bleTransportProvider = Provider<BleTransport>((ref) {
  final transport = FlutterBluePlusTransport();
  ref.onDispose(() => transport.dispose());
  return transport;
});

/// Factory producing a dedicated [BleTransport] instance per connected [deviceId].
///
/// In production, each device gets its own [FlutterBluePlusTransport] so multiple
/// robots can be connected simultaneously without sharing GATT state.
/// In single-device tests that override [bleTransportProvider] with a mock,
/// falls back to the overridden transport unless [bleTransportFactoryProvider]
/// is itself overridden.
final bleTransportFactoryProvider =
    Provider<BleTransport Function(String deviceId)>((ref) {
  final baseTransport = ref.watch(bleTransportProvider);
  return (String deviceId) {
    if (baseTransport is FlutterBluePlusTransport) {
      return FlutterBluePlusTransport(enableScanning: false);
    }
    return baseTransport;
  };
});

/// Provider for the BLE Scanner with prefix filtering and RSSI smoothing.
final bleScannerProvider = Provider<BleScanner>((ref) {
  final transport = ref.watch(bleTransportProvider);
  final scanner = BleScanner(transport: transport);
  ref.onDispose(() => scanner.dispose());
  return scanner;
});

/// Stream of robots currently discovered by the scanner.
final discoveredRobotsProvider =
    StreamProvider.autoDispose<List<DiscoveredRobot>>((ref) {
  final scanner = ref.watch(bleScannerProvider);
  return scanner.discoveredRobotsStream;
});

/// Stream indicating whether BLE scanning is actively running.
final isScanningProvider = StreamProvider.autoDispose<bool>((ref) {
  final scanner = ref.watch(bleScannerProvider);
  return scanner.isScanningStream;
});

/// Notifier tracking the currently focused/active connected device ID in the UI.
class ActiveDeviceIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? deviceId) {
    state = deviceId;
  }
}

final activeDeviceIdProvider =
    NotifierProvider<ActiveDeviceIdNotifier, String?>(
  ActiveDeviceIdNotifier.new,
);

/// Notifier tracking all device IDs that currently have an active or in-flight
/// BLE connection lifecycle.
class ConnectedDeviceIdsNotifier extends Notifier<List<String>> {
  @override
  List<String> build() => const [];

  void add(String deviceId) {
    if (!state.contains(deviceId)) {
      state = [...state, deviceId];
    }
  }

  void remove(String deviceId) {
    if (state.contains(deviceId)) {
      state = state.where((id) => id != deviceId).toList();
    }
  }

  void clear() {
    state = const [];
  }
}

final connectedDeviceIdsProvider =
    NotifierProvider<ConnectedDeviceIdsNotifier, List<String>>(
  ConnectedDeviceIdsNotifier.new,
);

/// Per-device BLE transport provider keyed by [deviceId].
final deviceTransportProvider =
    Provider.family<BleTransport, String>((ref, deviceId) {
  final baseTransport = ref.watch(bleTransportProvider);
  final factory = ref.watch(bleTransportFactoryProvider);
  final transport = factory(deviceId);
  ref.onDispose(() {
    if (!identical(transport, baseTransport)) {
      transport.dispose();
    }
  });
  return transport;
});

/// Per-device [BleConnectionManager] keyed by [deviceId].
final deviceConnectionManagerProvider =
    Provider.family<BleConnectionManager, String>((ref, deviceId) {
  final transport = ref.watch(deviceTransportProvider(deviceId));
  final manager = BleConnectionManager(transport: transport);

  final sub = manager.stateStream.listen((connState) {
    if (connState == BleConnectionState.disconnected) {
      ref.read(connectedDeviceIdsProvider.notifier).remove(deviceId);
      if (ref.read(activeDeviceIdProvider) == deviceId) {
        final remaining = ref.read(connectedDeviceIdsProvider);
        ref
            .read(activeDeviceIdProvider.notifier)
            .select(remaining.isNotEmpty ? remaining.first : null);
      }
    } else if (connState != BleConnectionState.scanning) {
      ref.read(connectedDeviceIdsProvider.notifier).add(deviceId);
    }
  });

  ref.onDispose(() {
    sub.cancel();
    manager.dispose();
  });
  return manager;
});

Stream<BleConnectionState> _connectionStateWithCurrent(
  BleConnectionManager manager,
) async* {
  yield manager.currentState;
  yield* manager.stateStream;
}

/// Per-device connection state stream keyed by [deviceId].
///
/// Immediately yields the manager's current state so late subscribers and
/// rebuilt providers never miss `ready` or stay stuck on a stale value.
final deviceConnectionStateProvider =
    StreamProvider.family<BleConnectionState, String>((ref, deviceId) {
  final manager = ref.watch(deviceConnectionManagerProvider(deviceId));
  return _connectionStateWithCurrent(manager);
});

/// Provider for the active device's [BleTransport].
///
/// Delegates to [deviceTransportProvider] when [activeDeviceIdProvider] is set;
/// otherwise falls back to the base scanning [bleTransportProvider].
final activeTransportProvider = Provider<BleTransport>((ref) {
  final activeId = ref.watch(activeDeviceIdProvider);
  if (activeId != null) {
    return ref.watch(deviceTransportProvider(activeId));
  }
  return ref.watch(bleTransportProvider);
});

/// Provider for the active device's Connection Lifecycle Manager.
///
/// Delegates to [deviceConnectionManagerProvider] when [activeDeviceIdProvider]
/// is set; otherwise provides a fallback manager bound to [bleTransportProvider].
final bleConnectionManagerProvider = Provider<BleConnectionManager>((ref) {
  final activeId = ref.watch(activeDeviceIdProvider);
  if (activeId != null) {
    return ref.watch(deviceConnectionManagerProvider(activeId));
  }
  final transport = ref.watch(bleTransportProvider);
  final manager = BleConnectionManager(transport: transport);
  ref.onDispose(() => manager.dispose());
  return manager;
});

/// Stream of the active connection state.
///
/// Immediately yields the manager's current state so switching active devices
/// never leaves listeners observing a stale state from the previous manager.
final bleConnectionStateProvider =
    StreamProvider.autoDispose<BleConnectionState>((ref) {
  final manager = ref.watch(bleConnectionManagerProvider);
  return _connectionStateWithCurrent(manager);
});

/// Notifier for the currently selected robot in the UI.
class SelectedRobotNotifier extends Notifier<DiscoveredRobot?> {
  @override
  DiscoveredRobot? build() => null;

  void select(DiscoveredRobot? robot) {
    state = robot;
  }
}

final selectedRobotProvider =
    NotifierProvider<SelectedRobotNotifier, DiscoveredRobot?>(
  SelectedRobotNotifier.new,
);

/// Notifier managing whether the user is actively viewing a connected device profile
/// or navigating the home dashboard.
class ViewingDeviceNotifier extends Notifier<bool> {
  @override
  bool build() {
    ref.listen<String?>(activeDeviceIdProvider, (prev, next) {
      if (next == null && prev != null) {
        state = false;
      }
    });
    ref.listen<AsyncValue<BleConnectionState>>(bleConnectionStateProvider,
        (prev, next) {
      // Ignore stale previous values preserved by Riverpod during provider reload.
      if (!next.isLoading && next.value == BleConnectionState.disconnected) {
        state = false;
      }
    });
    return false;
  }

  void openDevice() => state = true;
  void closeDevice() => state = false;
}

final isViewingDeviceProvider =
    NotifierProvider<ViewingDeviceNotifier, bool>(ViewingDeviceNotifier.new);
