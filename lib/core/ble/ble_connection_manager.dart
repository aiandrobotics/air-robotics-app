import 'dart:async';
import 'dart:math' as math;

import 'ble_transport_interface.dart';

/// Manages the deterministic BLE connection lifecycle, SMP bonding,
/// MTU negotiation, and exponential backoff auto-reconnection.
class BleConnectionManager {
  final BleTransport transport;
  final int maxReconnectAttempts;
  final Duration maxBackoffInterval;

  BleConnectionState _state = BleConnectionState.disconnected;
  final StreamController<BleConnectionState> _stateController =
      StreamController<BleConnectionState>.broadcast();

  DiscoveredRobot? _targetRobot;
  BleGattInfo? _gattInfo;
  Timer? _reconnectTimer;
  int _reconnectAttempts = 0;
  bool _manualDisconnect = false;
  bool _disposed = false;
  int _connectGeneration = 0;
  Future<void>? _inFlightConnect;
  String? _inFlightDeviceId;

  StreamSubscription<BleConnectionState>? _transportStateSub;

  BleConnectionManager({
    required this.transport,
    this.maxReconnectAttempts = 5,
    this.maxBackoffInterval = const Duration(seconds: 30),
  }) : _state = transport.currentConnectionState {
    _transportStateSub =
        transport.connectionStateStream.listen(_onTransportStateChanged);
  }

  Stream<BleConnectionState> get stateStream => _stateController.stream;
  BleConnectionState get currentState => _state;
  BleGattInfo? get gattInfo => _gattInfo;
  DiscoveredRobot? get connectedRobot => _targetRobot ?? transport.connectedRobot;
  bool get isManualDisconnect => _manualDisconnect;

  /// Resets the manual disconnect flag (e.g. on app resume or user reconnect).
  void resetManualDisconnect() {
    _manualDisconnect = false;
  }

  /// Connects to [robot], requests 517B MTU, establishes SMP bonding,
  /// discovers GATT services, and enters [BleConnectionState.ready].
  ///
  /// Concurrent calls for the same [robot.id] coalesce onto the in-flight
  /// connection attempt instead of tearing down an active handshake/bonding flow.
  /// If currently connected to another robot, cleanly disconnects first to isolate
  /// device state and guarantee all commands and telemetry target the new device.
  Future<void> connect(
    DiscoveredRobot robot, {
    bool autoReconnectOnFailure = true,
  }) async {
    await _connectInternal(
      robot,
      isAutoReconnect: false,
      autoReconnectOnFailure: autoReconnectOnFailure,
    );
  }

  Future<void> _connectInternal(
    DiscoveredRobot robot, {
    required bool isAutoReconnect,
    required bool autoReconnectOnFailure,
  }) async {
    if (_disposed) return;

    if (_targetRobot?.id == robot.id && _state == BleConnectionState.ready) {
      return;
    }

    // Coalesce concurrent connect() requests for the same device (e.g. user tap
    // racing with background auto-connect) to avoid duplicate bonding prompts
    // and teardown races.
    if (_inFlightConnect != null && _inFlightDeviceId == robot.id) {
      return _inFlightConnect!;
    }

    final gen = ++_connectGeneration;
    _inFlightDeviceId = robot.id;
    final future = _performConnect(
      robot,
      gen,
      isAutoReconnect: isAutoReconnect,
      autoReconnectOnFailure: autoReconnectOnFailure,
    );
    _inFlightConnect = future;
    try {
      await future;
    } finally {
      if (identical(_inFlightConnect, future)) {
        _inFlightConnect = null;
        _inFlightDeviceId = null;
      }
    }
  }

