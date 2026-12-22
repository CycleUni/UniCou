/// Native: there is no browser history to come back through; the system auth browser returns through its own
/// future, so nothing to listen for. Returns the cancel function for the web signature.
void Function() onPageRestored(void Function() callback) => () {};
