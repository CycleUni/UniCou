import 'package:material_ui/material_ui.dart';

/// Stand-in screen until the feature task replaces it.
class PlaceholderPage extends StatelessWidget {
  const PlaceholderPage(this.title, {super.key});
  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Center(child: Text(title, key: ValueKey('page:$title'))),
  );
}
