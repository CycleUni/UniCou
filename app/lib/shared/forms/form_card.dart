import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../brand/unicou_mark.dart';
import '../ui/ui.dart';
import '../widgets/language_menu.dart';

/// Centered, width-capped form used by the auth screens on every breakpoint.
class FormCard extends StatelessWidget {
  const FormCard({super.key, required this.title, required this.children, this.maxWidth = 440});

  final String title;
  final List<Widget> children;
  final double maxWidth;

  @override
  Widget build(BuildContext context) {
    return UPage(
      // Anchored to the top, not centred: centring re-laid the form out each time the keyboard opened or closed, so it
      // jumped under the finger. The top gap comes from the screen height, which the keyboard does not change.
      body: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // No head on these pages: the logo and [title] name them, and this button scrolls with the form.
              const SelectionContainer.disabled(
                child: Align(
                  alignment: AlignmentDirectional.topEnd,
                  child: Padding(padding: EdgeInsetsDirectional.only(top: 4, end: 4), child: LanguageMenuButton()),
                ),
              ),
              Padding(
                padding: EdgeInsets.fromLTRB(24, (MediaQuery.sizeOf(context).height * 0.08).clamp(16, 96), 24, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: maxWidth),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Center(
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: UniCouLogo(key: ValueKey('brand-logo'), markSize: 72),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Semantics(
                          header: true,
                          child: Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
                        ),
                        const SizedBox(height: 24),
                        ...children,
                      ],
                    ),
                  ),
                ),
              ),
            ],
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
  final FutureOr<void> Function()? onPressed;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    return UKeepClear(
      child: UButton(onPressed: onPressed, busy: busy, label: Text(label)),
    );
  }
}
