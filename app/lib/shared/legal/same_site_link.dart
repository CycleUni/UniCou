/// Where a link followed from [page] opens: a page of the same site stays in the app, as a new page that keeps
/// [page]'s query (the site's embed mode and theme); anything else (another site, mail) returns null and goes to
/// the system browser or app.
Uri? sameSiteLink(Uri page, Uri link) {
  if (link.scheme != page.scheme || link.host != page.host || link.port != page.port) return null;
  if (!page.hasQuery) return link;
  return link.replace(queryParameters: {...page.queryParameters, ...link.queryParameters});
}
