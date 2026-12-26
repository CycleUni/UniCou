import 'package:material_ui/material_ui.dart';

/// Someone's account picture as a disc of [size] over [initial], which shows while there is no picture, until it has
/// loaded and when it cannot be loaded. The address comes from the server (`avatar_url`; null: none, or not for this viewer).
class PersonPhoto extends StatelessWidget {
  const PersonPhoto({super.key, required this.url, required this.size, required this.initial});
  final String? url;
  final double size;
  final Widget initial;

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    if (url == null || url.isEmpty) return initial;
    return Image(
      // On the web a host that does not let the page read its pictures is still shown, by an <img> element. The site's
      // policy has to allow the host (tool/gen_headers.dart).
      image: NetworkImage(url, webHtmlElementStrategy: WebHtmlElementStrategy.fallback),
      width: size,
      height: size,
      fit: BoxFit.cover,
      // The name is always beside it or is its button's label.
      excludeFromSemantics: true,
      gaplessPlayback: true,
      frameBuilder: (_, image, frame, _) => frame == null ? initial : ClipOval(child: image),
      errorBuilder: (_, _, _) => initial,
    );
  }
}
