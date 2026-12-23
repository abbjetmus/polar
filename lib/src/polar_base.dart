import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:polar/polar.dart';
import 'package:polar/src/model/convert.dart';
import 'package:polar/src/model/polar_charge_state.dart';
import 'package:polar/src/model/polar_event_wrapper.dart';
import 'package:polar/src/model/polar_firmware_update_status.dart';
import 'package:polar/src/model/polar_offline_recording_data.dart';
import 'package:intl/intl.dart';

/// Flutter implementation of the [PolarBleSdk]
class Polar {
  static const _searchChannel = EventChannel('polar/search');
  static const _methodChannel = MethodChannel('polar/methods');
  static const _eventChannel = EventChannel('polar/events');
  static Polar? _instance;

  /// Will request location permission on Android S+ if false
  final bool _bluetoothScanNeverForLocation;

  Polar._(this._bluetoothScanNeverForLocation);

  /// Initialize the Polar API. Returns a singleton.
  ///
  /// DartDocs are copied from the iOS version of the SDK and are only included for reference
  ///
  /// The plugin will request location permission on Android S+ if [bluetoothScanNeverForLocation] is false
  factory Polar({bool bluetoothScanNeverForLocation = true}) =>
      _instance ??= Polar._(bluetoothScanNeverForLocation);

  late final _eventStream = _eventChannel
      .receiveBroadcastStream(identityHashCode(this))
      .map((e) => (e as Map).cast<String, dynamic>())
      .map(PolarEventWrapper.fromJson)
      .handleError((error) {
    debugPrint('Polar event stream error: $error');
  });

  /// helper to ask ble power state
  Stream<bool> get blePowerState => _eventStream
      .where((e) => e.event == PolarEvent.blePowerStateChanged)
      .map((e) => e.data);

  /// feature ready callback
  Stream<PolarSdkFeatureReadyEvent> get sdkFeatureReady => _eventStream
      .where((e) => e.event == PolarEvent.sdkFeatureReady)
      .where((e) => PolarSdkFeature.fromJson(e.data[1]) != null)
      .map(
        (e) => PolarSdkFeatureReadyEvent(
          e.data[0],
          PolarSdkFeature.fromJson(e.data[1])!,
        ),
      );

  /// Device connection has been established.
  ///
  /// - Parameter identifier: Polar device info
  Stream<PolarDeviceInfo> get deviceConnected => _eventStream
      .where((e) => e.event == PolarEvent.deviceConnected)
      .map((e) => PolarDeviceInfo.fromJson(jsonDecode(e.data)));

  /// Callback when connection attempt is started to device
  ///
  /// - Parameter identifier: Polar device info
  Stream<PolarDeviceInfo> get deviceConnecting => _eventStream
      .where((e) => e.event == PolarEvent.deviceConnecting)
      .map((e) => PolarDeviceInfo.fromJson(jsonDecode(e.data)));

  /// Connection lost to device.
  /// If PolarBleApi#disconnectFromPolarDevice is not called, a new connection attempt is dispatched automatically.
  ///
  /// - Parameter identifier: Polar device info
  Stream<PolarDeviceDisconnectedEvent> get deviceDisconnected =>
      _eventStream.where((e) => e.event == PolarEvent.deviceDisconnected).map(
            (e) => PolarDeviceDisconnectedEvent(
              PolarDeviceInfo.fromJson(jsonDecode(e.data[0])),
              e.data[1],
            ),
          );

  ///  Received DIS info.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id
  ///   - fwVersion: firmware version in format major.minor.patch
  Stream<PolarDisInformationEvent> get disInformation => _eventStream
      .where((e) => e.event == PolarEvent.disInformationReceived)
      .map((e) => PolarDisInformationEvent(e.data[0], e.data[1], e.data[2]));

  /// Stream of battery level events from the Polar device
  Stream<PolarBatteryLevelEvent> get batteryLevel => _eventStream
      .where((e) => e.event == PolarEvent.batteryLevelReceived)
      .map((e) => PolarBatteryLevelEvent(e.data[0], e.data[1]));

  /// Battery charging status received from device.
  Stream<PolarBatteryChargingStatusEvent> get batteryChargingStatus =>
      _eventStream
          .where((e) => e.event == PolarEvent.batteryChargingStatusReceived)
          .map(
            (e) => PolarBatteryChargingStatusEvent(
              e.data[0],
              PolarChargeState.fromJson(e.data[1]),
            ),
          );

  /// Firmware update check status received from device.
  Stream<PolarFirmwareUpdateCheckStatusEvent> get firmwareUpdateCheckStatus =>
      _eventStream
          .where((e) => e.event == PolarEvent.firmwareUpdateCheckStatusReceived)
          .map(
        (e) {
          // On iOS, e.data[1] is already a Map, on Android it's a String that needs decoding
          final data = e.data[1];
          Map<String, dynamic> decoded;
          if (data is Map) {
            decoded = Map<String, dynamic>.from(data);
          } else if (data is String) {
            decoded = jsonDecode(data) as Map<String, dynamic>;
          } else {
            debugPrint(
                'Polar: firmwareUpdateCheckStatus received invalid data type: ${data.runtimeType}');
            throw FormatException(
                'Expected Map or String but got ${data.runtimeType}');
          }
          return PolarFirmwareUpdateCheckStatusEvent(
            e.data[0],
            PolarFirmwareUpdateCheckStatus.fromJson(decoded),
          );
        },
      );

  /// Firmware update status received from device.
  Stream<PolarFirmwareUpdateStatusEvent> get firmwareUpdateStatus =>
      _eventStream
          .where((e) => e.event == PolarEvent.firmwareUpdateStatusReceived)
          .map(
        (e) {
          // On iOS, e.data[1] is already a Map, on Android it's a String that needs decoding
          final data = e.data[1];
          Map<String, dynamic> decoded;
          if (data is Map) {
            decoded = Map<String, dynamic>.from(data);
          } else if (data is String) {
            decoded = jsonDecode(data) as Map<String, dynamic>;
          } else {
            debugPrint(
                'Polar: firmwareUpdateStatus received invalid data type: ${data.runtimeType}');
            throw FormatException(
                'Expected Map or String but got ${data.runtimeType}');
          }
          return PolarFirmwareUpdateStatusEvent(
            e.data[0],
            PolarFirmwareUpdateStatus.fromJson(decoded),
          );
        },
      );

