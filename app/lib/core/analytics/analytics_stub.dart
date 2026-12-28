import 'analytics.dart';

/// Native builds and tests: no web tags (UniBooks measures its web client only).
Analytics createAnalytics({required String gaMeasurementId, required String gaGatewayPath, required String clarityProjectId}) =>
    const NoAnalytics();
