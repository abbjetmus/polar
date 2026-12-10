import 'dart:io';

import 'package:recase/recase.dart';

/// Data types available in Polar devices for online streaming or offline
/// recording.
enum PolarDataType {
  /// ECG
  ecg,

  /// ACC
  acc,

  /// PPG
  ppg,

  /// PPI
  ppi(supportsStreamSettings: false),

  /// Gyro
  gyro,

  /// Magnetometer
  magnetometer,

  /// HR
  hr(supportsStreamSettings: false),

  /// Temperature
  temperature,

  /// Pressure
  pressure,

  /// Skin Temperature
  skinTemperature;

  /// If this feature supports stream settings
  final bool supportsStreamSettings;

  /// Constructor
  const PolarDataType({this.supportsStreamSettings = true});

  /// Create a [PolarDataType] from json
  /// Like [fromJson], but null for a data type this wrapper does not know.
  ///
  /// The SDK adds data types this enum has no case for: Android 8.3.0 added
  /// `DERIVED_MEASUREMENT`, iOS 9.0.0 the matching `derivedMeasurement` (index
  /// 10, one past [skinTemperature]). [fromJson] throws on those, which would
  /// fail a whole list of available data types because one entry is new.
  static PolarDataType? tryFromJson(dynamic json) {
    if (Platform.isIOS) {
      final index = json is int ? json : null;
      if (index == null || index < 0 || index >= PolarDataType.values.length) {
        return null;
      }
      return PolarDataType.values[index];
    }
    if (json is! String) return null;
    final name = json.camelCase;
    for (final value in PolarDataType.values) {
      if (value.name == name) return value;
    }
    return null;
  }

  /// Parses a data type from the native side; throws for one this enum does
  /// not know (see [tryFromJson]).
  static PolarDataType fromJson(dynamic json) {
    if (Platform.isIOS) {
      return PolarDataType.values[json as int];
    } else {
      // This is android
      return PolarDataType.values.byName((json as String).camelCase);
    }
  }

  /// Convert a [PolarDataType] to json
  dynamic toJson() {
    if (Platform.isIOS) {
      return PolarDataType.values.indexOf(this);
    } else {
      // This is Android
      return name.snakeCase.toUpperCase();
    }
  }
}