  /// Start searching for Polar device(s)
  ///
  /// - Parameter onNext: Invoked once for each device
  /// - Returns: Observable stream
  ///  - onNext: for every new polar device found
  Stream<PolarDeviceInfo> searchForDevice() {
    return _searchChannel.receiveBroadcastStream().map(
          (event) => PolarDeviceInfo.fromJson(jsonDecode(event)),
        );
  }

  /// How many Flutter engines in this process have the plugin attached.
  ///
  /// A headless engine (e.g. a WorkManager or BGTask job) sees more than one
  /// when the app's own engine is alive too. On Android the engines share one
  /// SDK instance and connection; on iOS each has its own BLE stack, so two
  /// engines working the same device at once can corrupt each other's file
  /// transfers.
  Future<int> attachedEngineCount() async {
    return await _methodChannel.invokeMethod<int>('attachedEngineCount') ?? 1;
  }

  /// The SDK's most recent log lines, oldest first, each prefixed with the
  /// local time (HH:mm:ss.SSS). The plugin keeps the last few hundred lines
  /// in memory per process; on iOS this includes CoreBluetooth traces such as
  /// state restoration and session state changes. Meant for failure reports.
  Future<List<String>> getSdkLogs({int limit = 100}) async {
    final lines = await _methodChannel.invokeMethod<List<dynamic>>(
      'getSdkLogs',
      limit,
    );
    return lines?.cast<String>() ?? const [];
  }

  /// Request a connection to a Polar device. Invokes `PolarBleApiObservers` polarDeviceConnected.
  /// - Parameter identifier: Polar device id printed on the sensor/device or UUID.
  /// - Throws: InvalidArgument if identifier is invalid polar device id or invalid uuid
  ///
  /// Will request the necessary permissions if [requestPermissions] is true
  Future<void> connectToDevice(
    String identifier, {
    bool requestPermissions = true,
  }) async {
    if (requestPermissions) {
      await this.requestPermissions();
    }

    try {
      await _methodChannel.invokeMethod('connectToDevice', identifier);
    } catch (e) {
      debugPrint('connectToDevice error: $e');
      rethrow;
    }
  }

  /// Request the necessary permissions on Android
  Future<void> requestPermissions() async {
    if (Platform.isAndroid) {
      final androidDeviceInfo = await DeviceInfoPlugin().androidInfo;
      final sdkInt = androidDeviceInfo.version.sdkInt;

      // If we are on an Android version before S or bluetooth scan is used to derive location
      if (sdkInt < 31 || !_bluetoothScanNeverForLocation) {
        await Permission.location.request();
      }
      // If we are on Android S+
      if (sdkInt >= 31) {
        await Permission.bluetoothScan.request();
        await Permission.bluetoothConnect.request();
      }
    }
  }

  /// Disconnect from the current Polar device.
  ///
  /// - Parameter identifier: Polar device id
  /// - Throws: InvalidArgument if identifier is invalid polar device id or invalid uuid
  Future<void> disconnectFromDevice(String identifier) {
    return _methodChannel.invokeMethod('disconnectFromDevice', identifier);
  }

  ///  Get the data types available in this device for online streaming
  ///
  /// - Parameters:
  ///   - identifier: polar device id
  /// - Returns: Single stream
  ///   - success: set of available online streaming data types in this device
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<Set<PolarDataType>> getAvailableOnlineStreamDataTypes(
    String identifier,
  ) async {
    final response = await _methodChannel.invokeMethod(
      'getAvailableOnlineStreamDataTypes',
      identifier,
    );
    if (response == null) return {};
    return (jsonDecode(response) as List)
        .map(PolarDataType.tryFromJson)
        .whereType<PolarDataType>()
        .toSet();
  }

  ///  Request the stream settings available in current operation mode. This request shall be used before the stream is started
  ///  to decide currently available settings. The available settings depend on the state of the device. For example, if any stream(s)
  ///  or optical heart rate measurement is already enabled, then the device may limit the offer of possible settings for other stream feature.
  ///  Requires `polarSensorStreaming` feature.
  ///
  /// - Parameters:
  ///   - identifier: polar device id
  ///   - feature: selected feature from`PolarDeviceDataType`
  /// - Returns: Single stream
  ///   - success: once after settings received from device
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<PolarSensorSetting> requestStreamSettings(
    String identifier,
    PolarDataType feature,
  ) async {
    final response = await _methodChannel.invokeMethod(
      'requestStreamSettings',
      [identifier, feature.toJson()],
    );
    return PolarSensorSetting.fromJson(jsonDecode(response));
  }

  Stream<Map<String, dynamic>> _startStreaming(
    PolarDataType feature,
    String identifier, {
    PolarSensorSetting? settings,
  }) async* {
    assert(settings == null || settings.isSelection);

    final channelName = 'polar/streaming/$identifier/${feature.name}';

    await _methodChannel.invokeMethod('createStreamingChannel', [
      channelName,
      identifier,
      feature.toJson(),
    ]);

    if (settings == null && feature.supportsStreamSettings) {
      final availableSettings = await requestStreamSettings(
        identifier,
        feature,
      );
      settings = availableSettings.maxSettings();
    }

    yield* EventChannel(channelName)
        .receiveBroadcastStream(jsonEncode(settings))
        .cast<String>()
        .map(jsonDecode)
        .cast<Map<String, dynamic>>();
  }

