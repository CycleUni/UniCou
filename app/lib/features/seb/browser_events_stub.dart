import 'seb_repository.dart';

/// Outside the web build there is no page to listen to; the app's own lifecycle covers leaving the exam.
void Function() listenBrowserEvents(BrowserChecks checks, void Function(String kind) report) => () {};
