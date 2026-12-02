import 'package:material_ui/material_ui.dart';

import '../brand/unicou_mark.dart';
import '../widgets/language_menu.dart';

/// Centered, width-capped form used by the auth screens on every breakpoint.
class FormCard extends StatelessWidget {
  const FormCard({super.key, required this.title, required this.children, this.maxWidth = 440});

  final String title;
  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(automaticallyImplyLeading: false, actions: const [LanguageMenuButton()]),
      // Anchored to the top, not centred: centring re-laid the form out each time the keyboard opened or closed, so it
      // jumped under the finger. The top gap comes from the screen height, which the keyboard does not change.
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(24, (MediaQuery.sizeOf(context).height * 0.08).clamp(16, 96), 24, 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Center(child: UniCouLogo(key: ValueKey('brand-logo'), markSize: 72)),
                  const SizedBox(height: 8),
                  Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
                  const SizedBox(height: 24),
                  ...children,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Primary submit button with an in-button spinner while [busy].
class SubmitButton extends StatelessWidget {
  const SubmitButton({super.key, required this.label, required this.onPressed, this.busy = false});

  final String label;
  final VoidCallback? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return FilledButton(
      onPressed: busy ? null : onPressed,
      child: busy ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)) : Text(label),
    );
  }
}
