/// Take a Test only ever opens web pages, so there is nothing to ask anywhere else.
bool inTakeATest() => false;

Future<Object?> askEnvironmentSecure() async => null;

Future<bool> askLockDown() async => false;
