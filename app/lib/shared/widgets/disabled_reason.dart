import 'package:material_ui/material_ui.dart';

/// D36: why the main action beside it is disabled, in one formal sentence under or next to the button.
/// A disabled button alone does not say what to fix; [reason] names the next step.
class DisabledReason extends StatelessWidget {
  const DisabledReason({super.key, required this.reason});

  final String reason;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Text(reason, style: Theme.of(context).textTheme.bodyMedium),
  );
}
