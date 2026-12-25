import 'package:web/web.dart' as web;

import 'projector_window_base.dart';

ProjectorWindow createProjectorWindow() => _BrowserProjectorWindow();

/// The window's name: pressing again finds the same window, and the page in it knows what it is (also after a reload).
const _name = 'unicou-projector';

class _BrowserProjectorWindow implements ProjectorWindow {
  web.Window? _opened;

  @override
  bool get isOwn => web.window.name == _name;

  @override
  bool get isOpen => !(_opened?.closed ?? true);

  /// Not with `noopener`: the browser then answers null whether or not it blocked the window, and never finds the
  /// window by its name again. The new window's way back is cut by hand instead, before its page starts to load.
  @override
  bool open(String location) {
    final url = Uri.parse(web.document.baseURI).resolve(location.startsWith('/') ? location.substring(1) : location);
    final opened = web.window.open(url.toString(), _name, 'popup,width=1280,height=720');
    if (opened == null) return false;
    opened.opener = null;
    opened.focus();
    _opened = opened;
    return true;
  }

  @override
  void close() {
    if (isOwn) web.window.close();
  }
}
