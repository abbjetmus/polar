import 'package:polar/src/model/polar_sleep_data.dart';

/// What the device answered for one date when asked for its sleep result.
enum PolarSleepFetchStatus {
  /// The sleep result was read. [PolarSleepFetchResult.sleep] holds it when
  /// it contains a sleep period; a result without one is still `available`.
  available,

  /// The device has no sleep result for the date: the file or its directory
  /// was absent.
  notFound,

  /// The result could not be read or decoded. This does not mean it is
  /// absent; [PolarSleepFetchResult.error] says what went wrong.
  failure;

  /// Parses the status the native side sends; unknown values become
  /// [failure], so they are never mistaken for "no sleep".
  static PolarSleepFetchStatus fromName(String? value) {
    switch (value) {
      case 'available':
        return PolarSleepFetchStatus.available;
      case 'notFound':
        return PolarSleepFetchStatus.notFound;
      default:
        return PolarSleepFetchStatus.failure;
    }
  }
}

/// The outcome of fetching the sleep result for one requested date
/// (`PolarSleepApi.getSleepResults`, polar-ble-sdk 9.1.0).
///
/// Unlike `getSleep`, which leaves a date out whenever there is no sleep to
/// return, this says why: the result exists, the device has none, or reading
/// it failed.
class PolarSleepFetchResult {
  /// Creates a [PolarSleepFetchResult].
  PolarSleepFetchResult({
    required this.date,
    required this.status,
    this.sleep,
    this.error,
  });

  /// Parses one entry of the native `getSleepResults` response.
  factory PolarSleepFetchResult.fromJson(Map<String, dynamic> json) {
    final sleep = json['sleep'];
    return PolarSleepFetchResult(
      date: DateTime.parse(json['date'] as String),
      status: PolarSleepFetchStatus.fromName(json['status'] as String?),
      sleep:
          sleep is Map<String, dynamic> ? PolarSleepData.fromJson(sleep) : null,
      error: json['error'] as String?,
    );
  }

  /// The requested device date (local calendar day).
  final DateTime date;

  /// Whether the result was read, absent or failed.
  final PolarSleepFetchStatus status;

  /// The sleep period, when [status] is [PolarSleepFetchStatus.available] and
  /// the result contains one.
  final PolarSleepData? sleep;

  /// What went wrong, when [status] is [PolarSleepFetchStatus.failure].
  final String? error;

  @override
  String toString() =>
      'PolarSleepFetchResult(date: $date, status: ${status.name}, '
      'sleep: ${sleep == null ? 'none' : '${sleep!.sleepStartTime} → ${sleep!.sleepEndTime}'}'
      '${error == null ? '' : ', error: $error'})';
}
