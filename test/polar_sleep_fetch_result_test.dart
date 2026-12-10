import 'package:flutter_test/flutter_test.dart';
import 'package:polar/polar.dart';

void main() {
  group('PolarSleepFetchResult.fromJson', () {
    test('available with a sleep period', () {
      final result = PolarSleepFetchResult.fromJson({
        'date': '2026-12-09',
        'status': 'available',
        'sleep': {
          'date': '2026-12-09',
          'sleepStartTime': '2026-12-08T22:41:00Z',
          'sleepEndTime': '2026-12-09T06:12:00Z',
          'sleepWakePhases': [
            {'offsetSeconds': 0, 'state': 'WAKE'},
          ],
          'sleepCycles': <dynamic>[],
        },
      });

      expect(result.date, DateTime(2026, 12, 9));
      expect(result.status, PolarSleepFetchStatus.available);
      expect(result.sleep?.sleepStartTime, DateTime.utc(2026, 12, 8, 22, 41));
      expect(result.error, isNull);
    });

    test('available without a sleep period keeps sleep null', () {
      final result = PolarSleepFetchResult.fromJson({
        'date': '2026-12-09',
        'status': 'available',
      });

      expect(result.status, PolarSleepFetchStatus.available);
      expect(result.sleep, isNull);
    });

    test('notFound', () {
      final result = PolarSleepFetchResult.fromJson({
        'date': '2026-12-09',
        'status': 'notFound',
      });

      expect(result.status, PolarSleepFetchStatus.notFound);
    });

    test('failure carries the error', () {
      final result = PolarSleepFetchResult.fromJson({
        'date': '2026-12-09',
        'status': 'failure',
        'error': 'PSFTP error 103',
      });

      expect(result.status, PolarSleepFetchStatus.failure);
      expect(result.error, 'PSFTP error 103');
    });

    test('an unknown status is a failure, never notFound', () {
      final result = PolarSleepFetchResult.fromJson({
        'date': '2026-12-09',
        'status': 'somethingNew',
      });

      expect(result.status, PolarSleepFetchStatus.failure);
    });
  });

  group('PolarDataType.tryFromJson', () {
    // The test host is not iOS, so this exercises the Android (name) path.
    test('parses a known data type', () {
      expect(PolarDataType.tryFromJson('SKIN_TEMPERATURE'),
          PolarDataType.skinTemperature);
    });

    test('returns null for a data type newer than the wrapper', () {
      expect(PolarDataType.tryFromJson('DERIVED_MEASUREMENT'), isNull);
      expect(PolarDataType.tryFromJson('LOCATION'), isNull);
    });
  });
}
