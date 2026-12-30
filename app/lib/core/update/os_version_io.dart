import 'dart:io';

/// As the OS describes itself, e.g. `Version 17.2 (Build 21C62)` on iOS.
String? osVersion() => Platform.operatingSystemVersion;
