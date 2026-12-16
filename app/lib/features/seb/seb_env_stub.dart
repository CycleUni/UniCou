/// Only the web build can run inside Safe Exam Browser's page; everywhere else there is nothing to detect or keep.
bool inSafeExamBrowser() => false;

bool inTakeATest() => false;

String? readSebLock() => null;

void writeSebLock(String value) {}

void leaveSafeExamBrowser(String path) {}
