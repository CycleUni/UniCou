import 'analytics.dart';

/// Native builds and tests: no web tag. main() gives the phone apps Firebase Analytics instead.
Analytics createAnalytics({required String gaMeasurementId}) => const NoAnalytics();
