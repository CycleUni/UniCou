import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../l10n/gen/app_localizations.dart';
import '../../shared/brand/unicou_mark.dart';
import '../../shared/ui/ui.dart';
import '../../shared/welcome/welcome_scene.dart';
import '../../shared/widgets/language_menu.dart';

/// The sign-in page around its buttons (SDD §22.113): what UniCou is, with the welcome scene above, or beside in a wide
/// window. On a small screen or with large text the logo stands in for the scene, so the buttons stay in reach.
class LoginFrame extends StatefulWidget {
  const LoginFrame({super.key, required this.children});

  final List<Widget> children;

  static const maxWidth = 440.0;

  /// Below this height the scene over the buttons gives them its place.
  static const sceneMinHeight = 640.0;

  /// The least the scene gets when it is above, as a part of the screen's height; with more under it than fits, the page scrolls.
  static const sceneShare = 0.34;

  @override
  State<LoginFrame> createState() => _LoginFrameState();
}

class _LoginFrameState extends State<LoginFrame> {
  /// A turned device or resized window changes the layout around the form, not the form: what was typed stays, and Google's own
  /// button is not loaded again.
  final _form = GlobalKey();
  final _scene = GlobalKey();

  @override
  Widget build(BuildContext context) {
    // The screen's size, which the keyboard does not change: the page must not jump under a finger in a field.
    final size = MediaQuery.sizeOf(context);
    final beside = welcomeSceneBeside(size);
    final above = !beside && !welcomeTextTooLarge(context) && size.height >= LoginFrame.sceneMinHeight;
    return UPage(body: beside ? _beside(size) : (above ? _above(size) : _plain(size)));
  }

  Widget _beside(Size size) => Row(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Expanded(
        child: ColoredBox(
          color: welcomeStageColor(context),
          child: SafeArea(
            right: false,
            child: Padding(padding: const EdgeInsets.all(24), child: _picture()),
          ),
        ),
      ),
      Expanded(
        child: SafeArea(
          left: false,
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const _Language(),
                // About the middle for the usual few buttons. Not centred: a message or a late button would move them all.
                _content(size, top: math.max(8, (size.height - 480) / 2 - 48)),
              ],
            ),
          ),
        ),
      ),
    ],
  );

  /// The form at the bottom, in reach of a thumb; the scene has all the rest. A message comes in over the buttons, which stay.
  Widget _above(Size size) => SingleChildScrollView(
    child: ConstrainedBox(
      // The screen's height, not the space the keyboard leaves.
      constraints: BoxConstraints(minHeight: size.height),
      child: IntrinsicHeight(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: ColoredBox(
                color: welcomeStageColor(context),
                child: SafeArea(
                  bottom: false,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minHeight: size.height * LoginFrame.sceneShare),
                    // Only positioned: the picture asks for no height of its own.
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Padding(padding: const EdgeInsets.fromLTRB(24, 16, 24, 20), child: _picture()),
                        ),
                        const Positioned(top: 0, left: 0, right: 0, child: _Language()),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SafeArea(top: false, maintainBottomViewPadding: true, child: _content(size, top: 24)),
          ],
        ),
      ),
    ),
  );

  Widget _plain(Size size) => SafeArea(
    child: SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [const _Language(), _content(size, top: 0, logo: true)]),
    ),
  );

  /// Not selectable: it is a picture.
  Widget _picture() => SelectionContainer.disabled(child: WelcomeScene(WelcomeSceneKind.about, key: _scene));

  Widget _content(Size size, {required double top, bool logo = false}) {
    final l10n = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    final gutter = size.width < 360 ? 16.0 : 24.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, top, gutter, 24),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: LoginFrame.maxWidth),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (logo) ...[
                const Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: UniCouLogo(key: ValueKey('brand-logo'), markSize: 56),
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Semantics(
                header: true,
                child: UniCouBrandText(l10n.welcomeTitle, key: const ValueKey('login-title'), style: text.headlineSmall!),
              ),
              const SizedBox(height: 8),
              Text(l10n.welcomeBody, style: text.bodyLarge),
              const SizedBox(height: 24),
              Column(key: _form, crossAxisAlignment: CrossAxisAlignment.stretch, children: widget.children),
            ],
          ),
        ),
      ),
    );
  }
}

/// The page has no head: this button is in its corner.
class _Language extends StatelessWidget {
  const _Language();

  @override
  Widget build(BuildContext context) => const SelectionContainer.disabled(
    child: Align(
      alignment: AlignmentDirectional.topEnd,
      child: Padding(padding: EdgeInsetsDirectional.only(top: 4, end: 4), child: LanguageMenuButton()),
    ),
  );
}
