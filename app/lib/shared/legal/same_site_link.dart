import '../../core/config/env.dart';

/// Whether [url] is a page of the help centre ([Env.aboutBase]). Its host also serves the app and the demo, so the
/// path counts too.
bool isHelpCentrePage(Uri url) {
  if (Env.aboutBase.isEmpty) return false;
  final base = Uri.parse(Env.aboutBase);
  return url.scheme == base.scheme &&
      url.host == base.host &&
      url.port == base.port &&
      (url.path == base.path || url.path.startsWith('${base.path}/'));
}

/// Where a link followed from [page] opens: a page of the same site stays in the app, as a new page that keeps
/// [page]'s query (the site's embed mode and theme); anything else (another site, mail, or from the help centre the
/// app itself, which cannot be framed) returns null and goes to the system browser or app.
Uri? sameSiteLink(Uri page, Uri link) {
  if (link.scheme != page.scheme || link.host != page.host || link.port != page.port) return null;
  if (isHelpCentrePage(page) && !isHelpCentrePage(link)) return null;
  if (!page.hasQuery) return link;
  return link.replace(queryParameters: {...page.queryParameters, ...link.queryParameters});
}

/// [url] for a browser tab: a help-centre page without `?embed`, since a tab has no app page around it and needs the
/// site's own navigation.
Uri browserUrl(Uri url) => isHelpCentrePage(url) && url.queryParameters.containsKey('embed')
    ? url.replace(queryParameters: {...url.queryParameters}..remove('embed'))
    : url;