  Future<void> _performConnect(
    DiscoveredRobot robot,
    int gen, {
    required bool isAutoReconnect,
    required bool autoReconnectOnFailure,
  }) async {
    if (_state != BleConnectionState.disconnected &&
        _state != BleConnectionState.reconnecting) {
      await _disconnectInternal(incrementGeneration: false);
      if (gen != _connectGeneration || _disposed) return;
      // Allow event loop to process disconnection listeners before initiating new link
      await Future<void>.delayed(Duration.zero);
      if (gen != _connectGeneration || _disposed) return;
    } else if (_targetRobot?.id != null && _targetRobot?.id != robot.id) {
      await _disconnectInternal(incrementGeneration: false);
      if (gen != _connectGeneration || _disposed) return;
    }

    _manualDisconnect = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    if (!isAutoReconnect) {
      _reconnectAttempts = 0;
    }
    _targetRobot = robot;

    _updateState(BleConnectionState.connecting);

    try {
      await transport.connect(robot.id);
      if (gen != _connectGeneration || _disposed || _manualDisconnect) {
        try {
          await transport.disconnect();
        } catch (_) {}
        return;
      }
      _updateState(BleConnectionState.connected);

      // 1. Negotiate 517-byte MTU for high-throughput sequence table syncing
      try {
        await transport.requestMtu(517);
      } catch (_) {
        // Fallback to default MTU if negotiation fails or is unsupported
      }
      if (gen != _connectGeneration || _disposed || _manualDisconnect) {
        try {
          await transport.disconnect();
        } catch (_) {}
        return;
      }

      // 2. SMP "Just Works" LE Secure Connections bonding
      _updateState(BleConnectionState.bonding);
      final bonded = await transport.createBond();
      if (gen != _connectGeneration || _disposed || _manualDisconnect) {
        try {
          await transport.disconnect();
        } catch (_) {}
        return;
      }
      if (!bonded) {
        _manualDisconnect = true;
        await transport.disconnect();
        _updateState(BleConnectionState.disconnected);
        throw StateError('Bluetooth pairing was cancelled or did not complete');
      }

      // 3. Discover DIS & AIR Robotics GATT services
      _updateState(BleConnectionState.discovering);
      final gattInfo = await transport.discoverServices();
      if (gen != _connectGeneration || _disposed || _manualDisconnect) {
        try {
          await transport.disconnect();
        } catch (_) {}
        return;
      }
      _gattInfo = gattInfo;

      // 4. Mark connection ready
      _updateState(BleConnectionState.ready);
      _reconnectAttempts = 0;
    } catch (e) {
      if (gen == _connectGeneration && !_disposed) {
        if (!_manualDisconnect && autoReconnectOnFailure) {
          _scheduleAutoReconnect();
        } else {
          _updateState(BleConnectionState.disconnected);
        }
      }
      rethrow;
    }
  }

  /// Explicitly disconnects and halts any active reconnection attempts.
  Future<void> disconnect() async {
    await _disconnectInternal(incrementGeneration: true);
  }

  Future<void> _disconnectInternal({required bool incrementGeneration}) async {
    if (incrementGeneration) {
      _connectGeneration++;
      _inFlightConnect = null;
      _inFlightDeviceId = null;
    }
    _manualDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _targetRobot = null;
    _gattInfo = null;

    try {
      await transport.disconnect();
    } finally {
      _updateState(BleConnectionState.disconnected);
    }
  }

  void _onTransportStateChanged(BleConnectionState transportState) {
    if (_disposed) return;
    // Only schedule auto-reconnect if the connection was fully established (ready)
    // and dropped unexpectedly. Do not disrupt in-flight connecting/bonding/discovering cycles.
    if (transportState == BleConnectionState.disconnected &&
        !_manualDisconnect &&
        _state == BleConnectionState.ready &&
        _targetRobot != null) {
      _scheduleAutoReconnect();
    }
  }

  /// Calculates exponential backoff interval: 1s, 2s, 4s, 8s, up to 30s.
  Duration calculateBackoffInterval(int attempt) {
    final seconds = math.min(
      math.pow(2, attempt).toInt(),
      maxBackoffInterval.inSeconds,
    );
    return Duration(seconds: seconds);
  }

  void _scheduleAutoReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();

    if (_reconnectAttempts >= maxReconnectAttempts) {
      _updateState(BleConnectionState.disconnected);
      return;
    }

    _updateState(BleConnectionState.reconnecting);

    final delay = calculateBackoffInterval(_reconnectAttempts);
    _reconnectAttempts++;

    _reconnectTimer = Timer(delay, () async {
      if (_disposed || _manualDisconnect || _targetRobot == null) return;
      try {
        await _connectInternal(
          _targetRobot!,
          isAutoReconnect: true,
          autoReconnectOnFailure: true,
        );
      } catch (_) {
        // Next reconnect cycle will be scheduled if attempts remain
      }
    });
  }

  void _updateState(BleConnectionState newState) {
    if (_disposed || _stateController.isClosed) return;
    if (_state != newState) {
      _state = newState;
      _stateController.add(_state);
    }
  }

  void dispose() {
    _disposed = true;
    _connectGeneration++;
    _inFlightConnect = null;
    _inFlightDeviceId = null;
    _transportStateSub?.cancel();
    _reconnectTimer?.cancel();
    _stateController.close();
  }
}