  /// Start heart rate stream. Heart rate stream is stopped if the connection is closed,
  /// error occurs or stream is disposed.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  /// - Returns: Observable stream
  ///   - onNext: for every air packet received. see `PolarHrData`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Stream<PolarHrData> startHrStreaming(String identifier) {
    return _startStreaming(PolarDataType.hr, identifier)
        .map(PolarHrData.fromJson);
  }

  /// Start the ECG (Electrocardiography) stream. ECG stream is stopped if the connection is closed, error occurs or stream is disposed.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - settings: selected settings to start the stream
  /// - Returns: Observable stream
  ///   - onNext: for every air packet received. see `PolarEcgData`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Stream<PolarEcgData> startEcgStreaming(
    String identifier, {
    PolarSensorSetting? settings,
  }) {
    return _startStreaming(
      PolarDataType.ecg,
      identifier,
      settings: settings,
    ).map(PolarEcgData.fromJson);
  }

  ///  Start ACC (Accelerometer) stream. ACC stream is stopped if the connection is closed, error occurs or stream is disposed.
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - settings: selected settings to start the stream
  /// - Returns: Observable stream
  ///   - onNext: for every air packet received. see `PolarAccData`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Stream<PolarAccData> startAccStreaming(
    String identifier, {
    PolarSensorSetting? settings,
  }) {
    return _startStreaming(
      PolarDataType.acc,
      identifier,
      settings: settings,
    ).map(PolarAccData.fromJson);
  }

  /// Start Gyro stream. Gyro stream is stopped if the connection is closed, error occurs during start or stream is disposed.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - settings: selected settings to start the stream
  Stream<PolarGyroData> startGyroStreaming(
    String identifier, {
    PolarSensorSetting? settings,
  }) {
    return _startStreaming(
      PolarDataType.gyro,
      identifier,
      settings: settings,
    ).map(PolarGyroData.fromJson);
  }

  /// Start magnetometer stream. Magnetometer stream is stopped if the connection is closed, error occurs or stream is disposed.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - settings: selected settings to start the stream
  Stream<PolarMagnetometerData> startMagnetometerStreaming(
    String identifier, {
    PolarSensorSetting? settings,
  }) {
    return _startStreaming(
      PolarDataType.magnetometer,
      identifier,
      settings: settings,
    ).map(PolarMagnetometerData.fromJson);
  }

  /// Start optical sensor PPG (Photoplethysmography) stream. PPG stream is stopped if the connection is closed, error occurs or stream is disposed.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - settings: selected settings to start the stream
  /// - Returns: Observable stream
  ///   - onNext: for every air packet received. see `PolarPpgData`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Stream<PolarPpgData> startPpgStreaming(
    String identifier, {
    PolarSensorSetting? settings,
  }) {
    return _startStreaming(
      PolarDataType.ppg,
      identifier,
      settings: settings,
    ).map(PolarPpgData.fromJson);
  }

  /// Start PPI (Pulse to Pulse interval) stream.
  /// PPI stream is stopped if the connection is closed, error occurs or stream is disposed.
  /// Notice that there is a delay before PPI data stream starts.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  /// - Returns: Observable stream
  ///   - onNext: for every air packet received. see `PolarPpiData`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Stream<PolarPpiData> startPpiStreaming(String identifier) {
    return _startStreaming(PolarDataType.ppi, identifier)
        .map(PolarPpiData.fromJson);
  }

  /// Start temperature stream. Temperature stream is stopped if the connection is closed,
  /// error occurs or stream is disposed.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - settings: selected settings to start the stream
  /// - Returns: Observable stream
  ///   - onNext: for every air packet received. see `PolarTemperatureData`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Stream<PolarTemperatureData> startTemperatureStreaming(
    String identifier, {
    PolarSensorSetting? settings,
  }) {
    return _startStreaming(
      PolarDataType.temperature,
      identifier,
      settings: settings,
    ).map(PolarTemperatureData.fromJson);
  }

  /// Start pressure stream. Pressure stream is stopped if the connection is closed,
  /// error occurs or stream is disposed.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - settings: selected settings to start the stream
  /// - Returns: Observable stream
  ///   - onNext: for every air packet received. see `PolarPressureData`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Stream<PolarPressureData> startPressureStreaming(
    String identifier, {
    PolarSensorSetting? settings,
  }) {
    return _startStreaming(
      PolarDataType.pressure,
      identifier,
      settings: settings,
    ).map(PolarPressureData.fromJson);
  }

  /// Request start recording. Supported only by Polar H10. Requires `polarFileTransfer` feature.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or UUID
  ///   - exerciseId: unique identifier for for exercise entry length from 1-64 bytes
  ///   - interval: recording interval to be used. Has no effect if `sampleType` is `SampleType.rr`
  ///   - sampleType: sample type to be used.
  /// - Returns: Completable stream
  ///   - success: recording started
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<void> startRecording(
    String identifier, {
    required String exerciseId,
    required RecordingInterval interval,
    required SampleType sampleType,
  }) {
    return _methodChannel.invokeMethod(
      'startRecording',
      [identifier, exerciseId, interval.toJson(), sampleType.toJson()],
    );
  }

  /// Request stop for current recording. Supported only by Polar H10. Requires `polarFileTransfer` feature.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or UUID
  /// - Returns: Completable stream
  ///   - success: recording stopped
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<void> stopRecording(String identifier) {
    return _methodChannel.invokeMethod('stopRecording', identifier);
  }

  /// Request current recording status. Supported only by Polar H10. Requires `polarFileTransfer` feature.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id
  /// - Returns: Single stream
  ///   - success: see `PolarRecordingStatus`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<PolarRecordingStatus> requestRecordingStatus(String identifier) async {
    final result = await _methodChannel.invokeListMethod(
      'requestRecordingStatus',
      identifier,
    );

    return PolarRecordingStatus(ongoing: result![0], entryId: result[1]);
  }

  /// Api for fetching stored exercises list from Polar H10 device. Requires `polarFileTransfer` feature. This API is working for Polar OH1 and Polar Verity Sense devices too, however in those devices recording of exercise requires that sensor is registered to Polar Flow account.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  /// - Returns: Observable stream
  ///   - onNext: see `PolarExerciseEntry`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<List<PolarExerciseEntry>> listExercises(String identifier) async {
    final result =
        await _methodChannel.invokeListMethod('listExercises', identifier);
    if (result == null) {
      return [];
    }
    return result
        .cast<String>()
        .map((e) => PolarExerciseEntry.fromJson(jsonDecode(e)))
        .toList();
  }

  /// Api for fetching a single exercise from Polar H10 device. Requires `polarFileTransfer` feature. This API is working for Polar OH1 and Polar Verity Sense devices too, however in those devices recording of exercise requires that sensor is registered to Polar Flow account.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - entry: single exercise entry to be fetched
  /// - Returns: Single stream
  ///   - success: invoked after exercise data has been fetched from the device. see `PolarExerciseEntry`
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<PolarExerciseData> fetchExercise(
    String identifier,
    PolarExerciseEntry entry,
  ) async {
    final result = await _methodChannel
        .invokeMethod('fetchExercise', [identifier, jsonEncode(entry)]);
    return PolarExerciseData.fromJson(jsonDecode(result));
  }

  /// Api for removing single exercise from Polar H10 device. Requires `polarFileTransfer` feature. This API is working for Polar OH1 and Polar Verity Sense devices too, however in those devices recording of exercise requires that sensor is registered to Polar Flow account.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or device address
  ///   - entry: single exercise entry to be removed
  /// - Returns: Completable stream
  ///   - complete: entry successfully removed
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<void> removeExercise(String identifier, PolarExerciseEntry entry) {
    return _methodChannel
        .invokeMethod('removeExercise', [identifier, jsonEncode(entry)]);
  }

  /// Set [LedConfig] to enable or disable blinking LEDs (Verity Sense 2.2.1+).
  ///
  /// - Parameters:
  ///   - identifier: polar device id or UUID
  ///   - ledConfig: to enable or disable LEDs blinking
  /// - Returns: Completable stream
  ///   - success: when enable or disable sent to device
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<void> setLedConfig(String identifier, LedConfig config) {
    return _methodChannel
        .invokeMethod('setLedConfig', [identifier, jsonEncode(config)]);
  }

  /// Perform restart device.
  ///
  /// - Parameters:
  ///   - identifier: polar device id or UUID
  /// - Returns: Completable stream
  ///   - success: when restart notification sent to device
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<void> doRestart(String identifier) {
    return _methodChannel.invokeMethod('doRestart', identifier);
  }

  /// Perform factory reset to given device.
  ///
  /// - Parameters:
  ///   - identifier: polar device id or UUID
  /// - Returns: Completable stream
  ///   - success: when factory reset notification sent to device
  ///   - onError: see `PolarErrors` for possible errors invoked
  Future<void> doFactoryReset(String identifier) {
    return _methodChannel.invokeMethod('doFactoryReset', identifier);
  }

  ///  Enables SDK mode.
  Future<void> enableSdkMode(String identifier) {
    return _methodChannel.invokeMethod('enableSdkMode', identifier);
  }

  /// Disables SDK mode.
  Future<void> disableSdkMode(String identifier) {
    return _methodChannel.invokeMethod('disableSdkMode', identifier);
  }

  /// Enables or disables automatic OHR (optical heart rate) measurement on the
  /// device, which controls generation of 24/7 HR and PPI autoSample data.
  ///
  /// Requires [PolarBleSdkFeature.featurePolarDeviceControl].
  Future<void> setAutomaticOHRMeasurementEnabled(
    String identifier,
    bool enabled,
  ) {
    return _methodChannel.invokeMethod(
      'setAutomaticOHRMeasurementEnabled',
      [identifier, enabled],
    );
  }

  /// Check if SDK mode currently enabled.
  ///
  /// Note, SDK status check is supported by VeritySense starting from firmware 2.1.0
  Future<bool> isSdkModeEnabled(String identifier) async {
    final result =
        await _methodChannel.invokeMethod<bool>('isSdkModeEnabled', identifier);
    return result!;
  }

  /// Fetches the available offline recording data types for a given Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  /// - Returns: A list of available offline recording data types in JSON format.
  ///   - success: Returns a set of PolarDataType representing available data types.
  ///   - onError: Possible errors are returned as exceptions.
  Future<Set<PolarDataType>> getAvailableOfflineRecordingDataTypes(
    String identifier,
  ) async {
    final response = await _methodChannel.invokeMethod(
      'getAvailableOfflineRecordingDataTypes',
      identifier,
    );

    if (response == null) return {};
    return (jsonDecode(response) as List)
        .map(PolarDataType.tryFromJson)
        .whereType<PolarDataType>()
        .toSet();
  }

  /// Requests the offline recording settings for a specific data type.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - feature: The data type for which settings are requested.
  /// - Returns: Offline recording settings in JSON format.
  ///   - success: Returns a map of settings.
  ///   - onError: Possible errors are returned as exceptions.
  Future<PolarSensorSetting?> requestOfflineRecordingSettings(
    String identifier,
    PolarDataType feature,
  ) async {
    final response = await _methodChannel.invokeMethod<String>(
      'requestOfflineRecordingSettings',
      [identifier, feature.toJson()],
    );

    return response != null
        ? PolarSensorSetting.fromJson(jsonDecode(response))
        : null;
  }

  /// Starts offline recording on a Polar device with the given settings.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - feature: The data type to be recorded.
  ///   - settings: Recording settings in JSON format.
  ///   - encryptionKey: Optional encryption key for the recording.
  /// - Returns: Void.
  ///   - success: Invoked when recording starts successfully.
  ///   - onError: Possible errors are returned as exceptions.
  Future<void> startOfflineRecording(
    String identifier,
    PolarDataType feature, {
    PolarSensorSetting? settings,
  }) async {
    await _methodChannel.invokeMethod(
      'startOfflineRecording',
      [
        identifier,
        feature.toJson(),
        settings != null ? jsonEncode(settings) : null,
      ],
    );
  }

  /// Stops offline recording for a specific data type on a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - feature: The data type to stop recording.
  /// - Returns: Void.
  ///   - success: Invoked when recording stops successfully.
  ///   - onError: Possible errors are returned as exceptions.
  Future<void> stopOfflineRecording(
    String identifier,
    PolarDataType feature,
  ) async {
    await _methodChannel.invokeMethod(
      'stopOfflineRecording',
      [identifier, feature.toJson()],
    );
  }

  /// Checks the status of offline recording for a specific data type.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - feature: The data type to check the status for.
  /// - Returns: Recording status.
  ///   - success: Returns the recording status.
  ///   - onError: Possible errors are returned as exceptions.
  Future<List<PolarDataType>> getOfflineRecordingStatus(
    String identifier,
  ) async {
    final result = await _methodChannel.invokeMethod<List<dynamic>>(
      'getOfflineRecordingStatus',
      [identifier],
    );

    if (result != null) {
      return result
          .map((e) => const PolarDataTypeConverter().fromJson(e))
          .toList();
    }

    throw Exception('Unexpected null result from getOfflineRecordingStatus');
  }

  /// Sets the offline recording trigger on the device. The trigger persists
  /// on the device and starts an offline recording automatically when the
  /// configured event happens. On Polar 360 [PolarOfflineRecordingTriggerMode.triggerSystemStart]
  /// fires when the device is unplugged from the charger.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - trigger: Trigger configuration (mode + features to record).
  Future<void> setOfflineRecordingTrigger(
    String identifier,
    PolarOfflineRecordingTrigger trigger,
  ) async {
    final features = trigger.triggerFeatures.entries.map((e) {
      return [
        e.key.toJson(),
        e.value != null ? jsonEncode(e.value) : null,
      ];
    }).toList();

    await _methodChannel.invokeMethod(
      'setOfflineRecordingTrigger',
      [identifier, trigger.triggerMode.index, features],
    );
  }

  /// Lists all offline recordings available on a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  /// - Returns: A list of recordings in JSON format.
  ///   - success: Returns a list of strings representing recording entries.
  ///   - onError: Possible errors are returned as exceptions.
  Future<List<PolarOfflineRecordingEntry>> listOfflineRecordings(
    String identifier,
  ) async {
    final result = await _methodChannel.invokeListMethod(
      'listOfflineRecordings',
      identifier,
    );

    if (result == null) return [];

    return result
        .cast<String>()
        .map((e) => PolarOfflineRecordingEntry.fromJson(jsonDecode(e)))
        .toList();
  }

  /// Fetches a specific offline recording from a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - entry: The entry representing the offline recording to fetch.
  /// - Returns: Recording data in JSON format.
  ///   - success: Returns the fetched recording data.
  ///   - onError: Possible errors are returned as exceptions.
  Future<AccOfflineRecording?> getOfflineAccRecord(
    String identifier,
    PolarOfflineRecordingEntry entry,
  ) async {
    final data = await _getOfflineRecordJson(identifier, entry);
    if (data == null) return null;
    return AccOfflineRecording.fromJson(data);
  }

  /// Fetches a specific offline recording from a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - entry: The entry representing the offline recording to fetch.
  /// - Returns: Recording data in JSON format.
  ///   - success: Returns the fetched recording data.
  ///   - onError: Possible errors are returned as exceptions.
  Future<PpiOfflineRecording?> getOfflinePpiRecord(
    String identifier,
    PolarOfflineRecordingEntry entry,
  ) async {
    final data = await _getOfflineRecordJson(identifier, entry);
    if (data == null) return null;
    return PpiOfflineRecording.fromJson(data);
  }

  /// Fetches a specific offline recording from a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - entry: The entry representing the offline recording to fetch.
  /// - Returns: Recording data in JSON format.
  ///   - success: Returns the fetched recording data.
  ///   - onError: Possible errors are returned as exceptions.
  Future<HrOfflineRecording?> getOfflineHrRecord(
    String identifier,
    PolarOfflineRecordingEntry entry,
  ) async {
    final data = await _getOfflineRecordJson(identifier, entry);
    if (data == null) return null;
    return HrOfflineRecording.fromJson(data);
  }

  /// Fetches a specific offline recording from a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - entry: The entry representing the offline recording to fetch.
  /// - Returns: Recording data in JSON format.
  ///   - success: Returns the fetched recording data.
  ///   - onError: Possible errors are returned as exceptions.
  Future<PpgOfflineRecording?> getOfflinePpgRecord(
    String identifier,
    PolarOfflineRecordingEntry entry,
  ) async {
    final data = await _getOfflineRecordJson(identifier, entry);
    if (data == null) return null;
    return PpgOfflineRecording.fromJson(data);
  }

  /// Fetches a specific offline recording from a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - entry: The entry representing the offline recording to fetch.
  /// - Returns: Recording data in JSON format.
  ///   - success: Returns the fetched recording data.
  ///   - onError: Possible errors are returned as exceptions.
  Future<SkinTemperatureOfflineRecording?> getOfflineSkinTemperatureRecord(
    String identifier,
    PolarOfflineRecordingEntry entry,
  ) async {
    final data = await _getOfflineRecordJson(identifier, entry);
    if (data == null) return null;
    return SkinTemperatureOfflineRecording.fromJson(data);
  }

  /// Fetches an offline recording as decoded JSON. On Android the plugin
  /// writes the JSON to a cache file: a multi-day PPI recording is too large
  /// to pass as one String through the Java heap. The file is parsed as a
  /// stream and deleted afterwards.
  Future<dynamic> _getOfflineRecordJson(
    String identifier,
    PolarOfflineRecordingEntry entry,
  ) async {
    final args = [identifier, jsonEncode(entry.toJson())];
    if (!Platform.isAndroid) {
      final result = await _methodChannel.invokeMethod<String>(
        'getOfflineRecord',
        args,
      );
      return result == null ? null : jsonDecode(result);
    }

    final path = await _methodChannel.invokeMethod<String>(
      'getOfflineRecordToFile',
      args,
    );
    if (path == null) return null;
    final file = File(path);
    try {
      return await file
          .openRead()
          .transform(utf8.decoder)
          .transform(json.decoder)
          .single;
    } finally {
      try {
        await file.delete();
      } catch (_) {
        // The plugin removes leftover files on the next fetch.
      }
    }
  }

  /// Removes a specific offline recording from a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - entry: The entry representing the offline recording to remove.
  /// - Returns: Void.
  ///   - success: Invoked when the recording is removed successfully.
  ///   - onError: Possible errors are returned as exceptions.
  Future<void> removeOfflineRecord(
    String identifier,
    PolarOfflineRecordingEntry entry,
  ) async {
    await _methodChannel.invokeMethod(
      'removeOfflineRecord',
      [identifier, jsonEncode(entry.toJson())],
    );
  }

  /// Gets the current charging state of the Polar device.
  ///
  /// This is more reliable than the [batteryChargingStatus] stream for
  /// determining the charging state at a specific point in time, since the
  /// stream only reports state transitions, not the initial state on connection.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  /// - Returns: The current [PolarChargeState] of the device.
  Future<PolarChargeState> getChargerState(String identifier) async {
    final result = await _methodChannel.invokeMethod<String>(
      'getChargerState',
      identifier,
    );
    if (result == null) return PolarChargeState.unknown;
    return PolarChargeState.fromJson(result);
  }

  /// Fetches the available and used disk space on a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  /// - Returns: A list with two integers: available space and total space (in bytes).
  ///   - success: Returns a list containing the available and total space.
  ///   - onError: Possible errors are returned as exceptions.
  Future<List<int>> getDiskSpace(String identifier) async {
    final result = await _methodChannel.invokeMethod<List<dynamic>>(
      'getDiskSpace',
      identifier,
    );
    return result?.map((e) => e as int).toList() ?? [];
  }

  /// Fetches the local time from a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  /// - Returns: The local time of the Polar device as a DateTime object.
  ///   - success: Returns the local time.
  ///   - onError: Possible errors are returned as exceptions.
  /// Android only: notify the SDK that the app entered the foreground.
  ///
  /// Restarts the BLE scan, which does not work while the display is off
  /// (Android power save). Calling this on app resume lets the SDK's
  /// automatic reconnection recover a dropped connection. No-op on iOS.
  Future<void> foregroundEntered() async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod<void>('foregroundEntered');
  }

  Future<DateTime?> getLocalTime(String identifier) async {
    // Call the native method to get the local time from the Polar device
    final result =
        await _methodChannel.invokeMethod<String>('getLocalTime', identifier);

    // If the result is null, return null
    if (result == null) return null;

    // Convert the string result to a DateTime object
    final time = DateTime.parse(result);

    return time;
  }

  /// Sets the local time on a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - time: The DateTime object representing the time to set on the device.
  /// - Returns: Void.
  ///   - success: Invoked when the time is set successfully.
  ///   - onError: Possible errors are returned as exceptions.
  Future<void> setLocalTime(String identifier, DateTime time) async {
    // Convert the DateTime object to a timestamp (in seconds)
    final timestamp = time.millisecondsSinceEpoch / 1000;

    // Call the native method to set the local time on the Polar device
    await _methodChannel.invokeMethod('setLocalTime', [identifier, timestamp]);
  }

  /// Performs the First Time Use setup for a Polar 360 device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  ///   - config: Configuration data for the first-time use.
  /// - Returns: Future<void>.
  ///   - success: Completes when the configuration is sent to device.
  ///   - onError: Possible errors are returned as exceptions.
  Future<void> doFirstTimeUse(
    String identifier,
    PolarFirstTimeUseConfig config,
  ) async {
    await _methodChannel.invokeMethod('doFirstTimeUse', {
      'identifier': identifier,
      'config': config.toMap(),
    });
  }

  /// Checks if First Time Use setup has been completed for a Polar device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address.
  /// - Returns: A boolean indicating if FTU is completed.
  ///   - success: Returns true if FTU is done, false otherwise.
  ///   - onError: Possible errors are returned as exceptions.
  Future<bool> isFtuDone(String identifier) async {
    // Call the native method to check FTU status
    final result =
        await _methodChannel.invokeMethod<bool>('isFtuDone', identifier);

    // If the result is null, default to false for safety
    return result ?? false;
  }

  /// Deletes stored device data of a specific type up to a given date.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - dataType: The type of stored data to delete
  ///   - until: Delete data up to this date
  /// - Returns: Future<void>
  ///   - success: Data deletion completed
  ///   - onError: Possible errors are returned as exceptions
  Future<void> deleteStoredDeviceData(
    String identifier,
    PolarStoredDataType dataType,
    DateTime until,
  ) async {
    await _methodChannel.invokeMethod<void>(
      'deleteStoredDeviceData',
      [
        identifier,
        dataType.toJson(),
        DateFormat('yyyy-MM-dd').format(until),
      ],
    );
  }

  /// Deletes device date folders between two dates.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - fromDate: Start date for deletion
  ///   - toDate: End date for deletion
  /// - Returns: Future<void>
  ///   - success: Completes when deletion is successful
  ///   - onError: Possible errors are returned as exceptions
  // Future<void> deleteDeviceDateFolders(
  //   String identifier,
  //   DateTime fromDate,
  //   DateTime toDate,
  // ) async {
  //   await _methodChannel.invokeMethod(
  //     'deleteDeviceDateFolders',
  //     [
  //       identifier,
  //       DateFormat('yyyy-MM-dd').format(fromDate),
  //       DateFormat('yyyy-MM-dd').format(toDate),
  //     ],
  //   );
  // }

  /// Gets the steps data for a specific date range.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - fromDate: Start date for the range
  ///   - toDate: End date for the range
  /// - Returns: List of steps data for the given date range
  ///   - success: Returns a list of steps data (may be empty if no data available)
  ///   - onError: Possible errors are returned as exceptions
  Future<List<PolarStepsData>> getSteps(
    String identifier,
    DateTime fromDate,
    DateTime toDate,
  ) async {
    try {
      // Ensure dates are properly formatted with hours and minutes in UTC
      final formattedFromDate = DateFormat('yyyy-MM-dd').format(fromDate);
      final formattedToDate = DateFormat('yyyy-MM-dd').format(toDate);

      final result = await _methodChannel.invokeMethod<String>(
        'getSteps',
        [
          identifier,
          formattedFromDate,
          formattedToDate,
        ],
      );

      // If result is null, return an empty list
      if (result == null || result.isEmpty) {
        return [];
      }

      // Try to parse the JSON response
      try {
        final data = jsonDecode(result) as List;
        return data
            .map((e) => PolarStepsData.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (e) {
        debugPrint('Error parsing steps data: $e');
        return [];
      }
    } catch (e) {
      debugPrint('Error getting steps data: $e');
      // Return empty list instead of throwing, as no data is not an exceptional situation
      return [];
    }
  }

  /// Returns whether sleep recording is currently ongoing on the device.
  ///
  /// Per Polar's sync guideline, a night's sleep analysis only becomes
  /// available via [getSleep] after the device has stopped sleep recording for
  /// it. Use this to check finalization before reading.
  ///
  /// [timeout] is enforced by the SDK itself (8.2.0+, defaults to 30s there),
  /// not by a Dart-side `Future.timeout`. That matters: a Dart timeout
  /// abandons the future but cannot cancel the native call, so the underlying
  /// operation stays in flight and can wedge the serial PS-FTP queue. The SDK
  /// cancels for real — on Android since 8.2.0 replaced the notification
  /// `LinkedBlockingQueue` with a cancellable `Channel`, which is what made
  /// coroutine cancellation effective and let this plugin drop its own
  /// abandon-the-collector workaround.
  ///
  /// Throws if the device does not answer within [timeout].
  @Deprecated(
    'Use getSleepRecordingStatus, which reports unknown state instead of off',
  )
  Future<bool> getSleepRecordingState(
    String identifier, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final result = await _methodChannel.invokeMethod<bool>(
      'getSleepRecordingState',
      [identifier, timeout.inMilliseconds],
    );
    return result ?? false;
  }

  /// Gets the sleep recording status (polar-ble-sdk 8.4.0+).
  ///
  /// Unlike [getSleepRecordingState], a device that answers without reporting
  /// the state yields [PolarSleepRecordingStatus.unknown] instead of being
  /// read as "off". The timeout is enforced by the SDK, exactly as for
  /// [getSleepRecordingState].
  ///
  /// Throws if the device does not answer within [timeout].
  Future<PolarSleepRecordingStatus> getSleepRecordingStatus(
    String identifier, {
    Duration timeout = const Duration(seconds: 30),
  }) async {
    final result = await _methodChannel.invokeMethod<String>(
      'getSleepRecordingStatus',
      [identifier, timeout.inMilliseconds],
    );
    return PolarSleepRecordingStatus.fromJson(result ?? 'unknown');
  }

  /// Stops the ongoing sleep recording so the device finalizes the latest
  /// night's sleep analysis, making it available via [getSleep].
  ///
  /// Normally the device stops recording (and finalizes) within ~90 minutes of
  /// waking; calling this forces finalization so the night can be read on the
  /// same sync. After stopping, poll [getSleepRecordingStatus] until it
  /// returns [PolarSleepRecordingStatus.disabled] before calling [getSleep].
  Future<void> stopSleepRecording(String identifier) {
    return _methodChannel.invokeMethod('stopSleepRecording', identifier);
  }

  /// Gets the sleep analysis data for a specific date range.
  ///
  /// Uses the Polar device's dedicated sleep algorithm
  /// (`PolarSleepApi.getSleep`), which is the reliable source of sleep
  /// detection — unlike the `SLEEP` activity class in activity sample data.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - fromDate: Start date for the range
  ///   - toDate: End date for the range
  /// - Returns: List of sleep analysis results for the given date range
  ///   - success: Returns a list of sleep data (may be empty if no data available)
  ///   - onError: Returns an empty list (no data is not an exceptional situation)
  Future<List<PolarSleepData>> getSleep(
    String identifier,
    DateTime fromDate,
    DateTime toDate,
  ) async {
    try {
      final formattedFromDate = DateFormat('yyyy-MM-dd').format(fromDate);
      final formattedToDate = DateFormat('yyyy-MM-dd').format(toDate);

      debugPrint(
        '[Polar.getSleep] invoking native getSleep: identifier=$identifier, '
        'from=$formattedFromDate, to=$formattedToDate',
      );

      final result = await _methodChannel.invokeMethod<String>(
        'getSleep',
        [
          identifier,
          formattedFromDate,
          formattedToDate,
        ],
      );

      debugPrint(
        '[Polar.getSleep] native returned: '
        '${result == null ? 'null' : '${result.length} chars'} -> $result',
      );

      // If result is null, return an empty list
      if (result == null || result.isEmpty) {
        debugPrint('[Polar.getSleep] empty/null result, returning []');
        return [];
      }

      // Try to parse the JSON response
      try {
        final data = jsonDecode(result) as List;
        final parsed = data
            .map((e) => PolarSleepData.fromJson(e as Map<String, dynamic>))
            .toList();
        debugPrint(
          '[Polar.getSleep] parsed ${parsed.length} sleep entr(ies): '
          '${parsed.map((s) => '{date:${s.date}, start:${s.sleepStartTime}, end:${s.sleepEndTime}}').join(', ')}',
        );
        return parsed;
      } catch (e) {
        debugPrint('[Polar.getSleep] Error parsing sleep data: $e');
        return [];
      }
    } catch (e) {
      debugPrint('[Polar.getSleep] Error getting sleep data: $e');
      // Return empty list instead of throwing, as no data is not an exceptional situation
      return [];
    }
  }

  /// Gets the device's sleep result for each date in a range, with the reason
  /// when there is none (`PolarSleepApi.getSleepResults`, polar-ble-sdk 9.1.0).
  ///
  /// Returns one [PolarSleepFetchResult] per requested date:
  /// [PolarSleepFetchStatus.available] with the result,
  /// [PolarSleepFetchStatus.notFound] when the device has no result for the
  /// date, or [PolarSleepFetchStatus.failure] when it could not be read.
  /// Unlike [getSleep], a failed request throws instead of returning an empty
  /// list, so "no sleep" is never confused with "could not ask".
  ///
  /// The device files a night under the date the sleep window ends.
  /// [PolarSleepFetchStatus.notFound] only says the result is absent at the
  /// time of the request: per Polar, wait until after 18:00 device-local time
  /// on that date before treating it as never coming, and absence does not
  /// say whether the result was never generated or was deleted.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - fromDate: First device date (local calendar day)
  ///   - toDate: Last device date, inclusive
  Future<List<PolarSleepFetchResult>> getSleepResults(
    String identifier,
    DateTime fromDate,
    DateTime toDate,
  ) async {
    final dateFormat = DateFormat('yyyy-MM-dd');
    final result = await _methodChannel.invokeMethod<String>(
      'getSleepResults',
      [identifier, dateFormat.format(fromDate), dateFormat.format(toDate)],
    );
    if (result == null || result.isEmpty) return [];
    return (jsonDecode(result) as List)
        .map((e) => PolarSleepFetchResult.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  /// Gets the distance data for a specific date range.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - fromDate: Start date for the range
  ///   - toDate: End date for the range
  /// - Returns: List of distance data for the given date range
  ///   - success: Returns a list of distance data (may be empty if no data available)
  ///   - onError: Possible errors are returned as exceptions
  Future<List<PolarDistanceData>> getDistance(
    String identifier,
    DateTime fromDate,
    DateTime toDate,
  ) async {
    try {
      // Ensure dates are properly formatted with hours and minutes in UTC
      final formattedFromDate = DateFormat('yyyy-MM-dd').format(fromDate);
      final formattedToDate = DateFormat('yyyy-MM-dd').format(toDate);
      final result = await _methodChannel.invokeMethod<String>(
        'getDistance',
        [
          identifier,
          formattedFromDate,
          formattedToDate,
        ],
      );

      // If result is null, return an empty list
      if (result == null || result.isEmpty) {
        return [];
      }

      // Try to parse the JSON response
      try {
        final data = jsonDecode(result) as List;
        return data
            .map((e) => PolarDistanceData.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (e) {
        debugPrint('Error parsing distance data: $e');
        return [];
      }
    } catch (e) {
      debugPrint('Error getting distance data: $e');
      // Return empty list instead of throwing, as no data is not an exceptional situation
      return [];
    }
  }

  /// Gets the active time data for a specific date range.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - fromDate: Start date for the range
  ///   - toDate: End date for the range
  /// - Returns: List of active time data for the given date range
  ///   - success: Returns a list of active time data (may be empty if no data available)
  ///   - onError: Possible errors are returned as exceptions
  Future<List<PolarActiveTimeData>> getActiveTime(
    String identifier,
    DateTime fromDate,
    DateTime toDate,
  ) async {
    try {
      // Ensure dates are properly formatted with hours and minutes in UTC
      final formattedFromDate = DateFormat('yyyy-MM-dd').format(fromDate);
      final formattedToDate = DateFormat('yyyy-MM-dd').format(toDate);

      final result = await _methodChannel.invokeMethod<String>(
        'getActiveTime',
        [
          identifier,
          formattedFromDate,
          formattedToDate,
        ],
      );

      // If result is null, return an empty list
      if (result == null || result.isEmpty) {
        return [];
      }

      // Try to parse the JSON response
      try {
        final data = jsonDecode(result) as List;
        return data
            .map((e) => PolarActiveTimeData.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (e) {
        debugPrint('Error parsing active time data: $e');
        return [];
      }
    } catch (e) {
      debugPrint('Error getting active time data: $e');
      // Return empty list instead of throwing, as no data is not an exceptional situation
      return [];
    }
  }

  /// Gets activity sample data for a specific date range.
  ///
  /// This method retrieves activity classification data that includes information
  /// about different activity levels such as SEDENTARY, LIGHT, CONTINUOUS_MODERATE,
  /// INTERMITTENT_MODERATE, CONTINUOUS_VIGOROUS, INTERMITTENT_VIGOROUS, etc.
  ///
  /// - Parameters:
  ///   - identifier: Polar device id or address
  ///   - fromDate: Start date for the range
  ///   - toDate: End date for the range
  /// - Returns: List of activity sample data for the given date range
  ///   - success: Returns a list of activity sample data (may be empty if no data available)
  ///   - onError: Possible errors are returned as exceptions
  ///
  Future<List<PolarActivitySampleData>> getActivitySampleData(
    String identifier,
    DateTime fromDate,
    DateTime toDate,
  ) async {
    try {
      // Format dates as required by the native implementation
      final formattedFromDate = DateFormat('yyyy-MM-dd').format(fromDate);
      final formattedToDate = DateFormat('yyyy-MM-dd').format(toDate);

      final result = await _methodChannel.invokeMethod<String>(
        'getActivitySampleData',
        [
          identifier,
          formattedFromDate,
          formattedToDate,
        ],
      );

      // If result is null, return an empty list
      if (result == null || result.isEmpty) {
        return [];
      }

      // Try to parse the JSON response
      try {
        final data = jsonDecode(result) as List;
        return data
            .map((e) =>
                PolarActivitySampleData.fromJson(e as Map<String, dynamic>))
            .toList();
      } catch (e) {
        debugPrint('Error parsing activity sample data: $e');
        return [];
      }
    } catch (e) {
      debugPrint('Error getting activity sample data: $e');
      // Return empty list instead of throwing, as no data is not an exceptional situation
      return [];
    }
  }

  /// Notify device of the incoming data transfer operation(s).
  ///
  /// By using this method the device will handle data transfer operations more
  /// efficiently by setting it to faster data transfer mode. It also will cause
  /// the device to flush the latest data to files giving you the most up-to-date data.
  ///
  /// [identifier] Polar device ID or BT address
  /// Returns true if start sync notifications sending was successful, false otherwise.
  Future<bool> sendInitializationAndStartSyncNotifications(
    String identifier,
  ) async {
    final result = await _methodChannel.invokeMethod<bool>(
      'sendInitializationAndStartSyncNotifications',
      identifier,
    );
    return result ?? false;
  }

  /// Deletes device day (YYYYMMDD) folders from the given date range.
  ///
  /// The date range is inclusive. Deletes the day folder (plus all sub-folders
  /// with any contents).
  ///
  ///
  /// - Parameters:
  ///   - identifier: Polar device ID or BT address
  ///   - fromDate: The starting date to delete date folders from
  ///   - toDate: The ending date of last date to delete folders from
  /// - Returns: Future completing when operation is done
  ///   - success: Operation completed successfully
  ///   - onError: Possible errors are returned as exceptions
  Future<void> deleteDeviceDateFolders(
    String identifier,
    DateTime fromDate,
    DateTime toDate,
  ) {
    final fromDateString = DateFormat('yyyy-MM-dd').format(fromDate);
    final toDateString = DateFormat('yyyy-MM-dd').format(toDate);

    return _methodChannel.invokeMethod(
      'deleteDeviceDateFolders',
      [identifier, fromDateString, toDateString],
    );
  }

  /// Notify device that data transfer operations are completed.
  ///
  /// By calling this API device will set itself back to normal data transfer mode
  /// that will use less battery.
  ///
  /// [identifier] Polar device ID or BT address
  Future<void> sendTerminateAndStopSyncNotifications(String identifier) {
    return _methodChannel.invokeMethod(
      'sendTerminateAndStopSyncNotifications',
      identifier,
    );
  }

  /// Check if firmware update is available for the device.
  ///
  /// - Parameters:
  ///   - identifier: Polar device ID or BT address
  /// - Returns: Stream of firmware update check status events
  ///   - onNext: Firmware update check status
  Stream<PolarFirmwareUpdateCheckStatus> checkFirmwareUpdate(
      String identifier) {
    _methodChannel.invokeMethod('checkFirmwareUpdate', identifier);
    return _eventStream
        .where((e) =>
            e.event == PolarEvent.firmwareUpdateCheckStatusReceived &&
            e.data[0] == identifier)
        .map((e) {
      // On iOS, e.data[1] is already a Map, on Android it's a String that needs decoding
      final data = e.data[1];
      Map<String, dynamic> decoded;
      if (data is Map) {
        decoded = Map<String, dynamic>.from(data);
      } else if (data is String) {
        decoded = jsonDecode(data) as Map<String, dynamic>;
      } else {
        debugPrint(
            'Polar: checkFirmwareUpdate received invalid data type: ${data.runtimeType}');
        throw FormatException(
            'Expected Map or String but got ${data.runtimeType}');
      }
      return PolarFirmwareUpdateCheckStatus.fromJson(decoded);
    });
  }

  /// Update firmware on the device.
  ///
  /// Note: Performing firmware update with Polar devices will erase all data
  /// inside the device, including SDK offline recordings.
  ///
  /// - Parameters:
  ///   - identifier: Polar device ID or BT address
  ///   - firmwareUrl: Optional URL to firmware package. If null, latest firmware will be fetched automatically
  /// - Returns: Stream of firmware update status events
  ///   - onNext: Firmware update status
  Stream<PolarFirmwareUpdateStatus> updateFirmware(
    String identifier, {
    String? firmwareUrl,
  }) {
    _methodChannel.invokeMethod(
      'updateFirmware',
      firmwareUrl != null ? [identifier, firmwareUrl] : identifier,
    );
    return _eventStream
        .where((e) =>
            e.event == PolarEvent.firmwareUpdateStatusReceived &&
            e.data[0] == identifier)
        .map((e) {
      // On iOS, e.data[1] is already a Map, on Android it's a String that needs decoding
      final data = e.data[1];
      Map<String, dynamic> decoded;
      if (data is Map) {
        decoded = Map<String, dynamic>.from(data);
      } else if (data is String) {
        decoded = jsonDecode(data) as Map<String, dynamic>;
      } else {
        debugPrint(
            'Polar: updateFirmware received invalid data type: ${data.runtimeType}');
        throw FormatException(
            'Expected Map or String but got ${data.runtimeType}');
      }
      return PolarFirmwareUpdateStatus.fromJson(decoded);
    });
  }
}
