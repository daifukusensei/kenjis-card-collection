import 'package:material_ui/material_ui.dart';

/// A one-field text dialog; null when cancelled or empty. [problem] says
/// what is wrong with a text, under the field; the action waits until it is
/// put right.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? Function(String text)? problem,
}) async {
  final result = await showDialog<String>(
    context: context,
    builder: (_) => _TextDialog(title: title, action: action, initial: initial, problem: problem),
  );
  final t = result?.trim();
  return (t == null || t.isEmpty) ? null : t;
}

/// [problem] for `InputDecoration.error`, looking as `errorText` does. With
/// `errorText` Flutter shakes the field's label sideways as it turns red,
/// which looked like it swelled (user, 0.41.0).
Widget? fieldError(String? problem) => problem == null ? null : Text(problem);

/// Owns its controller: disposing it right after `showDialog` returns
/// crashed while the closing animation still rebuilt the field.
class _TextDialog extends StatefulWidget {
  const _TextDialog({required this.title, required this.action, required this.initial, this.problem});

  final String title;
  final String action;
  final String initial;
  final String? Function(String text)? problem;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Asked as the text changes only: the collection just made would count as
  /// taken while the dialog closes.
  String? _problem;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _controller,
        autofocus: true,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(labelText: 'Name', error: fieldError(_problem)),
        onChanged: (v) => setState(() => _problem = widget.problem?.call(v)),
        // Done with a problem keeps the keyboard and the dialog.
        onEditingComplete: () {
          if (_problem == null) Navigator.pop(context, _controller.text);
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _problem != null ? null : () => Navigator.pop(context, _controller.text),
          child: Text(widget.action),
        ),
      ],
    );
  }
}

/// Edits a card's note; null when cancelled, empty to remove it.
Future<String?> askNote(BuildContext context, String initial) =>
    _showUntilGone<String>(context, (_) => _NoteDialog(initial: initial));

/// [showDialog], done only once the dialog has faded away: what changes on the
/// page then isn't hidden under it.
Future<T?> _showUntilGone<T>(BuildContext context, WidgetBuilder builder) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<T>(
    context: context,
    builder: builder,
    themes: InheritedTheme.capture(from: context, to: navigator.context),
  );
  final answer = await navigator.push(route);
  await route.completed;
  return answer;
}

class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.initial});

  final String initial;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Note'),
    // Scrolls when a turned phone's keyboard leaves little room.
    scrollable: true,
    content: TextField(
      key: const ValueKey('note-field'),
      controller: _controller,
      autofocus: true,
      minLines: 3,
      maxLines: 6,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(border: OutlineInputBorder(), hintText: 'Add a note about this card'),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(context, _controller.text), child: const Text('Save')),
    ],
  );
}

/// Asks before a removal. No title: the question says it all (Material:
/// simple confirmations may drop a title that would only repeat the action;
/// user 0.7.3).
Future<bool> confirmRemoval(BuildContext context, String question, {bool untilGone = false}) =>
    confirmAction(context, question, 'Remove', untilGone: untilGone);

/// Asks [question] with Cancel and [action] ("Add", "Move"): the Confirm
/// settings of adding, moving and removing (user, 0.18.8). [untilGone]: answers
/// once the dialog has faded away.
Future<bool> confirmAction(BuildContext context, String question, String action, {bool untilGone = false}) async {
  Widget dialog(BuildContext context) => AlertDialog(
    content: Text(question),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
      TextButton(onPressed: () => Navigator.pop(context, true), child: Text(action)),
    ],
  );
  final ok = untilGone
      ? await _showUntilGone<bool>(context, dialog)
      : await showDialog<bool>(context: context, builder: dialog);
  return ok ?? false;
}
